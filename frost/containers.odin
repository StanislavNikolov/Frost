package frost

import "core:fmt"
import "core:math"
import "core:strings"

// ---------------------------------------------------------------------------
// Scrolling

// A vertically scrolling region. Content is clipped to it; the scrollbar
// overlays the content and only shows while scrolling or hovered.
// stick_bottom keeps it pinned to the end as content grows (chat logs).
@(deferred_out=_end_bool)
scroll :: proc(h: f32 = FILL, w: f32 = FILL, pad: f32 = 0, gap: f32 = -1, stick_bottom := false, loc := #caller_location) -> bool {
	return begin_scroll(make_id(loc), h, w, pad, gap, stick_bottom)
}

@(private)
begin_scroll :: proc(id: ID, h: f32, w: f32, pad: f32, gap: f32, stick_bottom: bool) -> bool {
	r := container_rect(w, h)
	// f[0] is the offset, f[1] when it last moved, flag whether it is at the end.
	st, fresh := state(id)
	max_off := max(st.f[3] - r.h, 0)
	if fresh do st.flag = true
	if ctx.scroll_target == id && max_off > 0 {
		st.f[0] -= ctx.scroll_px.y
		st.f[1] = f32(ctx.time)
	} else if stick_bottom && st.flag {
		st.f[0] = max_off // stays at the end as the content grows
	}
	st.f[0] = clamp(st.f[0], 0, max_off)
	st.flag = st.f[0] >= max_off - 1
	off := math.round(st.f[0] * ctx.scale) / ctx.scale

	append(&ctx.scrolls, Hit{id, intersect(r, clip_rect()), R.layer})
	push_clip(r)
	l := push_layout(.Scroll, .Column, {r.x, r.y - off, r.w, r.h}, pad, gap_or(gap), true, id)
	l.clip = true
	l.view = r
	return true
}

// Draws the scrollbar, on top of the content.
@(private)
scroll_end :: proc(l: ^Layout) -> Rect {
	view, st := l.view, l.st
	content := st.f[3]
	max_off := max(content - view.h, 0)
	if max_off < 0.5 do return view
	sid := l.id ~ 0x5C0
	res := interact(sid, {view.x + view.w - 12, view.y, 12, view.h})
	track := view.h - 4
	th := max(view.h * view.h / content, 28)
	ty := view.y + 2 + (st.f[0] / max_off) * (track - th)
	sst := state(sid) // f[0]: where on the thumb it was grabbed
	if res.pressed {
		my := ctx.mouse.y
		sst.f[0] = my - ty if my >= ty && my < ty + th else th / 2
	}
	if res.down {
		st.f[0] = clamp((ctx.mouse.y - sst.f[0] - view.y - 2) / max(track - th, 1), 0, 1) * max_off
		st.f[1] = f32(ctx.time)
		ctx.redraw = true
	}
	recent := ctx.time - f64(st.f[1]) < 0.9
	if recent do wake_after(0.95 - (ctx.time - f64(st.f[1])))
	show: f32 = 1 if recent || res.hovered || res.down else (0.45 if contains(view, ctx.mouse) else 0)
	a := anim(sid, 0, show, 9)
	wide := anim(sid, 1, 1 if res.hovered || res.down else 0, 20)
	bw := 5 + 3 * wide
	draw_box({view.x + view.w - bw - 3, ty, bw, th}, alpha(ctx.theme.scrollbar, a * (0.8 + 0.4 * wide)), bw / 2)
	return view
}

// For long lists of rows of equal height, inside a scroll(): returns the
// range of rows that are actually visible. Only those need declaring;
// the scroll area still knows the full height. Call it last in its scroll.
visible_rows :: proc(count: int, row_h: f32) -> (first, last: int) {
	l := cur()
	c := clip_rect()
	start := l.cursor.y if l.first else l.cursor.y + l.gap
	first = clamp(int(math.floor((c.y - start) / row_h)), 0, count)
	last = clamp(int(math.ceil((c.y + c.h - start) / row_h)), 0, count)
	l.cursor.y = start + f32(first) * row_h
	l.first = true
	l.gap = 0
	l.extent.y = max(l.extent.y, start + f32(count) * row_h)
	return
}

// ---------------------------------------------------------------------------
// Popups

open_popup :: proc(id: ID, anchor: Rect) {
	ctx.popup = id
	ctx.popup_anchor = anchor
	ctx.popup_frame = ctx.frame
	ctx.redraw = true
	state(id ~ 0x909).anim[0] = 0 // fades in
}

close_popup :: proc() {
	ctx.popup = 0
	ctx.redraw = true
}

// Draws the popup for id if it is open. Content goes inside like any column.
@(deferred_out=_end_bool)
popup :: proc(id: ID, w: f32 = 220) -> bool { return begin_popup(id, w) }

