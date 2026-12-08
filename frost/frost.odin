package frost

/*
frost - an immediate mode UI on glass and OpenGL.

	main :: proc() { ui.run("Hello", frame) }
	frame :: proc() {
		if ui.button("Click me") do count += 1
		ui.text("Clicked", count, "times")
	}

The whole UI is re-declared every frame, but a frame only runs when something
happened: input, a running animation, a timer or request_redraw(). Idle
windows cost nothing.

Layout is one pass over your code. Widgets are placed as they are declared.
What can only be known at the end of a container (its height, how much room
is left for a spacer) is remembered, and if it is not what the pass assumed,
the frame is declared again with the right numbers before anything is shown.
Hit testing uses the rects of the frame on screen, so a click always lands on
what the user saw.
*/

import "base:runtime"
import tm "core:time"
import "core:math"
import "core:os"
import "core:strings"
import "core:fmt"
import "core:strconv"
import "core:hash"
import "core:reflect"
import "core:unicode/utf8"
import glass "../glass/glass"
import gl "vendor:OpenGL"

Rect :: struct { x, y, w, h: f32 }
ID   :: distinct u64

AUTO :: f32(0)  // natural size / fit content
FILL :: f32(-1) // across the layout: all of it. Along it: a share of what the fixed items leave.

// The shortcut modifier: Command on macOS, Control elsewhere.
PRIMARY :: glass.PRIMARY

Theme_Mode :: enum u8 { System, Light, Dark }

Dir   :: enum u8 { Column, Row, Grid }
Align :: enum u8 { Start, Center, End }
Side  :: enum u8 { Left, Right, Top, Bottom, Fill }

// Per-widget storage that survives between frames. What the slots mean is
// up to the widget, except that a container's f[2..5] belong to its layout.
State :: struct {
	frame:      u64,
	prev_frame: u64, // the frame before this one in which it was used
	time:       f64,
	born:       f64,
	anim:       [4]f32,
	f:          [6]f32,
	i:          [2]int,
	flag:       bool,
}

@(private) Hit :: struct {
	id:    ID,
	rect:  Rect,
	layer: Layer,
}

@(private) Layout_Kind :: enum u8 { Plain, Card, Box, Scroll, Panel, Popup, Float }

Layout :: struct {
	kind:   Layout_Kind,
	dir:    Dir,
	id:     ID,
	// What the last pass learned: f[2], f[3] the size of the content,
	// f[4] the space the fixed items left, f[5] how many items share it.
	st:     ^State,
	outer:  Rect, // as placed in the parent
	rect:   Rect, // where the content goes
	cursor: [2]f32,
	extent: [2]f32, // bottom right of the content so far
	gap:    f32,
	pad:    f32,
	align:  Align,
	first:  bool,
	auto_w: bool, // as wide as the content
	auto_h: bool,
	flex:   int,  // spacers and FILL items so far
	flexed: f32,  // space handed to them

	cols, col, row:    int, // grid
	row_y, row_bottom: f32,

	clip:   bool, // pops a clip rect when it ends
	view:   Rect, // scroll
	res:    Interaction, // box
	// popups draw in their own layer and put these back when they end
	saved_layer:   Layer,
	saved_clip:    [4]f32,
	saved_opacity: f32,
}

Context :: struct {
	window:      ^glass.Window,
	user_frame:  proc(),
	user_init:   proc(),
	before_draw: proc(),
	theme:       Theme,
	theme_mode:  Theme_Mode,
	accent:      Color,         // overrides the theme accent if alpha > 0
	scale:       f32,
	size:        [2]f32,        // window size in logical pixels
	frame:       u64,
	time:        f64,           // seconds since start
	dt:          f32,
	start:       tm.Tick,

	// Input, in logical pixels
	mouse:          [2]f32,
	mouse_down:     [3]bool,
	mouse_pressed:  [3]bool,
	mouse_released: [3]bool,
	click_count:    int,
	scroll_px:      [2]f32,
	scroll_momentum: bool, // all of this frame's scrolling is momentum, after the fingers lifted
	mods:           glass.Modifiers,
	// This frame's key presses in order, each with the text it typed in char
	// (0 if none). Text from an input method, with no key of its own, comes
	// as a press of .none. A consumed press has key .none and char 0.
	keys:           [dynamic]glass.Event,
	text_input:     [dynamic]u8, // this frame's typed text, all of it

	// Interaction
	hot:            ID,
	hot_layer:      Layer,
	active:         ID,
	active_seen:    bool,
	press_claimed:  bool,
	focus:          ID,
	focus_seen:     bool,
	focus_visible:  bool,
	focus_order:    [dynamic]ID,
	focus_next:     ID,
	hits:           [dynamic]Hit,
	hits_prev:      [dynamic]Hit,
	scrolls:        [dynamic]Hit,
	scrolls_prev:   [dynamic]Hit,
	scroll_target:  ID,
	hover_id:       ID,
	hover_since:    f64,
	last_rect:      Rect,
	last_hovered:   bool,
	drag_rects:     [dynamic]Rect, // this frame's window_drag_region calls
	drag_prev:      [dynamic]Rect,

	// IDs and state
	id_stack:       [dynamic]ID,
	id_used:        map[u64]u32,
	states:         map[ID]^State,

	layouts:        [dynamic]Layout,
	relayout:       bool, // a size this pass assumed turned out wrong
	clips:          [dynamic][4]f32,
	opacity:        f32,

	// Overlays
	popup:          ID,
	popup_anchor:   Rect,
	popup_frame:    u64,
	tooltip_text:   string,
	tooltip_rect:   Rect,
	toasts:         [dynamic]Toast,

	// Scheduling
	redraw:         bool,
	wake_at:        f64,
	cursor:         glass.Cursor,

	// Space the OS keeps for its window buttons when the app draws its own
	// title bar (unified_titlebar): x is the width to leave at the top left.
	titlebar_inset: [2]f32,

	// What the last frame cost, for F12: its time, what it allocated on
	// the heap, and how much of the temp allocator it used. Frames slower
	// than SLOW_MS are kept to count, and so are refreshes that showed no
	// new frame when one was wanted: what looks choppy, whatever the cause,
	// the GPU's included, which no CPU time shows.
	frame_ms:       f32,
	wanted_next:    bool, // the last frame asked for the next one at once
	frame_allocs:   Alloc_Counts,
	frame_temp:     int,
	slow:           [128]Slow_Frame, // a ring; the oldest is overwritten
	slow_next:      int,
	show_stats:     bool, // F12
	script:         Script,
}

