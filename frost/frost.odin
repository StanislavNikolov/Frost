package frost

/*
frost - an immediate mode UI for glass + drawjoy.

	main :: proc() { ui.run("Hello", frame) }
	frame :: proc() {
		if ui.button("Click me") do count += 1
		ui.text("Clicked", count, "times")
	}

The whole UI is re-declared every frame, but a frame only runs when something
happened: input, a running animation, a timer or request_redraw(). Idle
windows cost nothing.

Layout is single pass. Widgets are placed as they are declared; anything that
can only be known at the end of a container (its height, where a spacer puts
the things after it, centering) is resolved by patching or translating the
primitives and hit rects it already emitted. Hit testing uses the previous
frame's final rects, so a click always lands on what was on screen.
*/

import "base:runtime"
import tm "core:time"
import "core:math"
import "core:os"
import "core:strings"
import "core:hash"
import "core:fmt"
import glass "../glass"
import dj "../drawjoy"
import gl "vendor:OpenGL"
import stbi "vendor:stb/image"

Rect :: struct { x, y, w, h: f32 }
ID   :: distinct u64

AUTO :: f32(0)  // natural size / fit content
FILL :: f32(-1) // take all remaining space

Mod  :: enum u8 { Shift, Ctrl, Alt, Cmd }
Mods :: bit_set[Mod; u8]

when ODIN_OS == .Darwin {
	PRIMARY :: Mod.Cmd   // the shortcut modifier: Cmd on macOS, Ctrl elsewhere
} else {
	PRIMARY :: Mod.Ctrl
}

Key :: enum u8 {
	None,
	Enter, Escape, Backspace, Delete, Tab, Space,
	Left, Right, Up, Down, Home, End, Page_Up, Page_Down,
	A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
	N0, N1, N2, N3, N4, N5, N6, N7, N8, N9,
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
	Comma, Period, Slash, Minus, Equals, Semicolon, Quote, Backslash, Left_Bracket, Right_Bracket, Grave,
}

Key_Event :: struct {
	key:      Key,
	mods:     Mods,
	repeat:   bool,
	consumed: bool,
}

Cursor :: enum u8 { Arrow, Text, Hand, Resize_H, Resize_V }

Theme_Mode :: enum u8 { System, Light, Dark }

Dir   :: enum u8 { Column, Row, Grid }
Align :: enum u8 { Start, Center, End }

// Generic per-widget storage that survives between frames.
State :: struct {
	frame: u64,
	prev_frame: u64, // the frame before this one in which it was used
	time:  f64,
	anim:  [4]f32,
	f:     [6]f32,
	i:     [4]int,
	flag:  bool,
	ptr:   rawptr,
}

@(private) Hit :: struct {
	id:    ID,
	rect:  Rect,
	layer: Layer,
}

// A position in the emitted output, used to translate everything emitted
// after it once its final offset is known.
@(private) Mark :: struct {
	prims:  [Layer]int,
	hits:   int,
	scrolls: int,
	clip:   [4]f32,
	pos:    f32,
}

// Background primitives emitted before their container's size is known.
@(private) Patch :: struct {
	layer:  Layer,
	bg:     int,
	shadow: int,
	shadow_off: [4]f32, // shadow rect relative to the bg rect (logical)
}

@(private) Layout_Kind :: enum u8 { Plain, Scroll, Panel, Card, Center, Popup, Modal, Box, Float }

@(private) MAX_MARKS :: 4

Layout :: struct {
	kind:      Layout_Kind,
	dir:       Dir,
	id:        ID,
	outer:     Rect,
	rect:      Rect,
	cursor:    [2]f32,
	extent:    [2]f32,
	gap:       f32,
	pad:       f32,
	align:     Align,
	first:     bool,
	auto_h:    bool,
	auto_w:    bool, // fit the width to the content (columns in rows)

	// grid
	cols, col: int,
	row_y, row_bottom: f32,
	cells:     [12]Patch,

	// spacers / alignment
	marks:     [MAX_MARKS]Mark,
	nmarks:    int,
	start:     Mark,
	bias_base: [2]f32,

	// a FILL item in a row is as wide as what is left minus what comes after
	// it, which is only known from the previous frame
	fill_x:    f32,
	has_fill:  bool,

	pending_end: f32,
	saved_gap:   f32,

	bg:        Patch,
	has_bg:    bool,
	clip:      bool,
	scroll_view: Rect,
	side:      Side,
	hovered:   bool,
	box_res:   Interaction,
}

Side :: enum u8 { Left, Right, Top, Bottom, Fill }

Context :: struct {
	window:      ^glass.Window,
	user_frame:  proc(),
	user_init:   proc(),
	theme:       Theme,
	theme_mode:  Theme_Mode,
	accent:      Color,         // overrides the theme accent if alpha > 0
	scale:       f32,
	size:        [2]f32,        // window size in logical pixels
	frame:       u64,
	time:        f64,           // seconds since start
	dt:          f32,
	start:       tm.Tick,
	last_frame:  tm.Tick,

	// Input, in logical pixels
	mouse:          [2]f32,
	mouse_prev:     [2]f32,
	mouse_down:     [3]bool,
	mouse_pressed:  [3]bool,
	mouse_released: [3]bool,
	press_pos:      [2]f32,
	click_count:    int,
	scroll_px:      [2]f32,
	mods:           Mods,
	keys:           [dynamic]Key_Event,
	text_input:     [dynamic]u8,
	mouse_bias:     [2]f32,
	window_focused: bool,
	prev_buttons:   [3]bool,
	prev_size:      [2]f32,
	prev_theme:     glass.Theme,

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
	last_id:        ID,
	last_rect:      Rect,
	last_hovered:   bool,
	drag_rects:     [dynamic]Rect, // this frame's window_drag_region calls
	drag_prev:      [dynamic]Rect,

	// IDs and state
	id_stack:       [dynamic]ID,
	id_used:        map[u64]u32,
	states:         map[ID]^State,

	layouts:        [dynamic]Layout,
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
	cursor:         Cursor,

	// Space the OS keeps for its window buttons when the app draws its own
	// title bar (unified_titlebar): x is the width to leave at the top left.
	titlebar_inset: [2]f32,
	unified_titlebar: bool,

	// Diagnostics
	frame_ms:       f32,
	frame_ms_avg:   f32,
	show_stats:     bool,
	frames_drawn:   u64,
	perf_n:         int,
	perf_sum:       f32,
	perf_max:       f32,
	script:         Script,
}