@(private)
begin_popup :: proc(id: ID, w: f32) -> bool {
	if ctx.popup != id do return false
	ctx.popup_frame = ctx.frame
	a := ctx.popup_anchor
	h := state(id).f[3]
	y := a.y + a.h + 4
	if y + h > ctx.size.y - 8 && a.y - h - 4 > 8 do y = a.y - h - 4
	// A click or right-click outside, or Escape, closes it (drawn once more this frame)
	if begin_overlay(id, {clamp(a.x, 8, max(ctx.size.x - w - 8, 8)), y, w, h}, 30, 9, 5, 1) do close_popup()
	return true
}

// What popups and dialogs share: their own layer, a catcher behind them
// that closes them, the fade in, and a raised panel as tall as its content.
// Returns true when it should close.
@(private)
begin_overlay :: proc(id: ID, r: Rect, blur, radius, pad, gap: f32, dim := false) -> (close: bool) {
	t := &ctx.theme
	pid := id ~ 0x909
	layer, clip := set_layer(.Overlay)
	opacity := ctx.opacity
	appear := anim(pid, 0, 1, 24)
	if dim do draw_rect({0, 0, ctx.size.x, ctx.size.y}, alpha(t.dim, appear))
	catcher := interact(pid ~ 1, {0, 0, ctx.size.x, ctx.size.y})
	close = catcher.pressed || catcher.right || key_pressed(.escape)

	ctx.opacity *= appear
	r := Rect{math.round(r.x), math.round(r.y - (1 - appear) * 6), r.w, r.h}
	draw_shadow(r, radius, blur, {0, 0, 8, 150 if t.dark else 60}, {0, blur / 3})
	draw_box(r, t.raised, radius, 1, t.border_strong)
	interact(pid ~ 2, r) // the panel itself swallows clicks between items

	l := push_layout(.Popup, .Column, {r.x, r.y, r.w, 0}, pad, gap, true, id)
	l.saved_layer, l.saved_clip, l.saved_opacity = layer, clip, opacity
	return
}

// ---------------------------------------------------------------------------
// Modal dialogs

// A dialog over a dimmed window. Escape or clicking outside sets open^ to
// false. Content goes inside; put the buttons in a row at the end.
@(deferred_out=_end_bool)
modal :: proc(open: ^bool, title: string = "", w: f32 = 440, top: f32 = -1, pad: f32 = 20, loc := #caller_location) -> bool {
	id := make_id(loc)
	if !open^ {
		state(id ~ 0x909).anim[0] = 0 // fades in again next time
		return false
	}
	h := state(id).f[3]
	ww := min(w, ctx.size.x - 32)
	y := max((ctx.size.y - h) / 2 - 24, 16) if top < 0 else top
	if begin_overlay(id, {(ctx.size.x - ww) / 2, y, ww, h}, 70, 12, pad, 12, dim = true) do open^ = false
	if title != "" {
		if row(h = 28, pad = 0) {
			label(title, .Heading)
			spacer()
			if icon_button(.Close, size = 28) do open^ = false
		}
	}
	return true
}

// ---------------------------------------------------------------------------
// Toasts

Toast_Kind :: enum u8 { Info, Success, Warning, Error }

Toast :: struct {
	text: string,
	kind: Toast_Kind,
	born: f64,
	life: f64,
	dead: f64,
}

// A transient notification in the bottom right corner.
push_toast :: proc(text: string, kind := Toast_Kind.Info, seconds: f64 = 3.5) {
	append(&ctx.toasts, Toast{text = strings.clone(text), kind = kind, born = ctx.time, life = seconds})
	ctx.redraw = true
}