ctx: Context

SLOW_MS     :: 8  // a frame slower than this is a lag spike: at 120 Hz it misses its refresh
SLOW_WINDOW :: 10 // seconds that F12 counts them for

Slow_Frame :: struct { at: f64, ms: f32, missed: int } // missed: refreshes, for ms == 0

// Heap allocations, counted by the allocator frost runs the app with.
Alloc_Counts :: struct { allocs, frees, bytes: int }

@(private)
heap: struct { backing: runtime.Allocator, counts: Alloc_Counts }

// Passes everything to the allocator underneath, counting as it goes. A
// resize counts as an allocation of what it grows by.
@(private)
counting_allocator :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, alignment: int, old_memory: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed:   heap.counts.allocs += 1; heap.counts.bytes += size
	case .Resize, .Resize_Non_Zeroed: heap.counts.allocs += 1; heap.counts.bytes += max(size - old_size, 0)
	case .Free:                       heap.counts.frees += 1
	}
	return heap.backing.procedure(heap.backing.data, mode, size, alignment, old_memory, old_size, loc)
}

// Bytes in use in the temp allocator, if it is the runtime's own.
@(private)
temp_used :: proc() -> int {
	if context.temp_allocator.procedure != runtime.default_temp_allocator_proc do return 0
	return int((^runtime.Default_Temp_Allocator)(context.temp_allocator.data).arena.total_used)
}

// ---------------------------------------------------------------------------
// Running

// Opens a window and calls frame whenever the UI needs to be redrawn.
// init, if given, runs once after the GL context exists. before_draw, if
// given, runs once per frame drawn, after frame has settled and before frost
// draws: render what draw_image shows (a 3D view, say) there, since frame
// itself may run more than once. titlebar_height, with unified_titlebar, is the
// height of your own top bar: the macOS window buttons sit in its middle.
run :: proc(title: string, frame: proc(), width: f32 = 1180, height: f32 = 760, init: proc() = nil, before_draw: proc() = nil, unified_titlebar := false, titlebar_height: f32 = 0) {
	ctx.user_frame = frame
	ctx.user_init = init
	ctx.before_draw = before_draw
	ctx.start = tm.tick_now()
	// The app runs with its allocations counted, for F12. The temp allocator
	// stays as it is: the runtime's temp guards only work on its own.
	heap.backing = context.allocator
	context.allocator = {counting_allocator, nil}
	if s := os.get_env("FROST_SCRIPT", context.allocator); s != "" {
		ctx.script = {active = true, steps = strings.split(s, ";")}
	}
	// No depth buffer and no MSAA: shapes and text are antialiased in the shader.
	ctx.window = glass.create_window(setup, render, {title = title, size = {width, height}, unified_titlebar = unified_titlebar, titlebar_height = titlebar_height})
	ctx.window.hit_test = window_hit_test
	glass.run()
}

@(private)
setup :: proc() {
	renderer_init()
	fonts_init()
	if ctx.user_init != nil do ctx.user_init()
}

// Something outside of input changed what should be on screen.
request_redraw :: proc() { ctx.redraw = true }

// Make sure a frame runs again in at most `seconds`.
wake_after :: proc(seconds: f64) {
	ctx.wake_at = min(ctx.wake_at, ctx.time + seconds)
}

// glass calls this when there is input. Anything else that needs a frame
// has to ask for it: an animation (redraw) or a timer (wake_after).
@(private)
render :: proc() -> bool {
	w := ctx.window
	t0 := tm.tick_now()
	ctx.time = tm.duration_seconds(tm.tick_diff(ctx.start, t0))
	ctx.dt = min(w.dt, 1.0/50)
	if ctx.script.record != nil {
		ctx.script.clock += 1.0/60
		ctx.time, ctx.dt = ctx.script.clock, 1.0/60
	}
	ctx.redraw = false
	ctx.wake_at = math.F64_MAX
	heap.counts = {}
	gather_input()
	script_step()

	for _ in 0..<4 {
		ctx.relayout = false
		begin_frame()
		ctx.user_frame()
		end_frame()
		if !ctx.relayout do break
		// Declared with sizes that turned out wrong: once more, with the
		// input already handled and the animations standing still.
		ctx.mouse_pressed, ctx.mouse_released, ctx.scroll_px, ctx.dt = {}, {}, 0, 0
		clear(&ctx.keys)
		clear(&ctx.text_input)
	}
	if ctx.relayout do ctx.redraw = true
	if ctx.before_draw != nil do ctx.before_draw()
	renderer_flush(w.size, ctx.theme.bg, F.atlas)
	ctx.frame_ms = f32(tm.duration_milliseconds(tm.tick_since(t0)))
	ctx.frame_allocs, ctx.frame_temp = heap.counts, temp_used()
	if ctx.frame_ms > SLOW_MS {
		ctx.slow[ctx.slow_next % len(ctx.slow)] = {ctx.time, ctx.frame_ms, 0}
		ctx.slow_next += 1
	}
	// Asked for at once, this frame should have come one refresh after the
	// last; each one more it took is a refresh that showed the old frame.
	if ctx.wanted_next && w.refresh > 0 && ctx.script.record == nil {
		if missed := int(math.round(w.dt / w.refresh)) - 1; missed > 0 {
			ctx.slow[ctx.slow_next % len(ctx.slow)] = {ctx.time, 0, missed}
			ctx.slow_next += 1
		}
	}
	script_shot()
	free_all(context.temp_allocator)

	ctx.wanted_next = ctx.redraw || ctx.script.active
	if ctx.wanted_next {
		glass.request_frame(w, 0)
	} else if ctx.wake_at < math.F64_MAX {
		glass.request_frame(w, f32(max(ctx.wake_at - ctx.time, 0.001)))
	}
	return true
}