ctx: Context

// ---------------------------------------------------------------------------
// Running

// Opens a window and calls frame whenever the UI needs to be redrawn.
// init, if given, runs once after the GL context exists.
run :: proc(title: string, frame: proc(), width: f32 = 1180, height: f32 = 760, init: proc() = nil, unified_titlebar := false) {
	ctx.user_frame = frame
	ctx.user_init = init
	ctx.start = tm.tick_now()
	ctx.last_frame = ctx.start
	ctx.opacity = 1
	ctx.wake_at = math.F64_MAX
	init_keymap()
	script_init()
	ctx.unified_titlebar = unified_titlebar
	// No depth buffer and no MSAA: shapes and text are antialiased in the shader.
	ctx.window = glass.create_window(_setup, _render, {title = title, size = {width, height}, unified_titlebar = unified_titlebar})
	ctx.window.hit_test = window_hit_test
	glass.run()
}

@(private)
_setup :: proc() {
	dj.init(only_2d = true)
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

@(private)
_render :: proc() -> bool {
	w := ctx.window
	now := tm.tick_now()
	ctx.time = tm.duration_seconds(tm.tick_diff(ctx.start, now))

	changed := gather_input()
	if ctx.script.active do changed = true
	if !changed && !ctx.redraw && ctx.time < ctx.wake_at {
		schedule_next()
		return false
	}

	ctx.dt = clamp(f32(tm.duration_seconds(tm.tick_diff(ctx.last_frame, now))), 0, 1.0/50)
	ctx.last_frame = now
	ctx.redraw = false
	ctx.wake_at = math.F64_MAX

	t0 := tm.tick_now()
	begin_frame()
	ctx.user_frame()
	end_frame()
	renderer_flush(w.size, ctx.theme.bg, F.atlas)
	ms := f32(tm.duration_milliseconds(tm.tick_since(t0)))
	ctx.frame_ms = ms
	ctx.frame_ms_avg = ctx.frame_ms_avg * 0.9 + ms * 0.1
	ctx.frames_drawn += 1
	when ODIN_DEBUG do if os.get_env("FROST_TRACE", context.temp_allocator) != "" do fmt.println("frame", ctx.frames_drawn, "redraw", ctx.redraw, "wake_in", ctx.wake_at - ctx.time)
	ctx.perf_n += 1
	ctx.perf_sum += ms
	ctx.perf_max = max(ctx.perf_max, ms)

	script_after_flush()
	free_all(context.temp_allocator)
	schedule_next()
	return true
}

// glass calls us when there is input. Anything else that needs a frame has
// to be asked for: an animation (now) or a timer (caret blink, tooltip
// delay, toast expiry).
@(private)
schedule_next :: proc() {
	if ctx.redraw || ctx.script.active {
		glass.request_frame(ctx.window, 0)
	} else if ctx.wake_at < math.F64_MAX {
		glass.request_frame(ctx.window, f32(max(ctx.wake_at - ctx.time, 0.001)))
	}
}

// ---------------------------------------------------------------------------
// Input

@(private) key_map: [256]Key

@(private)
init_keymap :: proc() {
	G :: glass.Key
	key_map[G.enter] = .Enter
	key_map[G.escape] = .Escape
	key_map[G.backspace] = .Backspace
	key_map[G.delete] = .Delete
	key_map[G.tab] = .Tab
	key_map[G.space] = .Space
	key_map[G.arrow_left] = .Left
	key_map[G.arrow_right] = .Right
	key_map[G.arrow_up] = .Up
	key_map[G.arrow_down] = .Down
	key_map[G.home] = .Home
	key_map[G.end] = .End
	key_map[G.page_up] = .Page_Up
	key_map[G.page_down] = .Page_Down
	for i in 0..<26 do key_map[int(G.A) + i] = Key(int(Key.A) + i)
	for i in 0..<10 do key_map[int(G.num0) + i] = Key(int(Key.N0) + i)
	for i in 0..<12 do key_map[int(G.f1) + i] = Key(int(Key.F1) + i)
	key_map[G.comma] = .Comma
	key_map[G.dot] = .Period
	key_map[G.forward_slash] = .Slash
	key_map[G.minus] = .Minus
	key_map[G.equals] = .Equals
	key_map[G.semicolon] = .Semicolon
	key_map[G.quote] = .Quote
	key_map[G.back_slash] = .Backslash
	key_map[G.left_bracket] = .Left_Bracket
	key_map[G.right_bracket] = .Right_Bracket
	key_map[G.apostrophe] = .Grave
}

@(private)
gather_input :: proc() -> (changed: bool) {
	w := ctx.window
	s := w.scale if w.scale > 0 else 1
	if s != ctx.scale || w.size != ctx.prev_size || w.theme != ctx.prev_theme do changed = true
	ctx.scale = s
	ctx.prev_size = w.size
	ctx.prev_theme = w.theme
	ctx.size = w.size / s
	if w.focused != ctx.window_focused do changed = true
	ctx.window_focused = w.focused

	ctx.mouse_prev = ctx.mouse
	// A scripted run must not be steered by the real mouse passing over the window.
	if ctx.script.active && ctx.script.moved do w.pointer.pos = ctx.script.mouse * s
	ctx.mouse = w.pointer.pos / s
	if ctx.mouse != ctx.mouse_prev do changed = true

	mods_of :: proc(m: glass.Modifiers) -> (mods: Mods) {
		if .Shift in m   do mods += {.Shift}
		if .Control in m do mods += {.Ctrl}
		if .Alt in m     do mods += {.Alt}
		if .Super in m   do mods += {.Cmd}
		return
	}
	ctx.mods = mods_of(w.modifiers)

	// Everything that happened since the last frame, in order. A tap that
	// starts and ends between two frames is still a press and a release.
	if len(w.events) > 0 do changed = true
	ctx.mouse_pressed, ctx.mouse_released = {}, {}
	clear(&ctx.keys)
	clear(&ctx.text_input)
	for e in w.events {
		#partial switch e.kind {
		case .Pointer_Down:
			if e.pointer != w.pointer.id do continue // frost follows one pointer; other fingers are ignored
			if e.button >= len(ctx.mouse_pressed) do continue
			ctx.mouse_pressed[e.button] = true
			if e.button == 0 {
				ctx.press_pos = e.pos / s
				ctx.click_count = max(e.clicks, 1)
			}
		case .Pointer_Up:
			if e.pointer != w.pointer.id do continue
			if e.button < len(ctx.mouse_released) do ctx.mouse_released[e.button] = true
		case .Key_Down:
			// With the modifiers as they were when the key went down.
			if k := key_map[u8(e.key)]; k != .None {
				append(&ctx.keys, Key_Event{key = k, mods = mods_of(e.modifiers), repeat = e.repeat})
			}
		case .Text:
			buf, n := encode_rune(e.char)
			append(&ctx.text_input, ..buf[:n])
		}
	}
	for b in 0..<3 {
		ctx.mouse_down[b] = w.pointer.buttons[b]
		if ctx.mouse_down[b] != ctx.prev_buttons[b] do changed = true
		ctx.prev_buttons[b] = ctx.mouse_down[b]
	}

	// With a unified title bar the system's window buttons sit on our content.
	ctx.titlebar_inset = 0
	if c := w.window_controls; c[2] > 0 do ctx.titlebar_inset = {(c[0] + c[2]) / s + 12, w.titlebar.y / s}

	// Scrolling: precise (touchpad) deltas are in pixels already, wheel
	// notches are converted to a few lines' worth.
	ctx.scroll_px = w.pointer.scroll_pixels / s + w.pointer.scroll_lines * 40
	if ctx.scroll_px != 0 do changed = true
	return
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

@(private)
encode_rune :: proc(r: rune) -> ([4]u8, int) {
	buf: [4]u8
	switch {
	case r < 0x80:
		buf[0] = u8(r); return buf, 1
	case r < 0x800:
		buf[0] = 0xC0 | u8(r >> 6); buf[1] = 0x80 | u8(r & 0x3F); return buf, 2
	case r < 0x10000:
		buf[0] = 0xE0 | u8(r >> 12); buf[1] = 0x80 | u8((r >> 6) & 0x3F); buf[2] = 0x80 | u8(r & 0x3F); return buf, 3
	}
	buf[0] = 0xF0 | u8(r >> 18); buf[1] = 0x80 | u8((r >> 12) & 0x3F); buf[2] = 0x80 | u8((r >> 6) & 0x3F); buf[3] = 0x80 | u8(r & 0x3F)
	return buf, 4
}

// True once per press (and per key repeat) of key, whatever the modifiers.
// The event is consumed so later widgets in the frame do not see it.
key_pressed :: proc(key: Key) -> bool {
	for &e in ctx.keys {
		if e.key == key && !e.consumed {
			e.consumed = true
			return true
		}
	}
	return false
}

// True when key is pressed with exactly these modifiers (Shift included).
shortcut :: proc(key: Key, mods: Mods = {PRIMARY}) -> bool {
	for &e in ctx.keys {
		if e.key == key && !e.consumed && e.mods == mods {
			e.consumed = true
			return true
		}
	}
	return false
}

// Text typed this frame, already translated through the keyboard layout.
typed_text :: proc() -> string { return string(ctx.text_input[:]) }

mouse_pos :: proc() -> [2]f32 { return ctx.mouse - ctx.mouse_bias }

// ---------------------------------------------------------------------------
// Frame

@(private)
begin_frame :: proc() {
	ctx.frame += 1
	w := ctx.window
	dark := ctx.theme_mode == .Dark || (ctx.theme_mode == .System && w.theme == .Dark)
	ctx.theme = DARK if dark else LIGHT
	if ctx.accent.a > 0 do ctx.theme.accent = ctx.accent
	ctx.cursor = .Arrow
	ctx.opacity = 1
	ctx.mouse_bias = 0

	renderer_begin(w.size)
	clear(&ctx.clips)

	// Hover comes from last frame's final rects: the topmost one under the
	// mouse. A widget being dragged keeps the mouse to itself.
	ctx.hot = 0
	ctx.hot_layer = .Base
	for h in ctx.hits_prev {
		if contains(h.rect, ctx.mouse) && h.layer >= ctx.hot_layer {
			ctx.hot, ctx.hot_layer = h.id, h.layer
		}
	}
	if ctx.active != 0 && ctx.hot != ctx.active do ctx.hot = 0
	if ctx.hot != ctx.hover_id {
		ctx.hover_id = ctx.hot
		ctx.hover_since = ctx.time
	}

	ctx.scroll_target = 0
	if ctx.scroll_px != 0 {
		best := Layer.Base
		for h in ctx.scrolls_prev {
			if contains(h.rect, ctx.mouse) && h.layer >= best {
				ctx.scroll_target, best = h.id, h.layer
			}
		}
		if best < ctx.hot_layer do ctx.scroll_target = 0
	}

	clear(&ctx.hits)
	clear(&ctx.scrolls)
	clear(&ctx.focus_order)
	clear(&ctx.id_used)
	clear(&ctx.id_stack)
	append(&ctx.id_stack, ID(0x9E3779B97F4A7C15))
	ctx.active_seen = false
	ctx.press_claimed = false
	ctx.focus_seen = false
	ctx.tooltip_text = ""
	ctx.last_id = 0

	if ctx.focus_next != 0 {
		ctx.focus = ctx.focus_next
		ctx.focus_next = 0
	}

	clear(&ctx.layouts)
	root := Layout{dir = .Column, rect = {0, 0, ctx.size.x, ctx.size.y}, first = true}
	root.outer = root.rect
	root.cursor = {0, 0}
	append(&ctx.layouts, root)
	script_before_frame()
}

@(private)
end_frame :: proc() {
	// Close whatever the user left open.
	for len(ctx.layouts) > 1 do end_layout()

	draw_toasts()
	draw_tooltip()
	if ctx.show_stats do draw_stats()

	if ctx.active != 0 && !ctx.active_seen do ctx.active = 0
	if ctx.focus != 0 && !ctx.focus_seen do ctx.focus = 0

	// A press nobody claimed takes focus away.
	if ctx.mouse_pressed[0] && !ctx.press_claimed do ctx.focus = 0
	ctx.drag_rects, ctx.drag_prev = ctx.drag_prev, ctx.drag_rects
	clear(&ctx.drag_rects)

	// Tab / Shift+Tab move keyboard focus between focusable widgets.
	for &e in ctx.keys {
		if e.key != .Tab || e.consumed || len(ctx.focus_order) == 0 do continue
		e.consumed = true
		i := -1
		for id, k in ctx.focus_order do if id == ctx.focus do i = k
		n := len(ctx.focus_order)
		i = (i - 1 + n) % n if .Shift in e.mods else (i + 1) % n
		ctx.focus = ctx.focus_order[i]
		ctx.focus_visible = true
		ctx.redraw = true
	}
	if ctx.mouse_pressed[0] do ctx.focus_visible = false

	if ctx.popup != 0 && ctx.popup_frame + 1 < ctx.frame {
		ctx.popup = 0 // nobody drew it, so it is gone
	}

	for &e in ctx.keys {
		if e.consumed do continue
		if e.key == .Q && e.mods == {PRIMARY} do os.exit(0)
		if e.key == .Escape && ctx.focus != 0 { ctx.focus = 0; e.consumed = true }
		if e.key == .F12 || (e.key == .I && e.mods == {PRIMARY, .Alt}) { ctx.show_stats = !ctx.show_stats; ctx.redraw = true }
	}

	// The hit list we just built is what next frame hovers against. If the
	// mouse is over something different than it was at the start of this
	// frame, the frame we drew is already stale: draw another.
	ctx.hits, ctx.hits_prev = ctx.hits_prev, ctx.hits
	ctx.scrolls, ctx.scrolls_prev = ctx.scrolls_prev, ctx.scrolls
	new_hot := ID(0)
	layer := Layer.Base
	for h in ctx.hits_prev {
		if contains(h.rect, ctx.mouse) && h.layer >= layer do new_hot, layer = h.id, h.layer
	}
	if ctx.active != 0 && new_hot != ctx.active do new_hot = 0
	if new_hot != ctx.hot do ctx.redraw = true

	shapes := [Cursor]glass.Cursor{.Arrow = .Arrow, .Text = .IBeam, .Hand = .Pointing_Hand, .Resize_H = .Resize_Horizontal, .Resize_V = .Resize_Vertical}
	ctx.window.cursor = shapes[ctx.cursor]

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
// without any manual IDs. push_id gives items in a reorderable list a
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

id_from_string :: proc(s: string) -> ID {
	return ID(hash.fnv64a(transmute([]u8)s, u64(ctx.id_stack[len(ctx.id_stack)-1])) | 1)
}

push_id :: proc{push_id_int, push_id_string, push_id_raw}
push_id_int    :: proc(v: int)    { push_id_raw(ID((u64(ctx.id_stack[len(ctx.id_stack)-1]) ~ u64(v)) * 0x9E3779B97F4A7C15 | 1)) }
push_id_string :: proc(s: string) { push_id_raw(id_from_string(s)) }
push_id_raw    :: proc(id: ID)    { append(&ctx.id_stack, id) }
pop_id         :: proc()          { pop(&ctx.id_stack) }

// Scoped: `ui.scope(item.key)` at the top of a loop body.
@(deferred_none=pop_id)
scope :: proc(key: union{int, string}) {
	switch v in key {
	case int:    push_id_int(v)
	case string: push_id_string(v)
	}
}

// Persistent state for id. fresh is true the first frame it exists.
state :: proc(id: ID) -> (st: ^State, fresh: bool) {
	p, ok := ctx.states[id]
	if !ok {
		p = new(State)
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
	st, fresh := state(id)
	v := &st.anim[slot]
	if fresh || speed <= 0 {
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

Interact_Flag  :: enum u8 { Focusable, Press_On_Down, No_Hit }
Interact_Flags :: bit_set[Interact_Flag; u8]

// The one place widgets turn a rect into hover/press/click state.
interact :: proc(id: ID, r: Rect, flags: Interact_Flags = {}) -> (res: Interaction) {
	c := clip_rect()
	vis := intersect(r, c)
	if vis.w > 0 && vis.h > 0 && .No_Hit not_in flags {
		append(&ctx.hits, Hit{id, vis, R.layer})
	}
	if .Focusable in flags do append(&ctx.focus_order, id)

	res.hovered = ctx.hot == id
	if res.hovered && ctx.mouse_pressed[0] && ctx.active == 0 {
		ctx.active = id
		ctx.press_claimed = true
		res.pressed = true
		res.double = ctx.click_count == 2
		if .Focusable in flags do ctx.focus = id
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
	if res.hovered && ctx.mouse_pressed[1] do res.right = true
	if ctx.focus == id {
		ctx.focus_seen = true
		res.focused = true
	}
	ctx.last_id = id
	ctx.last_rect = r
	ctx.last_hovered = res.hovered
	return
}

focus :: proc(id: ID) { ctx.focus_next = id; ctx.redraw = true }

set_cursor :: proc(c: Cursor) { ctx.cursor = c }

// Clicks on empty space in the current layout (or in r) drag the window,
// and double clicks zoom it: for apps that draw their own title bar.
window_drag_region :: proc(r: Maybe(Rect) = nil) {
	area := intersect(r.? or_else cur().outer, clip_rect())
	if area.w > 0 && area.h > 0 do append(&ctx.drag_rects, area)
}

// ---------------------------------------------------------------------------
// Clipping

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

@(private)
set_layer :: proc(l: Layer) -> (prev: Layer, prev_clip: [4]f32) {
	prev, prev_clip = R.layer, R.clip
	R.layer = l
	if l != .Base do R.clip = {0, 0, ctx.window.size.x, ctx.window.size.y}
	return
}

@(private)
restore_layer :: proc(l: Layer, clip: [4]f32) {
	R.layer = l
	R.clip = clip
}

// ---------------------------------------------------------------------------
// Translating already emitted output

@(private)
mark :: proc() -> Mark {
	m := Mark{hits = len(ctx.hits), scrolls = len(ctx.scrolls), clip = R.clip}
	for l in Layer do m.prims[l] = len(R.layers[l].prims)
	return m
}

@(private)
translate_since :: proc(m: Mark, d: [2]f32) {
	if d == 0 do return
	s := ctx.scale
	dx, dy := d.x * s, d.y * s
	screen := [4]f32{0, 0, ctx.window.size.x, ctx.window.size.y}
	for l in Layer {
		prims := R.layers[l].prims[:]
		for i in m.prims[l]..<len(prims) {
			p := &prims[i]
			p.a += {dx, dy, dx, dy}
			if p.kind == .Triangle do p.b.xy += {dx, dy}
			if p.clip != m.clip && p.clip != screen do p.clip += {dx, dy, dx, dy}
		}
		for &cmd in R.layers[l].cmds {
			if cmd.start >= m.prims[l] && cmd.callback != nil do cmd.rect = offset_rect(cmd.rect, d)
		}
	}
	for i in m.hits..<len(ctx.hits) do ctx.hits[i].rect = offset_rect(ctx.hits[i].rect, d)
	for i in m.scrolls..<len(ctx.scrolls) do ctx.scrolls[i].rect = offset_rect(ctx.scrolls[i].rect, d)
}

// ---------------------------------------------------------------------------
// Layout

@(private)
cur :: #force_inline proc() -> ^Layout { return &ctx.layouts[len(ctx.layouts)-1] }

// Spacer shifts and fill widths, kept apart from the container's own state.
@(private)
layout_state :: proc(l: ^Layout) -> ^State {
	st, _ := state(l.id ~ 0x1A70_0000_0000)
	return st
}

// Where the next item goes. w/h: > 0 exact, AUTO natural (or fill if
// `fill`), FILL all remaining space. The item is not committed until
// child_done, so containers can grow.
@(private)
layout_place :: proc(l: ^Layout, nat: [2]f32, w, h: f32, fill: bool) -> Rect {
	if l.pending_end > 0 && l.dir == .Column {
		l.cursor.y = max(l.cursor.y, l.pending_end)
		l.pending_end = 0
		l.gap = l.saved_gap
	}
	switch l.dir {
	case .Column:
		y := l.cursor.y if l.first else l.cursor.y + l.gap
		avail := l.rect.w
		ww := w if w > 0 else (avail if w == FILL || (w == AUTO && fill) else min(nat.x, avail))
		hh := h if h > 0 else (max(l.rect.y + l.rect.h - y, nat.y) if h == FILL else nat.y)
		x := l.rect.x
		switch l.align {
		case .Start:
		case .Center: x += math.round((avail - ww) / 2)
		case .End:    x += avail - ww
		}
		return {x, y, ww, hh}
	case .Row:
		x := l.cursor.x if l.first else l.cursor.x + l.gap
		avail := l.rect.x + l.rect.w - x
		ww: f32
		if w > 0 {
			ww = w
		} else if w == FILL || (w == AUTO && fill) {
			st := layout_state(l)
			ww = max(avail - st.f[5], 20)
			l.has_fill = true
		} else {
			ww = nat.x
		}
		row_h := l.rect.h
		hh := h if h > 0 else (row_h if h == FILL || l.auto_h == false && nat.y == 0 else nat.y)
		y := l.rect.y
		if !l.auto_h do y += math.round((row_h - hh) / 2)
		return {x, y, ww, hh}
	case .Grid:
		cw := (l.rect.w - l.gap * f32(l.cols - 1)) / f32(l.cols)
		x := l.rect.x + f32(l.col) * (cw + l.gap)
		hh := h if h > 0 else nat.y
		return {math.round(x), l.row_y, math.round(cw), hh}
	}
	return {}
}

@(private)
child_done :: proc(l: ^Layout, r: Rect, patch: Maybe(Patch) = nil) {
	switch l.dir {
	case .Column:
		l.cursor.y = r.y + r.h
	case .Row:
		l.cursor.x = r.x + r.w
		if l.has_fill && l.fill_x == 0 do l.fill_x = l.cursor.x
	case .Grid:
		l.row_bottom = max(l.row_bottom, r.y + r.h)
		if p, ok := patch.?; ok && l.col < len(l.cells) do l.cells[l.col] = p
		l.col += 1
		if l.col == l.cols do grid_next_row(l)
	}
	l.first = false
	l.extent = {max(l.extent.x, r.x + r.w), max(l.extent.y, r.y + r.h)}
}

@(private)
grid_next_row :: proc(l: ^Layout) {
	// Equal height cards in a row: stretch every background to the tallest.
	for i in 0..<min(l.col, len(l.cells)) {
		p := l.cells[i]
		if p.bg < 0 do continue
		prims := R.layers[p.layer].prims[:]
		bottom := math.round(l.row_bottom * ctx.scale)
		if p.bg < len(prims) do prims[p.bg].a[3] = bottom
		if p.shadow >= 0 && p.shadow < len(prims) do prims[p.shadow].a[3] = bottom + p.shadow_off[3] * ctx.scale
		l.cells[i] = {bg = -1, shadow = -1}
	}
	if l.col > 0 {
		l.row_y = l.row_bottom + l.gap
		l.cursor.y = l.row_bottom
	}
	l.col = 0
}

// Reserves a rect for a widget in the current layout. Most widgets call
// this; it is public so custom widgets can too.
place :: proc(nat: [2]f32, w: f32 = AUTO, h: f32 = AUTO, fill := false) -> Rect {
	l := cur()
	r := layout_place(l, nat, w, h, fill)
	child_done(l, r)
	return r
}

@(private)
push_layout :: proc(kind: Layout_Kind, dir: Dir, outer: Rect, pad: f32, gap: f32, auto_h: bool, id: ID) -> ^Layout {
	l := Layout{kind = kind, dir = dir, id = id, outer = outer, pad = pad, gap = gap, auto_h = auto_h, first = true}
	l.rect = inset(outer, pad)
	l.cursor = {l.rect.x, l.rect.y}
	l.extent = l.cursor
	l.row_y = l.rect.y
	l.row_bottom = l.rect.y
	l.bias_base = ctx.mouse_bias
	l.bg = {bg = -1, shadow = -1}
	for &c in l.cells do c = {bg = -1, shadow = -1}
	l.start = mark()
	append(&ctx.layouts, l)
	push_id_raw(id)
	return &ctx.layouts[len(ctx.layouts)-1]
}

// Pops the current layout, resolves spacers, patches backgrounds, and
// commits its final rect to the parent. Returns the final rect.
@(private)
end_layout :: proc() -> Rect {
	l := pop(&ctx.layouts)
	pop_id()
	if l.dir == .Grid && l.col > 0 do grid_next_row(&l)
	if l.pending_end > 0 do l.extent.y = max(l.extent.y, l.pending_end)

	st, _ := state(l.id)
	lst := layout_state(&l)

	// What follows a FILL item in a row, so next frame it can leave room.
	if l.dir == .Row && l.has_fill {
		trailing := l.cursor.x - l.fill_x if l.fill_x > 0 else 0
		if abs(lst.f[5] - trailing) > 0.5 {
			lst.f[5] = trailing
			ctx.redraw = true
		}
	}

	// Spacers: share what is left of the main axis between them, and
	// remember the shifts so next frame's mouse mapping matches.
	if l.nmarks > 0 {
		end := l.cursor.x if l.dir == .Row else l.cursor.y
		limit := l.rect.x + l.rect.w if l.dir == .Row else l.rect.y + l.rect.h
		free := max(limit - end, 0)
		share := free / f32(l.nmarks)
		for i in 0..<l.nmarks {
			d := [2]f32{share, 0} if l.dir == .Row else [2]f32{0, share}
			translate_since(l.marks[i], d)
		}
		for i in 0..<l.nmarks {
			shift := share * f32(i + 1)
			if i < 4 && abs(lst.f[i] - shift) > 0.01 {
				lst.f[i] = shift
				ctx.redraw = true
			}
		}
		if l.dir == .Row do l.cursor.x = limit
		else do l.cursor.y = limit
	}
	final := l.outer
	if l.auto_w do final.w = (l.extent.x - l.outer.x + l.pad) if !l.first else 2 * l.pad
	if l.auto_h {
		bottom := l.extent.y if l.dir != .Column else max(l.cursor.y, l.extent.y)
		final.h = bottom - l.outer.y + l.pad
		if l.first do final.h = 2 * l.pad
	}

	switch l.kind {
	case .Plain:
	case .Panel:
		if l.auto_h {
			content := max(l.cursor.y, l.extent.y) - l.outer.y + l.pad
			if abs(st.f[1] - content) > 0.5 {
				st.f[1] = content
				ctx.redraw = true
			}
		}
	case .Card, .Popup, .Modal:
		if l.bg.bg >= 0 do patch_rect(l.bg, final)
	case .Box:
		patch_rect(l.bg, final)
		if abs(st.f[0] - final.h) > 0.5 {
			st.f[0] = final.h
			ctx.redraw = true
		}
	case .Float:
	case .Scroll:
		final = scroll_end(&l, st)
	case .Center:
		content := [2]f32{l.extent.x - l.rect.x, l.extent.y - l.rect.y}
		d := [2]f32{math.round((l.rect.w - content.x) / 2), math.round((l.rect.h - content.y) / 2)}
		d = {max(d.x, 0), max(d.y, 0)}
		translate_since(l.start, d)
		if st.f[0] != d.x || st.f[1] != d.y {
			st.f[0], st.f[1] = d.x, d.y
			ctx.redraw = true
		}
	}
	if l.clip do pop_clip()
	ctx.mouse_bias = l.bias_base

	if len(ctx.layouts) > 0 {
		parent := cur()
		switch l.kind {
		case .Panel, .Popup, .Modal, .Float:
			// already cut out of the parent / floating
		case .Plain, .Scroll, .Card, .Center, .Box:
			child_done(parent, final, l.bg if l.has_bg else nil)
		}
	}
	return final
}

@(private)
patch_rect :: proc(p: Patch, r: Rect) {
	s := ctx.scale
	prims := R.layers[p.layer].prims[:]
	px := [4]f32{math.round(r.x*s), math.round(r.y*s), math.round((r.x+r.w)*s), math.round((r.y+r.h)*s)}
	if p.bg >= 0 && p.bg < len(prims) do prims[p.bg].a = px
	if p.shadow >= 0 && p.shadow < len(prims) do prims[p.shadow].a = px + p.shadow_off * s
}

// The rest of the current layout's main axis is split evenly between its
// spacers. In a row, items after a spacer are pushed right.
spacer :: proc(size: f32 = 0) {
	l := cur()
	if size > 0 {
		r := layout_place(l, {size, size}, size if l.dir == .Row else AUTO, size if l.dir == .Column else AUTO, false)
		r.w = 0 if l.dir == .Column else size
		child_done(l, r)
		return
	}
	if l.nmarks >= MAX_MARKS do return
	m := mark()
	l.marks[l.nmarks] = m
	st := layout_state(l)
	shift := st.f[l.nmarks] if l.nmarks < 4 else 0
	ctx.mouse_bias = l.bias_base + ([2]f32{shift, 0} if l.dir == .Row else [2]f32{0, shift})
	l.nmarks += 1
}

// Vertical space in a column, horizontal in a row.
space :: proc(size: f32) { spacer(size) }

@(private)
container_rect :: proc(w, h: f32, fill_w: bool) -> Rect {
	l := cur()
	return layout_place(l, {w if w > 0 else 0, 0}, w, h, fill_w)
}

// A vertical stack. By default it is as wide as its content (but lays its
// content out in all the width that is available); FILL stretches it.
@(deferred_out=_end_bool)
column :: proc(w: f32 = AUTO, h: f32 = AUTO, pad: f32 = 0, gap: f32 = -1, align := Align.Start, loc := #caller_location) -> bool {
	id := make_id(loc)
	r := container_rect(w, h, true)
	l := push_layout(.Plain, .Column, r, pad, ctx.theme.gap if gap < 0 else gap, h == AUTO, id)
	l.align = align
	l.auto_w = w == AUTO && cur_parent_dir() == .Row
	return true
}

@(private)
cur_parent_dir :: proc() -> Dir { return ctx.layouts[len(ctx.layouts)-2].dir if len(ctx.layouts) > 1 else .Column }

// A horizontal run of items, vertically centered in a row of height h.
// h = AUTO makes the row as tall as its tallest item (top aligned).
@(deferred_out=_end_bool)
row :: proc(h: f32 = -2, gap: f32 = -1, pad: f32 = 0, w: f32 = FILL, loc := #caller_location) -> bool {
	id := make_id(loc)
	hh := ctx.theme.control_h + 2 * pad if h == -2 else h
	parent := cur()
	r: Rect
	if parent.dir == .Row {
		r = layout_place(parent, {0, hh}, w, FILL if hh == AUTO else hh, true)
	} else {
		r = layout_place(parent, {0, hh}, w, hh, true)
	}
	push_layout(.Plain, .Row, r, pad, ctx.theme.gap if gap < 0 else gap, hh == AUTO, id)
	return true
}

// Lays out the following containers/widgets in `cols` equal columns,
// wrapping into as many rows as needed. Cards in a row get equal heights.
@(deferred_out=_end_bool)
grid :: proc(cols: int, gap: f32 = -1, loc := #caller_location) -> bool {
	id := make_id(loc)
	r := container_rect(FILL, AUTO, true)
	l := push_layout(.Plain, .Grid, r, 0, ctx.theme.gap * 1.5 if gap < 0 else gap, true, id)
	l.cols = max(cols, 1)
	return true
}

// Centers its content in the available space (both axes).
@(deferred_out=_end_bool)
center :: proc(w: f32 = FILL, h: f32 = FILL, loc := #caller_location) -> bool {
	id := make_id(loc)
	r := container_rect(w, h, true)
	l := push_layout(.Center, .Column, r, 0, ctx.theme.gap, false, id)
	l.align = .Center
	st, _ := state(id)
	ctx.mouse_bias += {st.f[0], st.f[1]}
	return true
}

@(private)
_end_bool :: proc(ok: bool) { if ok do end_layout() }

// A docked region cut from the side of the current layout: sidebars,
// toolbars, status bars. Resizable panels get a drag handle on their
// inner edge and remember their size.
@(deferred_out=_end_bool)
panel :: proc(side: Side, size: f32 = 0, pad: f32 = -1, gap: f32 = -1, bg: Color = {}, border := true, resizable := false, min_size: f32 = 140, max_size: f32 = 640, loc := #caller_location) -> bool {
	id := make_id(loc)
	p := cur()
	st, fresh := state(id)
	if fresh do st.f[0] = size if size > 0 else 0
	sz := st.f[0]
	if sz == 0 {
		// auto: last frame's content size, or a control row's worth
		sz = st.f[1] if st.f[1] > 0 else ctx.theme.control_h + 2 * ctx.theme.pad
	}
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
		hid := id + 1
		res := interact(hid, hr)
		if res.hovered || res.down do set_cursor(.Resize_H)
		if res.down {
			mx := mouse_pos().x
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
	l := push_layout(.Panel, .Column, r, pd, t.gap if gap < 0 else gap, false, id)
	l.side = side
	l.clip = true
	if size == 0 && (side == .Top || side == .Bottom) do l.auto_h = true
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

cut_left   :: proc(r: ^Rect, w: f32) -> Rect { o := Rect{r.x, r.y, w, r.h}; r.x += w; r.w -= w; return o }
cut_right  :: proc(r: ^Rect, w: f32) -> Rect { r.w -= w; return {r.x + r.w, r.y, w, r.h} }
cut_top    :: proc(r: ^Rect, h: f32) -> Rect { o := Rect{r.x, r.y, r.w, h}; r.y += h; r.h -= h; return o }
cut_bottom :: proc(r: ^Rect, h: f32) -> Rect { r.h -= h; return {r.x, r.y + r.h, r.w, h} }

// The space left in the current layout.
remaining :: proc() -> Rect {
	l := cur()
	if l.dir == .Row do return {l.cursor.x, l.rect.y, l.rect.x + l.rect.w - l.cursor.x, l.rect.h}
	return {l.rect.x, l.cursor.y, l.rect.w, l.rect.y + l.rect.h - l.cursor.y}
}

// ---------------------------------------------------------------------------
// Scripted input and screenshots, for tests and docs:
//   FROST_SCRIPT="wait 3; move 100 200; click; type hello; key enter; shot out.png; quit"

@(private) Script :: struct {
	active: bool,
	steps:  []string,
	i:      int,
	wait:   int,
	shot:   string,
	held:   bool,
	moved:  bool,     // the script owns the pointer from its first move on
	mouse:  [2]f32,
}

@(private)
script_init :: proc() {
	s := os.get_env("FROST_SCRIPT", context.allocator)
	if s == "" do return
	ctx.script.active = true
	ctx.script.steps = strings.split(s, ";")
}

@(private)
script_before_frame :: proc() {
	sc := &ctx.script
	if !sc.active do return
	if sc.wait > 0 { sc.wait -= 1; return }
	for sc.i < len(sc.steps) {
		step := strings.trim_space(sc.steps[sc.i])
		sc.i += 1
		parts := strings.fields(step, context.temp_allocator)
		if len(parts) == 0 do continue
		num :: proc(s: string) -> f32 {
			v: f32; neg := false; frac: f32 = 0
			for c in s {
				switch c {
				case '-': neg = true
				case '.': frac = 1
				case '0'..='9':
					if frac > 0 { frac /= 10; v += f32(c - '0') * frac } else { v = v * 10 + f32(c - '0') }
				}
			}
			return -v if neg else v
		}
		switch parts[0] {
		case "wait":
			sc.wait = int(num(parts[1])) if len(parts) > 1 else 1
			return
		case "move":
			p := [2]f32{num(parts[1]), num(parts[2])}
			ctx.window.pointer.pos = p * ctx.scale
			ctx.mouse = p
			ctx.script.moved, ctx.script.mouse = true, p
			// re-resolve hover for the new position
			ctx.hot = 0
			ctx.hot_layer = .Base
			for h in ctx.hits_prev do if contains(h.rect, ctx.mouse) && h.layer >= ctx.hot_layer do ctx.hot, ctx.hot_layer = h.id, h.layer
			sc.wait = 1
			return
		case "down":
			ctx.mouse_pressed[0] = true; ctx.mouse_down[0] = true; ctx.window.pointer.buttons[0] = true
			ctx.prev_buttons[0] = true; ctx.press_pos = ctx.mouse; ctx.click_count = 1
			return
		case "up":
			ctx.mouse_released[0] = true; ctx.mouse_down[0] = false; ctx.window.pointer.buttons[0] = false
			ctx.prev_buttons[0] = false
			return
		case "click", "dclick", "rclick":
			b := 1 if parts[0] == "rclick" else 0
			ctx.mouse_pressed[b] = true; ctx.mouse_released[b] = true
			ctx.click_count = 2 if parts[0] == "dclick" else 1
			ctx.press_pos = ctx.mouse
			sc.wait = 1
			return
		case "scroll":
			ctx.scroll_px.y = num(parts[1])
			best := Layer.Base
			for h in ctx.scrolls_prev do if contains(h.rect, ctx.mouse) && h.layer >= best do ctx.scroll_target, best = h.id, h.layer
			return
		case "type":
			text := strings.trim_prefix(step, "type ")
			append(&ctx.text_input, ..transmute([]u8)text)
			return
		case "key":
			mods: Mods
			name := parts[len(parts)-1]
			for p in parts[1:len(parts)-1] {
				switch p {
				case "cmd": mods += {.Cmd}
				case "ctrl": mods += {.Ctrl}
				case "shift": mods += {.Shift}
				case "alt": mods += {.Alt}
				case "primary": mods += {PRIMARY}
				}
			}
			ctx.mods = mods
			k: Key
			switch name {
			case "enter": k = .Enter
			case "escape": k = .Escape
			case "tab": k = .Tab
			case "backspace": k = .Backspace
			case "left": k = .Left
			case "right": k = .Right
			case "up": k = .Up
			case "down": k = .Down
			case "home": k = .Home
			case "end": k = .End
			case "f12": k = .F12
			case:
				if len(name) == 1 && name[0] >= 'a' && name[0] <= 'z' do k = Key(int(Key.A) + int(name[0] - 'a'))
			}
			append(&ctx.keys, Key_Event{key = k, mods = mods})
			return
		case "theme":
			ctx.theme_mode = .Dark if parts[1] == "dark" else .Light
			w := ctx.window
			dark := ctx.theme_mode == .Dark || (ctx.theme_mode == .System && w.theme == .Dark)
			ctx.theme = DARK if dark else LIGHT
			if ctx.accent.a > 0 do ctx.theme.accent = ctx.accent
		case "size":
			glass.set_size(ctx.window, {num(parts[1]), num(parts[2])} * ctx.scale)
			sc.wait = 3
			return
		case "shot":
			sc.shot = strings.clone(parts[1])
			return
		case "stats":
			ctx.show_stats = true
		case "perf":
			// avg/max frame time over the frames drawn since the last "perf"
			fmt.printf("%s: %d frames, avg %.3f ms, max %.3f ms, %d prims, %d draw calls\n",
				parts[1] if len(parts) > 1 else "perf", ctx.perf_n, ctx.perf_sum / f32(max(ctx.perf_n, 1)), ctx.perf_max, R.prim_count, R.draw_calls)
			ctx.perf_n, ctx.perf_sum, ctx.perf_max = 0, 0, 0
		case "printpos":
			// window position in points, and the OS window number (for tools)
			p := ctx.window.position / ctx.scale
			_ = os.write_entire_file(parts[1], transmute([]u8)strings.concatenate({f32_str(p.x), " ", f32_str(p.y), " ", f32_str(f32(platform_window_number()))}, context.temp_allocator))
		case "winshot":
			// The real window, with the OS title bar and window buttons.
			platform_window_shot(parts[1])
		case "quit":
			os.exit(0)
		}
	}
	sc.active = false
}

@(private)
f32_str :: proc(v: f32) -> string {
	buf := make([]u8, 32, context.temp_allocator)
	n := 0
	iv := int(v)
	if iv < 0 { buf[0] = '-'; n = 1; iv = -iv }
	digits: [20]u8
	k := 0
	for { digits[k] = u8('0' + iv % 10); k += 1; iv /= 10; if iv == 0 do break }
	for k > 0 { k -= 1; buf[n] = digits[k]; n += 1 }
	return string(buf[:n])
}

@(private)
script_after_flush :: proc() {
	sc := &ctx.script
	if sc.shot == "" do return
	w := i32(ctx.window.size.x)
	h := i32(ctx.window.size.y)
	pixels := make([]u8, int(w * h * 4), context.temp_allocator)
	gl.PixelStorei(gl.PACK_ALIGNMENT, 1)
	gl.ReadBuffer(gl.BACK)
	gl.ReadPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, raw_data(pixels))
	flipped := make([]u8, len(pixels), context.temp_allocator)
	for y in 0..<int(h) {
		copy(flipped[y*int(w)*4:][:int(w)*4], pixels[(int(h)-1-y)*int(w)*4:][:int(w)*4])
	}
	path := strings.clone_to_cstring(sc.shot, context.temp_allocator)
	stbi.write_png(path, w, h, 4, raw_data(flipped), w * 4)
	sc.shot = ""
}