@(private)
draw_toasts :: proc() {
	if len(ctx.toasts) == 0 do return
	t := &ctx.theme
	pl, pc := set_layer(.Overlay)
	defer restore_layer(pl, pc)
	saved := ctx.opacity
	defer ctx.opacity = saved
	y := ctx.size.y - 16
	for i := len(ctx.toasts) - 1; i >= 0; i -= 1 {
		ts := &ctx.toasts[i]
		age := ctx.time - ts.born
		if age > ts.life + 0.25 {
			delete(ts.text)
			ordered_remove(&ctx.toasts, i)
			ctx.redraw = true
			continue
		}
		in_t := f32(clamp(age / 0.18, 0, 1))
		out_t := f32(clamp((ts.life + 0.25 - age) / 0.25, 0, 1))
		e := 1 - (1 - in_t) * (1 - in_t) * (1 - in_t)
		ctx.opacity = min(e, out_t)
		if age < 0.18 || age > ts.life do ctx.redraw = true
		else do wake_after(ts.life - age)

		st := text_style(.Body)
		lines := wrap_text(ts.text, st, 300)
		tw: f32
		for ln in lines do tw = max(tw, ln.width)
		lh := line_height(st)
		h := max(f32(len(lines)) * lh + 22, 44)
		w := tw + 16 + 20 + 12 + 30
		r := Rect{math.round(ctx.size.x - 16 - w + (1 - e) * 24), math.round(y - h), w, h}
		id := ID(u64(uintptr(raw_data(ts.text))) | 1)
		res := interact(id, r)
		if res.clicked do ts.life = min(ts.life, age)
		draw_elevation(r, 10, 2)
		draw_box(r, t.raised, 10, 1, t.border_strong)
		ic: Icon
		col: Color
		switch ts.kind {
		case .Info:    ic, col = .Info, t.info
		case .Success: ic, col = .Check, t.success
		case .Warning: ic, col = .Warning, t.warning
		case .Error:   ic, col = .Close, t.danger
		}
		draw_circle({r.x + 26, r.y + h / 2}, 11, alpha(col, 0.18))
		draw_icon(ic, {r.x + 18, r.y + h / 2 - 8, 16, 16}, col, 2.4)
		ty := r.y + (h - f32(len(lines)) * lh) / 2
		for ln, k in lines do draw_text({r.x + 46, ty + f32(k) * lh}, ts.text[ln.start:ln.end], st, t.text)
		if res.hovered do draw_icon(.Close, {r.x + r.w - 24, r.y + 8, 14, 14}, t.text_muted, 2)
		y -= h + 10
	}
}

// ---------------------------------------------------------------------------
// Tables

Table_Column :: struct {
	title: string,
	w:     f32,   // > 0 fixed width, 0 shares the remaining width
	align: Align,
}

@(private) Table :: struct {
	cols:   []Table_Column,
	xs, ws: [16]f32,
	row:    Rect,
	col:    int,
	row_h:  f32,
}
@(private) tbl: Table

// A table with a fixed header and a scrolling body. Declare rows with
// table_row() and their cells with cell(). Clicking a header sorts by it.
@(deferred_out=_end_table)
table :: proc(cols: []Table_Column, sort_col: ^int = nil, sort_desc: ^bool = nil, h: f32 = FILL, row_h: f32 = 36, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	outer := container_rect(FILL, h)
	push_layout(.Plain, .Column, outer, 0, 0, false, id)

	tbl.cols = cols
	tbl.row_h = row_h
	fixed: f32
	flex := 0
	for c in cols {
		if c.w > 0 do fixed += c.w
		else do flex += 1
	}
	share := max(outer.w - fixed - 24, 0) / f32(max(flex, 1))
	x := outer.x + 12
	for c, i in cols {
		if i >= 16 do break
		tbl.xs[i] = x
		tbl.ws[i] = c.w if c.w > 0 else share
		x += tbl.ws[i]
	}

	hr := place({0, 34}, FILL)
	draw_rect({hr.x, hr.y + hr.h - 1, hr.w, 1}, t.border)
	hst := Text_Style{size = 12, weight = .Semibold}
	for c, i in cols {
		if i >= 16 do break
		cr := Rect{tbl.xs[i], hr.y, tbl.ws[i], hr.h}
		cid := make_id(loc, u64(i) + 1)
		res := interact(cid, inset_xy(cr, -6, 0)) if sort_col != nil else Interaction{}
		if res.clicked {
			if sort_col^ == i { if sort_desc != nil do sort_desc^ = !sort_desc^ }
			else { sort_col^ = i; if sort_desc != nil do sort_desc^ = false }
		}
		sorted := sort_col != nil && sort_col^ == i
		fg := t.text if sorted || res.hovered else t.text_muted
		tw := measure_text(c.title, hst)
		tx := cr.x if c.align == .Start else (cr.x + cr.w - tw - 18 if c.align == .End else cr.x + (cr.w - tw) / 2)
		draw_text_in({tx, cr.y, tw + 2, cr.h}, c.title, hst, fg)
		if sorted {
			desc := sort_desc != nil && sort_desc^
			draw_icon(.Arrow_Down if desc else .Arrow_Up, {tx + tw + 4, cr.y + cr.h / 2 - 6, 12, 12}, t.text_muted, 2.2)
		}
	}
	return begin_scroll(make_id(loc, 0x7AB), FILL, FILL, 0, 0, false)
}

@(private)
_end_table :: proc(ok: bool) {
	if !ok do return
	end_layout()
	end_layout()
}

// The visible range of rows for a table with count rows.
table_rows :: proc(count: int) -> (first, last: int) {
	return visible_rows(count, tbl.row_h)
}