// ---------------------------------------------------------------------------
// Input

@(private)
gather_input :: proc() {
	w := ctx.window
	s := w.scale if w.scale > 0 else 1
	ctx.scale = s
	ctx.size = w.size / s
	ctx.mouse = w.pointer.pos / s
	ctx.mods = w.modifiers
	for b in 0..<3 do ctx.mouse_down[b] = w.pointer.buttons[b]

	// Everything that happened since the last frame, in order. A tap that
	// starts and ends between two frames is still a press and a release.
	ctx.mouse_pressed, ctx.mouse_released = {}, {}
	clear(&ctx.keys)
	clear(&ctx.text_input)
	for e, i in w.events {
		// frost follows one pointer; other fingers are ignored
		pointer := e.pointer == w.pointer.id && e.button < 3
		#partial switch e.kind {
		case .Pointer_Down:
			if !pointer do continue
			ctx.mouse_pressed[e.button] = true
			if e.button == 0 do ctx.click_count = max(e.clicks, 1)
		case .Pointer_Up:
			if pointer do ctx.mouse_released[e.button] = true
		case .Key_Down:
			append(&ctx.keys, e)
		case .Text:
			buf, n := utf8.encode_rune(e.char)
			append(&ctx.text_input, ..buf[:n])
			// glass sends a key's text right after the key.
			if k := len(ctx.keys); k > 0 && i > 0 && w.events[i - 1].kind == .Key_Down && ctx.keys[k - 1].char == 0 {
				ctx.keys[k - 1].char = e.char
			} else {
				append(&ctx.keys, glass.Event{kind = .Key_Down, char = e.char, modifiers = e.modifiers})
			}
		}
	}

	// With a unified title bar the system's window buttons sit on our content.
	ctx.titlebar_inset = 0
	if c := w.window_controls; c[2] > 0 do ctx.titlebar_inset = {(c[0] + c[2]) / s + 12, w.titlebar.y / s}

	// Scrolling: precise (touchpad) deltas are in pixels already, wheel
	// notches are converted to a few lines' worth.
	ctx.scroll_px = w.pointer.scroll_pixels / s + w.pointer.scroll_lines * 40
	ctx.scroll_momentum = w.pointer.momentum
}

// glass asks this on a press: is that spot ours, or does it move the window?
// It is title bar where the app declared a window_drag_region and no widget
// was drawn on top of it.
@(private)
window_hit_test :: proc(pos: [2]f32) -> glass.Hit {
	p := pos / ctx.scale
	in_region := false
	for r in ctx.drag_prev do if contains(r, p) do in_region = true
	if !in_region || ctx.script.active do return .Client
	for h in ctx.hits_prev do if contains(h.rect, p) do return .Client
	return .Caption
}

// Marks a key event as handled, so nothing later in the frame sees it.
consume :: proc(e: ^glass.Event) { e.key, e.char = .none, 0 }

// True once per press (and per key repeat) of key, whatever the modifiers.
// The event is consumed so later widgets in the frame do not see it.
key_pressed :: proc(key: glass.Key) -> bool {
	for &e in ctx.keys {
		if e.key == key {
			consume(&e)
			return true
		}
	}
	return false
}

// True when key is pressed with exactly these modifiers (Shift included).
shortcut :: proc(key: glass.Key, mods: glass.Modifiers = {PRIMARY}) -> bool {
	for &e in ctx.keys {
		if e.key == key && e.modifiers == mods {
			consume(&e)
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------
// Frame

// The topmost of the rects under p.
@(private)
top_hit :: proc(hits: []Hit, p: [2]f32) -> (id: ID, layer: Layer) {
	for h in hits do if contains(h.rect, p) && h.layer >= layer do id, layer = h.id, h.layer
	return
}

@(private) ROOT :: ID(0x9E3779B97F4A7C15)

@(private)
begin_frame :: proc() {
	ctx.frame += 1
	w := ctx.window
	dark := ctx.theme_mode == .Dark || (ctx.theme_mode == .System && w.theme == .Dark)
	ctx.theme = DARK if dark else LIGHT
	if ctx.accent.a > 0 do ctx.theme.accent = ctx.accent
	ctx.cursor = .Arrow
	ctx.opacity = 1

	renderer_begin(w.size)
	clear(&ctx.clips)

	// Hover comes from the last frame's rects: the topmost one under the
	// mouse. A widget being dragged keeps the mouse to itself.
	ctx.hot, ctx.hot_layer = top_hit(ctx.hits_prev[:], ctx.mouse)
	if ctx.active != 0 && ctx.hot != ctx.active do ctx.hot = 0
	if ctx.hot != ctx.hover_id {
		ctx.hover_id = ctx.hot
		ctx.hover_since = ctx.time
	}
	ctx.scroll_target = 0
	if ctx.scroll_px != 0 {
		if id, layer := top_hit(ctx.scrolls_prev[:], ctx.mouse); layer >= ctx.hot_layer do ctx.scroll_target = id
	}

	clear(&ctx.hits)
	clear(&ctx.scrolls)
	clear(&ctx.focus_order)
	clear(&ctx.drag_rects)
	clear(&ctx.id_used)
	clear(&ctx.id_stack)
	append(&ctx.id_stack, ROOT)
	ctx.active_seen = false
	ctx.press_claimed = false
	ctx.focus_seen = false
	ctx.tooltip_text = ""

	if ctx.focus_next != 0 {
		ctx.focus = ctx.focus_next
		ctx.focus_next = 0
	}

	clear(&ctx.layouts)
	push_layout(.Plain, .Column, {0, 0, ctx.size.x, ctx.size.y}, 0, 0, false, ROOT)
}

@(private)
end_frame :: proc() {
	for len(ctx.layouts) > 0 do end_layout()

	draw_toasts()
	draw_tooltip()
	if ctx.show_stats do draw_stats()

	if ctx.active != 0 && !ctx.active_seen do ctx.active = 0
	if ctx.focus != 0 && !ctx.focus_seen do ctx.focus = 0
	if ctx.popup != 0 && ctx.popup_frame != ctx.frame do ctx.popup = 0 // nobody drew it, so it is gone

	// A press nobody claimed takes focus away.
	if ctx.mouse_pressed[0] && !ctx.press_claimed do ctx.focus = 0
	if ctx.mouse_pressed[0] do ctx.focus_visible = false

	for &e in ctx.keys {
		#partial switch e.key {
		case .tab:
			// Tab / Shift+Tab move keyboard focus between focusable widgets.
			n := len(ctx.focus_order)
			if n == 0 do continue
			i := -1
			for id, k in ctx.focus_order do if id == ctx.focus do i = k
			ctx.focus = ctx.focus_order[(i - 1 + n) % n if .Shift in e.modifiers else (i + 1) % n]
			ctx.focus_visible = true
			ctx.redraw = true
		case .escape:
			ctx.focus = 0
		case .Q:
			if e.modifiers == {PRIMARY} do os.exit(0)
		case .f12:
			ctx.show_stats = !ctx.show_stats
			ctx.redraw = true
		}
	}

	// The rects we just built are what the next frame hovers against. If
	// the mouse is over something else now than when this frame started,
	// the frame we drew is already stale: draw another.
	ctx.hits, ctx.hits_prev = ctx.hits_prev, ctx.hits
	ctx.scrolls, ctx.scrolls_prev = ctx.scrolls_prev, ctx.scrolls
	ctx.drag_rects, ctx.drag_prev = ctx.drag_prev, ctx.drag_rects
	new_hot, _ := top_hit(ctx.hits_prev[:], ctx.mouse)
	if ctx.active != 0 && new_hot != ctx.active do new_hot = 0
	if new_hot != ctx.hot do ctx.redraw = true

	ctx.window.cursor = ctx.cursor

	if F.overflowed {
		F.overflowed = false
		atlas_reset()
		ctx.redraw = true
	}

	// Forget state nobody has asked for in a long while.
	if ctx.frame % 600 == 0 {
		for id, st in ctx.states {
			if ctx.time - st.time > 300 {
				free(st)
				delete_key(&ctx.states, id)
			}
		}
	}
}

// ---------------------------------------------------------------------------
// IDs and state

// IDs come from the call site plus how many times that call site has run
// in the current container this frame, so loops and helper procs work
// without any manual IDs. scope gives items in a reorderable list a
// stable identity.
make_id :: proc(loc: runtime.Source_Code_Location, extra: u64 = 0) -> ID {
	seed := u64(ctx.id_stack[len(ctx.id_stack)-1])
	h := seed ~ (u64(uintptr(raw_data(loc.file_path))) * 0x100000001B3)
	h = (h ~ (u64(loc.line) << 20 | u64(loc.column))) * 0x9E3779B97F4A7C15
	h = (h ~ extra) * 0xC2B2AE3D27D4EB4F
	h ~= h >> 29
	n := ctx.id_used[h]
	ctx.id_used[h] = n + 1
	if n > 0 do h = (h ~ u64(n)) * 0xFF51AFD7ED558CCD
	return ID(h | 1)
}

push_id :: proc(id: ID) { append(&ctx.id_stack, id) }
pop_id  :: proc()       { pop(&ctx.id_stack) }

// Everything declared in the rest of the block gets its identity from key
// instead of from its position: `ui.scope(item.key)` at the top of a loop body.
@(deferred_none=pop_id)
scope :: proc(key: union{int, string}) {
	seed := u64(ctx.id_stack[len(ctx.id_stack)-1])
	switch v in key {
	case int:    push_id(ID((seed ~ u64(v)) * 0x9E3779B97F4A7C15 | 1))
	case string: push_id(ID(hash.fnv64a(transmute([]u8)v, seed) | 1))
	}
}

// Persistent state for id. fresh is true the first frame it exists.
state :: proc(id: ID) -> (st: ^State, fresh: bool) #optional_ok {
	p, ok := ctx.states[id]
	if !ok {
		p = new(State)
		p.born = ctx.time
		ctx.states[id] = p
		fresh = true
	}
	if p.frame != ctx.frame do p.prev_frame = p.frame
	p.frame = ctx.frame
	p.time = ctx.time
	return p, fresh
}

// True the first frame a widget is shown after not being shown.
@(private)
appeared :: proc(st: ^State, fresh: bool) -> bool {
	return fresh || st.prev_frame + 1 < ctx.frame
}

// Smoothly moves a value towards target (exponential, frame-rate
// independent) and keeps frames coming until it gets there.
anim :: proc(id: ID, slot: int, target: f32, speed: f32 = 22) -> f32 {
	st := state(id)
	v := &st.anim[slot]
	if st.born == ctx.time || speed <= 0 { // new: nothing to move from
		v^ = target
		return target
	}
	d := target - v^
	if abs(d) < 0.003 {
		v^ = target
	} else {
		v^ += d * (1 - math.exp(-speed * ctx.dt))
		ctx.redraw = true
	}
	return v^
}

// Keeps what a pass learned for the next one. If that is not what this
// pass assumed, it was laid out wrong and is declared again before it is shown.
@(private)
remember :: proc(slot: ^f32, v: f32) {
	if abs(slot^ - v) > 0.5 {
		slot^ = v
		ctx.relayout = true
	}
}

// ---------------------------------------------------------------------------
// Interaction

Interaction :: struct {
	hovered:  bool, // mouse is over it (and nothing on top of it)
	pressed:  bool, // mouse went down on it this frame
	down:     bool, // being held / dragged
	clicked:  bool, // released over it after being pressed on it
	released: bool, // released, anywhere
	right:    bool, // right-clicked this frame
	double:   bool, // second click of a double click
	focused:  bool, // has keyboard focus
}

// The one place widgets turn a rect into hover/press/click state.
interact :: proc(id: ID, r: Rect, focusable := false) -> (res: Interaction) {
	if vis := intersect(r, clip_rect()); vis.w > 0 && vis.h > 0 {
		append(&ctx.hits, Hit{id, vis, R.layer})
	}
	if focusable do append(&ctx.focus_order, id)

	res.hovered = ctx.hot == id
	if res.hovered && ctx.mouse_pressed[0] && ctx.active == 0 {
		ctx.active = id
		ctx.press_claimed = true
		res.pressed = true
		res.double = ctx.click_count == 2
		if focusable do ctx.focus = id
	}
	if ctx.active == id {
		ctx.active_seen = true
		res.down = true
		if ctx.mouse_released[0] || !ctx.mouse_down[0] && !ctx.mouse_pressed[0] {
			res.released = true
			res.clicked = res.hovered
			res.down = false
			ctx.active = 0
		}
	}
	res.right = res.hovered && ctx.mouse_pressed[1]
	if ctx.focus == id {
		ctx.focus_seen = true
		res.focused = true
	}
	ctx.last_rect = r
	ctx.last_hovered = res.hovered
	return
}

focus :: proc(id: ID) { ctx.focus_next = id; ctx.redraw = true }

set_cursor :: proc(c: glass.Cursor) { ctx.cursor = c }

// Clicks on empty space in the current layout (or in r) drag the window,
// and double clicks zoom it: for apps that draw their own title bar.
window_drag_region :: proc(r: Maybe(Rect) = nil) {
	area := intersect(r.? or_else cur().outer, clip_rect())
	if area.w > 0 && area.h > 0 do append(&ctx.drag_rects, area)
}

// ---------------------------------------------------------------------------
// Clipping and layers

clip_rect :: proc() -> Rect {
	c := R.clip
	s := ctx.scale
	return {c[0]/s, c[1]/s, (c[2]-c[0])/s, (c[3]-c[1])/s}
}

push_clip :: proc(r: Rect) {
	append(&ctx.clips, R.clip)
	s := ctx.scale
	c := R.clip
	R.clip = {
		max(c[0], math.round(r.x*s)), max(c[1], math.round(r.y*s)),
		min(c[2], math.round((r.x+r.w)*s)), min(c[3], math.round((r.y+r.h)*s)),
	}
}

pop_clip :: proc() {
	R.clip = pop(&ctx.clips)
}

// Draws above everything in the layers below, unclipped. Put the returned
// values back with restore_layer.
@(private)
set_layer :: proc(l: Layer) -> (prev: Layer, prev_clip: [4]f32) {
	prev, prev_clip = R.layer, R.clip
	R.layer = l
	R.clip = {0, 0, ctx.window.size.x, ctx.window.size.y}
	return
}

@(private)
restore_layer :: proc(l: Layer, clip: [4]f32) {
	R.layer = l
	R.clip = clip
}

// ---------------------------------------------------------------------------
// Layout

@(private)
cur :: #force_inline proc() -> ^Layout { return &ctx.layouts[len(ctx.layouts)-1] }

@(private)
gap_or :: proc(gap: f32) -> f32 { return ctx.theme.gap if gap < 0 else gap }

// A share of the space the layout's fixed items left over last pass.
@(private)
flex :: proc(l: ^Layout, least: f32) -> f32 {
	v := max(l.st.f[4] / max(l.st.f[5], 1), least)
	l.flex += 1
	l.flexed += v
	return v
}

// Where the next item goes. w/h: > 0 exact, AUTO natural (or FILL if
// `fill`), FILL as above. The item is not committed until child_done, so
// containers can grow.
@(private)
layout_place :: proc(l: ^Layout, nat: [2]f32, w, h: f32, fill: bool) -> Rect {
	switch l.dir {
	case .Column:
		y := l.cursor.y + (0 if l.first else l.gap)
		ww := w if w > 0 else (l.rect.w if w == FILL || fill else min(nat.x, l.rect.w))
		hh := h if h > 0 else (flex(l, nat.y) if h == FILL else nat.y)
		x := l.rect.x
		if l.align == .Center do x += math.round((l.rect.w - ww) / 2)
		if l.align == .End    do x += l.rect.w - ww
		return {x, y, ww, hh}
	case .Row:
		x := l.cursor.x + (0 if l.first else l.gap)
		ww := w if w > 0 else (flex(l, 20) if w == FILL || fill else nat.x)
		hh := h if h > 0 else (l.rect.h if h == FILL || !l.auto_h && nat.y == 0 else nat.y)
		y := l.rect.y if l.auto_h else l.rect.y + math.round((l.rect.h - hh) / 2)
		return {x, y, ww, hh}
	case .Grid:
		cw := (l.rect.w - l.gap * f32(l.cols - 1)) / f32(l.cols)
		return {math.round(l.rect.x + f32(l.col) * (cw + l.gap)), l.row_y, math.round(cw), h if h > 0 else nat.y}
	}
	return {}
}

@(private)
child_done :: proc(l: ^Layout, r: Rect) {
	switch l.dir {
	case .Column:
		l.cursor.y = r.y + r.h
	case .Row:
		l.cursor.x = r.x + r.w
	case .Grid:
		l.row_bottom = max(l.row_bottom, r.y + r.h)
		l.col += 1
		if l.col == l.cols do grid_next_row(l)
	}
	l.first = false
	l.extent = {max(l.extent.x, r.x + r.w), max(l.extent.y, r.y + r.h)}
}

// f[0] is how tall the current row of the grid came out last pass.
@(private)
grid_row :: proc(l: ^Layout) -> ^State {
	st := state(l.id + ID(l.row + 1) * 2)
	return st
}

@(private)
grid_next_row :: proc(l: ^Layout) {
	if l.col == 0 do return
	remember(&grid_row(l).f[0], l.row_bottom - l.row_y)
	l.row_y = l.row_bottom + l.gap
	l.cursor.y = l.row_bottom
	l.col = 0
	l.row += 1
}

// Reserves a rect for a widget in the current layout. Most widgets call
// this; it is public so custom widgets can too.
place :: proc(nat: [2]f32, w: f32 = AUTO, h: f32 = AUTO, fill := false) -> Rect {
	l := cur()
	r := layout_place(l, nat, w, h, fill)
	child_done(l, r)
	return r
}

// The rect of a container of the given size in the current layout.
@(private)
container_rect :: proc(w, h: f32) -> Rect {
	return layout_place(cur(), {max(w, 0), 0}, w, h, true)
}

@(private)
push_layout :: proc(kind: Layout_Kind, dir: Dir, outer: Rect, pad: f32, gap: f32, auto_h: bool, id: ID) -> ^Layout {
	st := state(id)
	l := Layout{kind = kind, dir = dir, id = id, st = st, outer = outer, pad = pad, gap = gap, auto_h = auto_h, first = true}
	l.rect = inset(outer, pad)
	l.cursor = {l.rect.x, l.rect.y}
	l.extent = l.cursor
	l.row_y, l.row_bottom = l.rect.y, l.rect.y
	append(&ctx.layouts, l)
	push_id(id)
	return cur()
}

// Ends the current layout: remembers what it learned and takes its final
// rect from the parent. Returns that rect.
@(private)
end_layout :: proc() -> Rect {
	l := pop(&ctx.layouts)
	pop_id()
	if l.dir == .Grid do grid_next_row(&l)

	// What the spacers and FILL items share next pass.
	main := 0 if l.dir == .Row else 1
	limit := l.rect.x + l.rect.w if l.dir == .Row else l.rect.y + l.rect.h
	remember(&l.st.f[4], max(limit - (l.cursor[main] - l.flexed), 0))
	remember(&l.st.f[5], f32(l.flex))

	content := [2]f32{l.extent.x - l.outer.x + l.pad, l.extent.y - l.outer.y + l.pad}
	if l.first do content = 2 * l.pad
	if l.kind != .Plain || l.auto_w {
		remember(&l.st.f[2], content.x)
		remember(&l.st.f[3], content.y)
	}
	final := l.outer
	if l.auto_w do final.w = content.x
	if l.auto_h do final.h = content.y

	if l.kind == .Scroll do final = scroll_end(&l)
	if l.clip do pop_clip()
	#partial switch l.kind {
	case .Popup:
		restore_layer(l.saved_layer, l.saved_clip)
		ctx.opacity = l.saved_opacity
	case .Plain, .Card, .Box, .Scroll:
		if len(ctx.layouts) > 0 do child_done(cur(), final)
	}
	return final
}