// Starts a row. Returns true when it is pressed (for selection).
table_row :: proc(selected := false, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := place({0, tbl.row_h}, FILL)
	res := interact(id, r)
	hv := anim(id, 0, 1 if res.hovered else 0, 30)
	if selected {
		draw_box(r, alpha(t.accent, 0.14 if t.dark else 0.07), 0)
		draw_rect({r.x, r.y, 2, r.h}, t.accent)
	} else if hv > 0 {
		draw_box(r, alpha(t.hover, hv), 0)
	}
	draw_rect({r.x, r.y + r.h - 1, r.w, 1}, t.divider)
	tbl.row = r
	tbl.col = 0
	return res.pressed
}

// The rect of the next cell; for custom cell content.
cell_rect :: proc() -> Rect {
	i := tbl.col
	tbl.col += 1
	if i >= 16 || i >= len(tbl.cols) do return {}
	return {tbl.xs[i], tbl.row.y, tbl.ws[i] - 12, tbl.row.h}
}

cell :: proc(args: ..any, kind := Text_Kind.Body, color: Color = {}) {
	i := tbl.col
	r := cell_rect()
	if r.w <= 0 do return
	s := fmt.tprint(..args) if len(args) != 1 else (args[0].(string) or_else fmt.tprint(..args))
	align := tbl.cols[i].align
	draw_text_clipped(r, s, text_style(kind), color if color.a > 0 else text_color(kind), align)
}

// A pill in a table cell.
cell_badge :: proc(s: string, color: Color) {
	r := cell_rect()
	t := &ctx.theme
	st := Text_Style{size = 11.5, weight = .Medium}
	tw := measure_text(s, st)
	br := Rect{r.x, r.y + (r.h - 22) / 2, tw + 20, 22}
	draw_box(br, alpha(color, 0.15 if t.dark else 0.1), 11)
	draw_circle({br.x + 9, br.y + 11}, 3, color)
	draw_text_in({br.x + 15, br.y, tw + 4, br.h}, s, st, lighten(color, 0.2) if t.dark else darken(color, 0.15))
}

// ---------------------------------------------------------------------------
// Diagnostics (F12)

// The last frame's time and what it allocated, what it drew, and the lag
// spikes of the last SLOW_WINDOW seconds: frames slower than SLOW_MS, and
// refreshes missed while frames were wanted.
@(private)
draw_stats :: proc() {
	pl, pc := set_layer(.Debug)
	defer restore_layer(pl, pc)
	a := ctx.frame_allocs
	slow, missed := 0, 0
	oldest := ctx.time
	worst_ms: f32
	for f in ctx.slow {
		if f.ms == 0 && f.missed == 0 || ctx.time - f.at > SLOW_WINDOW do continue
		if f.ms > 0 do slow += 1
		missed += f.missed
		worst_ms = max(worst_ms, f.ms)
		oldest = min(oldest, f.at)
	}
	if slow + missed > 0 do wake_after(oldest + SLOW_WINDOW - ctx.time + 0.01) // the counts drop as they age
	spikes := "no frames" if slow == 0 else fmt.tprintf("%d frame%s", slow, "" if slow == 1 else "s")
	if slow > 0 && worst_ms > 0 do spikes = fmt.tprintf("%s (the worst %.1f ms)", spikes, worst_ms)
	lines := [3]string{
		fmt.tprintf("frame %.2f ms  ·  %d allocs, %s  ·  %d frees  ·  temp %s", ctx.frame_ms, a.allocs, bytes(a.bytes), a.frees, bytes(ctx.frame_temp)),
		fmt.tprintf("%d prims  ·  %d glyphs  ·  %d widgets", R.count, len(F.glyphs), len(ctx.hits_prev)),
		fmt.tprintf("%s over %d ms, %d refresh%s missed, in the last %d s", spikes, SLOW_MS, missed, "" if missed == 1 else "es", SLOW_WINDOW),
	}
	st := Text_Style{size = 11.5, weight = .Medium, font = .Mono}
	w: f32
	for l in lines do w = max(w, measure_text(l, st))
	LH :: f32(18)
	r := Rect{ctx.size.x - w - 30, 10, w + 20, LH * len(lines) + 10}
	draw_shadow(r, 7, 10, {0, 0, 0, 80})
	draw_box(r, {0x14, 0x15, 0x19, 235}, 7, 1, {255, 255, 255, 25})
	for l, i in lines {
		c := Color{0xB8, 0xF5, 0xC8, 255}
		if i == 2 && slow + missed > 0 do c = {0xFF, 0xC8, 0x6B, 255}
		draw_text_in({r.x + 10, r.y + 5 + LH * f32(i), w, LH}, l, st, c)
	}
}

@(private)
bytes :: proc(n: int) -> string {
	switch {
	case n < 1024:        return fmt.tprintf("%d B", n)
	case n < 1024 * 1024: return fmt.tprintf("%.1f KB", f64(n) / 1024)
	case:                 return fmt.tprintf("%.1f MB", f64(n) / (1024 * 1024))
	}
}