@(private)
_end_bool :: proc(ok: bool) { if ok do end_layout() }

// The space the layout's fixed items leave is split evenly between its
// spacers (and FILL items). In a row, items after a spacer are pushed right.
// With a size it is just that much empty space.
spacer :: proc(size: f32 = 0) {
	l := cur()
	if size > 0 {
		r := layout_place(l, {size, size}, AUTO, AUTO, false)
		if l.dir == .Column do r.w = 0
		child_done(l, r)
		return
	}
	main := 0 if l.dir == .Row else 1
	l.cursor[main] += flex(l, 0)
	l.extent[main] = max(l.extent[main], l.cursor[main])
}

// Vertical space in a column, horizontal in a row.
space :: proc(size: f32) { spacer(size) }

// A vertical stack. By default it is as wide as its content (but lays its
// content out in all the width that is available); FILL stretches it.
@(deferred_out=_end_bool)
column :: proc(w: f32 = AUTO, h: f32 = AUTO, pad: f32 = 0, gap: f32 = -1, align := Align.Start, loc := #caller_location) -> bool {
	id := make_id(loc)
	p := cur()
	auto_w := w == AUTO && p.dir == .Row
	r := layout_place(p, {max(w, 0), 0}, w, h, !auto_w)
	if auto_w {
		// The width it had, plus what the row has left.
		st := state(id)
		r.w = st.f[2] + p.st.f[4]
	}
	l := push_layout(.Plain, .Column, r, pad, gap_or(gap), h == AUTO, id)
	l.align = align
	l.auto_w = auto_w
	return true
}

// A horizontal run of items, vertically centered in a row of height h.
// h = AUTO makes the row as tall as its tallest item (top aligned).
@(deferred_out=_end_bool)
row :: proc(h: f32 = -2, gap: f32 = -1, pad: f32 = 0, w: f32 = FILL, loc := #caller_location) -> bool {
	hh := ctx.theme.control_h + 2 * pad if h == -2 else h
	p := cur()
	r := layout_place(p, {0, hh}, w, FILL if hh == AUTO && p.dir == .Row else hh, true)
	push_layout(.Plain, .Row, r, pad, gap_or(gap), hh == AUTO, make_id(loc))
	return true
}

// Lays out the following containers/widgets in `cols` equal columns,
// wrapping into as many rows as needed. Cards in a row get equal heights.
@(deferred_out=_end_bool)
grid :: proc(cols: int, gap: f32 = -1, loc := #caller_location) -> bool {
	l := push_layout(.Plain, .Grid, container_rect(FILL, AUTO), 0, ctx.theme.gap * 1.5 if gap < 0 else gap, true, make_id(loc))
	l.cols = max(cols, 1)
	return true
}

// Centers its content in the available space (both axes): a column with a
// spacer above and below.
@(deferred_out=_end_center)
center :: proc(w: f32 = FILL, h: f32 = FILL, loc := #caller_location) -> bool {
	l := push_layout(.Plain, .Column, container_rect(w, h), 0, ctx.theme.gap, false, make_id(loc))
	l.align = .Center
	spacer()
	return true
}

@(private)
_end_center :: proc(ok: bool) {
	spacer()
	end_layout()
}

// A docked region cut from the side of the current layout: sidebars,
// toolbars, status bars. Resizable panels get a drag handle on their
// inner edge and remember their size.
@(deferred_out=_end_bool)
panel :: proc(side: Side, size: f32 = 0, pad: f32 = -1, gap: f32 = -1, bg: Color = {}, border := true, resizable := false, min_size: f32 = 140, max_size: f32 = 640, loc := #caller_location) -> bool {
	id := make_id(loc)
	p := cur()
	st, fresh := state(id)
	if fresh do st.f[0] = size
	sz := st.f[0]
	if sz == 0 do sz = st.f[3] // auto: as tall as its content
	rem := Rect{p.rect.x, p.cursor.y, p.rect.w, p.rect.y + p.rect.h - p.cursor.y}
	r: Rect
	switch side {
	case .Left:
		r = {rem.x, rem.y, sz, rem.h}
		p.rect.x += sz; p.rect.w -= sz; p.cursor.x = p.rect.x
	case .Right:
		r = {rem.x + rem.w - sz, rem.y, sz, rem.h}
		p.rect.w -= sz
	case .Top:
		r = {rem.x, rem.y, rem.w, sz}
		p.cursor.y += sz
		p.first = true
	case .Bottom:
		r = {rem.x, rem.y + rem.h - sz, rem.w, sz}
		p.rect.h -= sz
	case .Fill:
		r = rem
		p.cursor.y = rem.y + rem.h
	}

	t := ctx.theme
	fill := bg if bg.a > 0 else (t.panel if side != .Fill else Color{})
	if fill.a > 0 do draw_rect(r, fill)
	if border {
		b := t.border
		switch side {
		case .Left:   draw_rect({r.x + r.w - 1, r.y, 1, r.h}, b)
		case .Right:  draw_rect({r.x, r.y, 1, r.h}, b)
		case .Top:    draw_rect({r.x, r.y + r.h - 1, r.w, 1}, b)
		case .Bottom: draw_rect({r.x, r.y, r.w, 1}, b)
		case .Fill:
		}
	}

	if resizable && (side == .Left || side == .Right) {
		hx := r.x + r.w - 3 if side == .Left else r.x - 3
		hr := Rect{hx, r.y, 6, r.h}
		hid := id + 2
		res := interact(hid, hr)
		if res.hovered || res.down do set_cursor(.Resize_Horizontal)
		if res.down {
			mx := ctx.mouse.x
			st.f[0] = clamp(mx - r.x if side == .Left else r.x + r.w - mx, min_size, max_size)
		}
		a := anim(hid, 0, 1 if res.hovered || res.down else 0, 14)
		if a > 0.01 {
			lx := r.x + r.w - 1 if side == .Left else r.x
			draw_rect({lx - 1, r.y, 2, r.h}, alpha(t.accent, a))
		}
	}

	pd := t.pad if pad < 0 else pad
	push_clip(r)
	l := push_layout(.Panel, .Column, r, pd, gap_or(gap), false, id)
	l.clip = true
	return true
}

// ---------------------------------------------------------------------------
// Geometry helpers

contains :: #force_inline proc(r: Rect, p: [2]f32) -> bool {
	return p.x >= r.x && p.y >= r.y && p.x < r.x + r.w && p.y < r.y + r.h
}

intersect :: proc(a, b: Rect) -> Rect {
	x0, y0 := max(a.x, b.x), max(a.y, b.y)
	x1, y1 := min(a.x + a.w, b.x + b.w), min(a.y + a.h, b.y + b.h)
	return {x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)}
}

inset :: proc(r: Rect, d: f32) -> Rect {
	return {r.x + d, r.y + d, max(r.w - 2*d, 0), max(r.h - 2*d, 0)}
}

inset_xy :: proc(r: Rect, dx, dy: f32) -> Rect {
	return {r.x + dx, r.y + dy, max(r.w - 2*dx, 0), max(r.h - 2*dy, 0)}
}

offset_rect :: proc(r: Rect, d: [2]f32) -> Rect {
	return {r.x + d.x, r.y + d.y, r.w, r.h}
}

// The space left in the current layout.
remaining :: proc() -> Rect {
	l := cur()
	if l.dir == .Row do return {l.cursor.x, l.rect.y, l.rect.x + l.rect.w - l.cursor.x, l.rect.h}
	return {l.rect.x, l.cursor.y, l.rect.w, l.rect.y + l.rect.h - l.cursor.y}
}

// ---------------------------------------------------------------------------
// Scripted input and screenshots, for tests and docs:
//   FROST_SCRIPT="wait 3; move 100 200; click; type hello; key enter; shot out.png; quit"
//
// "record FILE" appends every frame from then on to FILE, as raw RGBA rows
// top-down, until "stop"; the size goes to stderr. While it records, the
// clock runs at exactly 1/60 s a frame however long a frame takes to save,
// so the animations come out smooth:
//   ffmpeg -f rawvideo -pix_fmt rgba -s WxH -r 60 -i FILE out.mp4

@(private) Script :: struct {
	active: bool,
	steps:  []string,
	i:      int,
	wait:   int,      // frames
	shot:   string,
	moved:  bool,     // the script owns the pointer from its first move on
	mouse:  [2]f32,
	record: ^os.File, // every frame goes here, from "record" to "stop"
	clock:  f64,      // the time while recording
}

// Runs the script up to its next step that needs a frame to pass. The steps
// write straight into this frame's input.
@(private)
script_step :: proc() {
	sc := &ctx.script
	if !sc.active do return
	if sc.moved do ctx.mouse = sc.mouse // not steered by the real mouse passing over the window
	if sc.wait > 0 { sc.wait -= 1; return }
	num :: proc(s: string) -> f32 { v, _ := strconv.parse_f32(s); return v }
	for sc.i < len(sc.steps) {
		step := strings.trim_space(sc.steps[sc.i])
		sc.i += 1
		parts := strings.fields(step, context.temp_allocator)
		if len(parts) == 0 do continue
		switch parts[0] {
		case "wait":
			sc.wait = int(num(parts[1]))
		case "move":
			sc.moved, sc.mouse = true, {num(parts[1]), num(parts[2])}
			ctx.mouse = sc.mouse
			sc.wait = 1
		case "down":
			ctx.mouse_pressed[0], ctx.mouse_down[0], ctx.window.pointer.buttons[0] = true, true, true
			ctx.click_count = 1
		case "up":
			ctx.mouse_released[0], ctx.mouse_down[0], ctx.window.pointer.buttons[0] = true, false, false
		case "click", "dclick", "rclick":
			b := 1 if parts[0] == "rclick" else 0
			ctx.mouse_pressed[b], ctx.mouse_released[b] = true, true
			ctx.click_count = 2 if parts[0] == "dclick" else 1
			sc.wait = 1
		case "scroll": // "scroll DY" or "scroll DX DY", then "momentum" for scrolling after the fingers lifted
			ctx.scroll_momentum = parts[len(parts) - 1] == "momentum"
			if ctx.scroll_momentum do parts = parts[:len(parts) - 1]
			ctx.scroll_px = {0, num(parts[1])} if len(parts) == 2 else {num(parts[1]), num(parts[2])}
		case "type":
			text := strings.trim_prefix(step, "type ")
			append(&ctx.text_input, text)
			for r in text do append(&ctx.keys, glass.Event{kind = .Key_Down, char = r})
		case "key":
			// "key primary shift Z": modifiers, then a glass.Key by name.
			e := glass.Event{kind = .Key_Down}
			name := parts[len(parts)-1]
			for p in parts[1:len(parts)-1] {
				switch p {
				case "cmd":     e.modifiers += {.Super}
				case "ctrl":    e.modifiers += {.Control}
				case "shift":   e.modifiers += {.Shift}
				case "alt":     e.modifiers += {.Alt}
				case "primary": e.modifiers += {PRIMARY}
				}
			}
			switch name {
			case "left", "right", "up", "down": name = strings.concatenate({"arrow_", name}, context.temp_allocator)
			case: if len(name) == 1 do name = strings.to_upper(name, context.temp_allocator)
			}
			e.key, _ = reflect.enum_from_name(glass.Key, name)
			ctx.mods = e.modifiers
			append(&ctx.keys, e)
		case "theme":
			ctx.theme_mode = .Dark if parts[1] == "dark" else .Light
			continue
		case "size":
			glass.set_size(ctx.window, {num(parts[1]), num(parts[2])} * ctx.scale)
			sc.wait = 3
		case "shot":
			sc.shot = strings.clone(parts[1])
		case "record":
			// The size first: FILE can be a pipe to an encoder that needs it,
			// and opening a pipe waits for the other end.
			fmt.eprintf("frost: recording %dx%d\n", int(ctx.window.size.x), int(ctx.window.size.y))
			f, err := os.open(parts[1], {.Write, .Create, .Trunc}, os.Permissions_Default_File)
			if err != nil {
				fmt.eprintln("frost: can't record to", parts[1], err)
				continue
			}
			sc.record, sc.clock = f, ctx.time
		case "stop":
			if sc.record != nil do os.close(sc.record)
			sc.record = nil
			continue
		case "quit":
			os.exit(0)
		}
		return
	}
	sc.active = false
}

// Writes the frame that was just drawn to the file a "shot" step named.
@(private)
script_shot :: proc() {
	sc := &ctx.script
	if sc.shot == "" && sc.record == nil do return
	w, h := i32(ctx.window.size.x), i32(ctx.window.size.y)
	pixels := make([]u8, int(w * h * 4), context.temp_allocator)
	gl.PixelStorei(gl.PACK_ALIGNMENT, 1)
	// The window's back buffer, or the framebuffer a headless window draws into.
	fbo: i32
	gl.GetIntegerv(gl.READ_FRAMEBUFFER_BINDING, &fbo)
	gl.ReadBuffer(gl.BACK if fbo == 0 else gl.COLOR_ATTACHMENT0)
	gl.ReadPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, raw_data(pixels))
	// GL rows run bottom-up, image rows top-down.
	row := int(w * 4)
	rgba := make([]u8, len(pixels), context.temp_allocator)
	for y in 0..<int(h) do copy(rgba[y*row:][:row], pixels[(int(h)-1-y)*row:][:row])
	if sc.record != nil do os.write(sc.record, rgba)
	if sc.shot != "" do save_png(strings.clone_to_cstring(sc.shot, context.temp_allocator), w, h, rgba)
	sc.shot = ""
}
