package frost

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strings"

// ---------------------------------------------------------------------------
// Text

Text_Kind :: enum u8 { Body, Muted, Faint, Small, Small_Muted, Strong, Heading, Title, Display, Mono, Label }

text_style :: proc(kind: Text_Kind) -> Text_Style {
	t := &ctx.theme
	switch kind {
	case .Body, .Muted, .Faint: return {size = t.font_size}
	case .Small, .Small_Muted:  return {size = t.small_size}
	case .Label:                return {size = t.small_size, weight = .Semibold}
	case .Strong:               return {size = t.font_size, weight = .Semibold}
	case .Heading:              return {size = 14, weight = .Semibold}
	case .Title:                return {size = 19, weight = .Semibold}
	case .Display:              return {size = 30, weight = .Bold}
	case .Mono:                 return {size = t.font_size - 0.5, font = .Mono}
	}
	return {size = t.font_size}
}

text_color :: proc(kind: Text_Kind) -> Color {
	t := &ctx.theme
	#partial switch kind {
	case .Muted, .Small_Muted, .Label: return t.text_muted
	case .Faint:                       return t.text_faint
	}
	return t.text
}

// One line of text. Anything printable can be passed: ui.text("Total:", n).
text :: proc(args: ..any, kind := Text_Kind.Body, color: Color = {}, align := Align.Start, w: f32 = AUTO) {
	s := fmt.tprint(..args) if len(args) != 1 else (args[0].(string) or_else fmt.tprint(..args))
	label(s, kind, color, align, w)
}

label :: proc(s: string, kind := Text_Kind.Body, color: Color = {}, align := Align.Start, w: f32 = AUTO) {
	st := text_style(kind)
	tw := measure_text(s, st)
	r := place({tw, line_height(st)}, w, AUTO, align != .Start)
	draw_text_clipped(r, s, st, color if color.a > 0 else text_color(kind), align)
}

heading :: proc(s: string) { label(s, .Heading) }
title   :: proc(s: string) { label(s, .Title) }
muted   :: proc(s: string) { label(s, .Muted) }

// Word-wrapped text that fills the available width.
paragraph :: proc(s: string, kind := Text_Kind.Body, color: Color = {}, w: f32 = FILL) {
	st := text_style(kind)
	l := cur()
	avail := l.rect.w if l.dir != .Row else l.rect.x + l.rect.w - l.cursor.x
	if w > 0 do avail = w
	// Cached by the string's address: text that changes in place (a buffer
	// being edited) should be passed to text_area, not paragraph.
	lines := wrap_text_cached(s, st, avail)
	lh := line_height(st)
	maxw: f32
	for ln in lines do maxw = max(maxw, ln.width)
	r := place({maxw, lh * f32(len(lines))}, w if w > 0 else (FILL if l.dir == .Column else maxw))
	c := color if color.a > 0 else text_color(kind)
	for ln, i in lines {
		y := r.y + f32(i) * lh
		if y > clip_rect().y + clip_rect().h do break
		if y + lh < clip_rect().y do continue
		draw_text({r.x, y}, s[ln.start:ln.end], st, c)
	}
}

// A thin rule across the current layout.
separator :: proc(margin: f32 = 4) {
	l := cur()
	if l.dir == .Row {
		r := place({1 + 2 * margin, l.rect.h})
		draw_rect({r.x + margin, r.y + 4, 1, r.h - 8}, ctx.theme.border)
	} else {
		r := place({0, 1 + 2 * margin}, FILL)
		draw_rect({r.x, r.y + margin, r.w, 1}, ctx.theme.border)
	}
}

// ---------------------------------------------------------------------------
// Buttons

Button_Style :: enum u8 { Default, Primary, Ghost, Danger, Subtle }

@(private)
focus_ring :: proc(r: Rect, radius: f32, focused: bool) {
	if focused && ctx.focus_visible {
		draw_box(inset(r, -2), {}, radius + 2, 2, alpha(ctx.theme.accent, 0.6))
	}
}

// Paints a button-shaped control. h/p are hover/press amounts 0..1.
@(private)
button_visual :: proc(r: Rect, style: Button_Style, h, p: f32, disabled: bool, radius: f32) -> (fg: Color) {
	t := &ctx.theme
	px := 1 / ctx.scale
	switch style {
	case .Default:
		// A raised key: lit from above, a hairline edge, a contact shadow.
		if t.dark {
			a := 16 + 10 * h + 6 * p
			draw_box(r, {255, 255, 255, u8(a + 5)}, radius, 1, {255, 255, 255, 26}, Color{255, 255, 255, u8(a)})
		} else {
			draw_elevation(r, radius, 1)
			fill := mix(mix(Color{255, 255, 255, 255}, Color{0xF5, 0xF5, 0xF7, 255}, h), Color{0xEB, 0xEB, 0xEE, 255}, p)
			draw_box(r, fill, radius, 1, t.border_strong, darken(fill, 0.02))
		}
		fg = t.text
	case .Primary, .Danger:
		base := t.accent if style == .Primary else t.danger
		fill := mix(mix(base, lighten(base, 0.09), h), darken(base, 0.1), p)
		draw_shadow(r, radius, 3, alpha(darken(base, 0.55), 0.3 if !t.dark else 0.5), {0, 1})
		draw_box(r, lighten(fill, 0.1), radius, 1, darken(fill, 0.2 if !t.dark else 0.05), darken(fill, 0.03))
		// The inner rim light that makes a filled button look moulded, not printed.
		draw_box(inset(r, px), {}, radius - px, 1, {255, 255, 255, 34})
		fg = contrast_text(base)
	case .Ghost:
		if h > 0 || p > 0 do draw_box(r, over(alpha(t.hover, h * 1.3), alpha(t.pressed, p)), radius)
		fg = t.text
	case .Subtle:
		draw_box(r, over(over(alpha(t.hover, 1.2), alpha(t.hover, h * 1.3)), alpha(t.pressed, p)), radius)
		fg = t.text
	}
	if disabled do fg = alpha(fg, 0.45)
	return
}

button :: proc(label: string, icon := Icon.None, style := Button_Style.Default, w: f32 = AUTO, h: f32 = AUTO, disabled := false, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	st := Text_Style{size = t.font_size, weight = .Medium}
	tw := measure_text(label, st) if label != "" else 0
	isz: f32 = 15 if icon != .None else 0
	gap: f32 = 6 if icon != .None && label != "" else 0
	padx: f32 = 12 if label != "" else 7
	r := place({tw + isz + gap + 2 * padx, t.control_h}, w, h)
	res := interact(id, r, {.Focusable} if !disabled else {})
	if disabled do res = {}
	if res.hovered && !disabled do set_cursor(.Arrow)
	hv := anim(id, 0, 1 if res.hovered || res.down else 0, 26)
	pr := anim(id, 1, 1 if res.down && res.hovered else 0, 40)
	focus_ring(r, t.radius, res.focused)
	fg := button_visual(r, style, hv, pr, disabled, t.radius)
	cw := tw + isz + gap
	x := math.round(r.x + (r.w - cw) / 2)
	if icon != .None {
		draw_icon(icon, {x, r.y + (r.h - isz) / 2, isz, isz}, fg, 1.75)
		x += isz + gap
	}
	if label != "" do draw_text_in({x, r.y, tw + 2, r.h}, label, st, fg)
	activated := res.clicked
	if res.focused && !disabled && (key_pressed(.Enter) || key_pressed(.Space)) do activated = true
	return activated && !disabled
}

// A square button with just an icon. Shows `tip` as a tooltip.
icon_button :: proc(icon: Icon, tip: string = "", style := Button_Style.Ghost, size: f32 = 0, selected := false, color: Color = {}, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	sz := size if size > 0 else t.control_h
	r := place({sz, sz})
	res := interact(id, r, {.Focusable})
	hv := anim(id, 0, 1 if res.hovered || res.down || selected else 0, 26)
	pr := anim(id, 1, 1 if res.down && res.hovered else 0, 40)
	focus_ring(r, t.radius, res.focused)
	fg := button_visual(r, style, hv, pr, false, t.radius)
	if style == .Ghost do fg = mix(t.text_muted, t.text, hv)
	if color.a > 0 do fg = color
	is := math.round(sz * 0.56)
	draw_icon(icon, {r.x + (r.w - is) / 2, r.y + (r.h - is) / 2, is, is}, fg, 1.75)
	if tip != "" do tooltip(tip)
	return res.clicked || (res.focused && (key_pressed(.Enter) || key_pressed(.Space)))
}

// Underlined clickable text.
link :: proc(label: string, loc := #caller_location) -> bool {
	id := make_id(loc)
	st := text_style(.Body)
	r := place({measure_text(label, st), line_height(st)})
	res := interact(id, r)
	if res.hovered do set_cursor(.Hand)
	c := ctx.theme.accent
	if res.hovered do c = lighten(c, 0.15)
	draw_text_in(r, label, st, c)
	if res.hovered do draw_rect({r.x, r.y + r.h - 2, r.w, 1}, alpha(c, 0.6))
	return res.clicked
}

// ---------------------------------------------------------------------------
// Toggles

// The box of a checkbox or radio: an empty well when off, a small filled
// button when on.
@(private)
check_frame :: proc(b: Rect, radius: f32, on, hv: f32) {
	t := &ctx.theme
	if !t.dark do draw_shadow(b, radius, 1.5, {0, 0, 8, 14}, {0, 1})
	off := Color{255, 255, 255, 14} if t.dark else Color{255, 255, 255, 255}
	edge := mix(mix(t.border_strong, t.text_faint, hv * 0.7), darken(t.accent, 0.18 if !t.dark else 0), on)
	fill := mix(off, t.accent, on)
	draw_box(b, mix(fill, lighten(fill, 0.1), on), radius, 1, edge, fill)
	if on > 0.5 do draw_box(inset(b, 1 / ctx.scale), {}, radius - 1 / ctx.scale, 1, {255, 255, 255, u8(40 * on)})
}

checkbox :: proc(label: string, value: ^bool, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	st := text_style(.Body)
	tw := measure_text(label, st)
	B :: 16
	r := place({B + (8 + tw if label != "" else 0), max(B, line_height(st)) + 4})
	res := interact(id, r, {.Focusable})
	changed := res.clicked || (res.focused && key_pressed(.Space))
	if changed do value^ = !value^
	on := anim(id, 0, 1 if value^ else 0, 30)
	hv := anim(id, 1, 1 if res.hovered else 0, 26)
	b := Rect{r.x, r.y + math.round((r.h - B) / 2), B, B}
	focus_ring(b, 4.5, res.focused)
	check_frame(b, 4.5, on, hv)
	if on > 0.01 {
		k := 0.6 + 0.4 * on
		ir := Rect{b.x + B/2 - B/2 * k, b.y + B/2 - B/2 * k, B * k, B * k}
		draw_icon(.Check, ir, alpha(contrast_text(t.accent), on), 2.6)
	}
	if label != "" do draw_text_in({b.x + B + 8, r.y, tw + 2, r.h}, label, st, t.text)
	return changed
}

radio :: proc(label: string, selected: ^int, value: int, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	st := text_style(.Body)
	tw := measure_text(label, st)
	B :: 16
	r := place({B + (8 + tw if label != "" else 0), max(B, line_height(st)) + 4})
	res := interact(id, r, {.Focusable})
	changed := (res.clicked || (res.focused && key_pressed(.Space))) && selected^ != value
	if changed do selected^ = value
	on := anim(id, 0, 1 if selected^ == value else 0, 30)
	hv := anim(id, 1, 1 if res.hovered else 0, 26)
	c := [2]f32{r.x + B/2, r.y + r.h/2}
	b := Rect{c.x - B/2, c.y - B/2, B, B}
	focus_ring(b, B/2, res.focused)
	check_frame(b, B/2, on, hv)
	if on > 0.01 do draw_circle(c, 3 * on, contrast_text(t.accent))
	if label != "" do draw_text_in({b.x + B + 8, r.y, tw + 2, r.h}, label, st, t.text)
	return changed
}

// An on/off switch.
toggle :: proc(label: string, value: ^bool, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	st := text_style(.Body)
	tw := measure_text(label, st) if label != "" else 0
	TW :: 30
	TH :: 18
	r := place({TW + (10 + tw if label != "" else 0), TH + 6})
	res := interact(id, r, {.Focusable})
	changed := res.clicked || (res.focused && key_pressed(.Space))
	if changed do value^ = !value^
	on := anim(id, 0, 1 if value^ else 0, 20)
	hv := anim(id, 1, 1 if res.hovered else 0, 26)
	pr := anim(id, 2, 1 if res.down else 0, 30)
	tr := Rect{r.x, r.y + math.round((r.h - TH) / 2), TW, TH}
	focus_ring(tr, TH/2, res.focused)
	off := Color{255, 255, 255, 40} if t.dark else Color{0x10, 0x10, 0x18, 44}
	off.a += u8(hv * 14)
	track := mix(off, t.accent, on)
	draw_box(tr, track, TH/2, 1, {0, 0, 0, 16}, mix(track, lighten(track, 0.08), on))
	K: f32 = TH - 4
	kw := K + 3 * pr
	kx := tr.x + 2 + (TW - 4 - kw) * on
	kr := Rect{kx, tr.y + 2, kw, K}
	draw_shadow(kr, K/2, 3, {0, 0, 8, 80}, {0, 1})
	draw_box(kr, {255, 255, 255, 255}, K/2, 0, {}, Color{0xF4, 0xF4, 0xF6, 255})
	if label != "" do draw_text_in({tr.x + TW + 10, r.y, tw + 2, r.h}, label, st, t.text)
	return changed
}

// ---------------------------------------------------------------------------
// Sliders and progress

// Drag to change v in [lo, hi]. With a label, the label and current value
// are shown above the track. step > 0 snaps.
slider :: proc(label: string, v: ^f32, lo: f32 = 0, hi: f32 = 1, step: f32 = 0, format := "%.2f", w: f32 = FILL, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	TRACK_H :: 20
	head: f32 = 20 if label != "" else 0
	r := place({160, head + TRACK_H}, w, AUTO, true)
	if label != "" {
		lr := Rect{r.x, r.y, r.w, 18}
		st := text_style(.Body)
		draw_text_in(lr, label, st, t.text_muted)
		draw_text_in(lr, fmt.tprintf(format, v^), st, t.text, .End)
	}
	tr := Rect{r.x, r.y + head, r.w, TRACK_H}
	res := interact(id, tr, {.Focusable})
	old := v^
	K :: 14
	if res.down {
		mx := mouse_pos().x
		f := clamp((mx - tr.x - K/2) / max(tr.w - K, 1), 0, 1)
		v^ = lo + f * (hi - lo)
		set_cursor(.Arrow)
	}
	if res.focused {
		d := step if step > 0 else (hi - lo) / 100
		if key_pressed(.Left) || key_pressed(.Down) do v^ -= d
		if key_pressed(.Right) || key_pressed(.Up) do v^ += d
	}
	if step > 0 do v^ = lo + math.round((v^ - lo) / step) * step
	v^ = clamp(v^, min(lo, hi), max(lo, hi))
	f := (v^ - lo) / (hi - lo) if hi != lo else 0
	hv := anim(id, 0, 1 if res.hovered || res.down else 0, 24)
	fx := anim(id, 1, f, 40 if !res.down else 0)

	cy := tr.y + TRACK_H / 2
	track := Rect{tr.x, cy - 2, tr.w, 4}
	draw_box(track, t.track, 2)
	kx := tr.x + K/2 + fx * (tr.w - K)
	draw_box({track.x, track.y, kx - track.x, 4}, lighten(t.accent, 0.08), 2, 0, {}, t.accent)
	kc := [2]f32{kx, cy}
	ks := K/2 + hv * 1
	if res.focused && ctx.focus_visible do draw_circle(kc, ks + 4, alpha(t.accent, 0.35))
	draw_shadow({kc.x - ks, kc.y - ks, ks * 2, ks * 2}, ks, 4, {0, 0, 8, 70}, {0, 1.5})
	draw_box({kc.x - ks, kc.y - ks, ks * 2, ks * 2}, {255, 255, 255, 255}, ks, 1, {0, 0, 8, 46}, Color{0xF2, 0xF2, 0xF5, 255})
	if res.down && label == "" {
		tooltip_at(fmt.tprintf(format, v^), {kc.x - 30, tr.y - 30, 60, 0})
	}
	return v^ != old
}

slider_int :: proc(label: string, v: ^int, lo, hi: int, w: f32 = FILL, loc := #caller_location) -> bool {
	f := f32(v^)
	ch := slider(label, &f, f32(lo), f32(hi), 1, "%.0f", w, loc)
	v^ = int(math.round(f))
	return ch
}

// value in [0, 1]; negative shows an indeterminate animation.
progress :: proc(value: f32, w: f32 = FILL, h: f32 = 6, color: Color = {}, loc := #caller_location) {
	t := &ctx.theme
	id := make_id(loc)
	r := place({120, h}, w, AUTO, true)
	c := color if color.a > 0 else t.accent
	draw_box(r, t.track, h / 2)
	if value < 0 {
		ph := f32(math.mod(ctx.time * 0.9, 1.0))
		x0 := r.x + (ph * 1.4 - 0.4) * r.w
		seg := intersect({x0, r.y, r.w * 0.4, h}, r)
		draw_box(seg, c, h / 2)
		ctx.redraw = true
	} else {
		v := anim(id, 0, clamp(value, 0, 1), 12)
		if v > 0 do draw_box({r.x, r.y, max(r.w * v, h), h}, lighten(c, 0.1), h / 2, 0, {}, c)
	}
}

spinner :: proc(size: f32 = 16, color: Color = {}) {
	r := place({size, size})
	c := color if color.a > 0 else ctx.theme.text_muted
	a := f32(math.mod(ctx.time * 5.5, 2 * math.PI))
	cen := [2]f32{r.x + size / 2, r.y + size / 2}
	rad := size / 2 - 1.5
	draw_ring(cen, rad + 0.75, 1.5, alpha(c, 0.2))
	draw_arc(cen, rad, a, a + 1.6, 1.5, c)
	ctx.redraw = true
}

// ---------------------------------------------------------------------------
// Small things

badge :: proc(s: string, color: Color = {}, solid := false) {
	t := &ctx.theme
	st := Text_Style{size = 11, weight = .Medium}
	tw := measure_text(s, st)
	c := color if color.a > 0 else t.accent
	if solid {
		r := place({max(tw + 12, 18), 18})
		draw_box(r, lighten(c, 0.08), 9, 0, {}, c)
		draw_text_in(r, s, st, contrast_text(c), .Center)
	} else {
		// A tinted label: a wash of the color, a hairline of it, and text
		// pulled toward the foreground so it stays readable.
		r := place({tw + 14, 20})
		draw_box(r, alpha(c, 0.15 if t.dark else 0.09), 6, 1, alpha(c, 0.3 if t.dark else 0.24))
		draw_text_in(r, s, st, mix(c, t.text, 0.3) if t.dark else darken(c, 0.22), .Center)
	}
}

// A small dot, e.g. for online status.
status_dot :: proc(color: Color, size: f32 = 8) {
	r := place({size, size})
	draw_circle({r.x + size/2, r.y + size/2}, size/2, color)
}

@(private) IDENTITY_COLORS := [?]Color{
	{0x6E, 0x62, 0xE0, 255}, {0x3B, 0x82, 0xE8, 255}, {0x18, 0xA5, 0xB5, 255}, {0x2F, 0xA8, 0x6E, 255},
	{0xDB, 0x95, 0x1F, 255}, {0xE3, 0x6A, 0x3A, 255}, {0xDB, 0x4F, 0x84, 255}, {0xA4, 0x58, 0xD6, 255},
}

// A stable color for a string (avatars, tags), from a palette that works
// under white text on both themes.
color_for :: proc(s: string) -> Color {
	h: u32 = 2166136261
	for c in transmute([]u8)s do h = (h ~ u32(c)) * 16777619
	h ~= h >> 15; h *= 0x2C1B3C6D; h ~= h >> 12
	return IDENTITY_COLORS[h % len(IDENTITY_COLORS)]
}

avatar :: proc(name: string, size: f32 = 32, color: Color = {}, online := -1) {
	r := place({size, size})
	draw_avatar(r, name, color, online)
}

draw_avatar :: proc(r: Rect, name: string, color: Color = {}, online := -1) {
	c := color if color.a > 0 else color_for(name)
	draw_box(r, lighten(c, 0.14), r.w / 2, 1, {0, 0, 8, 24}, c)
	initials: [2]u8
	n := 0
	prev := u8(' ')
	max_n := 2 if r.w >= 28 else 1
	for ch in transmute([]u8)name {
		if prev == ' ' && ch != ' ' && n < max_n { initials[n] = ch; n += 1 }
		prev = ch
	}
	st := Text_Style{size = math.round(r.w * (0.36 if n > 1 else 0.44)), weight = .Semibold}
	draw_text_in(r, string(initials[:n]), st, {255, 255, 255, 255}, .Center)
	if online >= 0 {
		d := max(r.w * 0.3, 8)
		dc := [2]f32{r.x + r.w - d/2 + 1, r.y + r.h - d/2 + 1}
		draw_circle(dc, d/2 + 1.5, ctx.theme.panel)
		draw_circle(dc, d/2, ctx.theme.success if online > 0 else ctx.theme.text_faint)
	}
}

// Keyboard shortcut hint, like a key cap.
kbd :: proc(s: string) {
	t := &ctx.theme
	st := Text_Style{size = 11, weight = .Medium}
	tw := measure_text(s, st)
	r := place({max(tw + 10, 20), 20})
	if !t.dark do draw_shadow(r, 5, 1, {0, 0, 8, 22}, {0, 1})
	draw_box(r, Color{255, 255, 255, 16} if t.dark else Color{255, 255, 255, 255}, 5, 1, t.border_strong)
	draw_text_in(r, s, st, t.text_muted, .Center)
}

// ---------------------------------------------------------------------------
// Tabs

Tabs_Style :: enum u8 { Underline, Segmented, Pills }

// A row of tabs. Returns true when the selection changed.
tabs :: proc(selected: ^int, labels: []string, style := Tabs_Style.Underline, w: f32 = AUTO, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	push_id_raw(id)
	defer pop_id()
	st := Text_Style{size = t.font_size, weight = .Medium}
	pad: f32 = 12 if style != .Segmented else 14
	widths := make([]f32, len(labels), context.temp_allocator)
	total: f32
	for l, i in labels {
		widths[i] = measure_text(l, st) + 2 * pad
		total += widths[i]
	}
	h: f32 = 36 if style == .Underline else t.control_h
	inner: f32 = 2 if style == .Segmented else 0
	r := place({total + 2 * inner, h}, w, AUTO, style == .Underline)
	if style == .Segmented && r.w > total + 2 * inner {
		extra := (r.w - total - 2 * inner) / f32(len(labels))
		for &wd in widths do wd += extra
	}
	changed := false
	switch style {
	case .Underline: draw_rect({r.x, r.y + r.h - 1, r.w, 1}, t.border)
	case .Segmented: draw_box(r, alpha(t.track, 0.8), t.radius + 1)
	case .Pills:
	}
	x := r.x + inner
	sel_x, sel_w: f32
	for l, i in labels {
		tr := Rect{x, r.y + inner, widths[i], r.h - 2 * inner}
		tid := make_id(loc, u64(i))
		res := interact(tid, tr)
		if res.pressed && selected^ != i {
			selected^ = i
			changed = true
		}
		hv := anim(tid, 0, 1 if res.hovered && selected^ != i else 0, 24)
		if i == selected^ do sel_x, sel_w = tr.x, tr.w
		if style == .Pills && hv > 0 do draw_box(tr, alpha(t.hover, hv * 1.4), t.radius)
		x += widths[i]
	}
	ax := anim(id, 0, sel_x, 28)
	aw := anim(id, 1, sel_w, 28)
	switch style {
	case .Underline:
		draw_box({ax + pad - 4, r.y + r.h - 2, aw - 2 * pad + 8, 2}, t.accent, 1)
	case .Segmented:
		sr := Rect{ax, r.y + inner, aw, r.h - 2 * inner}
		draw_shadow(sr, t.radius - 1, 3, {0, 0, 8, 36 if !t.dark else 90}, {0, 1})
		if t.dark do draw_box(sr, {0x3A, 0x3A, 0x40, 255}, t.radius - 1, 1, {255, 255, 255, 20}, Color{0x34, 0x34, 0x3A, 255})
		else do draw_box(sr, {255, 255, 255, 255}, t.radius - 1, 1, {0, 0, 8, 22})
	case .Pills:
		draw_box({ax, r.y, aw, r.h}, alpha(t.accent, 0.18 if t.dark else 0.11), t.radius)
	}
	x = r.x + inner
	for l, i in labels {
		sel := i == selected^
		c := t.text if sel else t.text_muted
		if style == .Pills && sel do c = mix(t.accent, t.text, 0.35) if t.dark else darken(t.accent, 0.12)
		draw_text_in({x, r.y, widths[i], r.h}, l, st, c, .Center)
		x += widths[i]
	}
	return changed
}

segmented :: proc(selected: ^int, labels: []string, w: f32 = AUTO, loc := #caller_location) -> bool {
	return tabs(selected, labels, .Segmented, w, loc)
}

// ---------------------------------------------------------------------------
// Lists and navigation

// A row in a sidebar or list. Selects on mouse down, like native lists.
nav_item :: proc(label: string, icon := Icon.None, selected := false, count := 0, indent: f32 = 0, color: Color = {}, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := place({0, 28}, FILL)
	res := interact(id, r)
	hv := anim(id, 0, 1 if res.hovered else 0, 26)
	sel := anim(id, 1, 1 if selected else 0, 40)
	// Selection is a neutral wash; the accent shows only in the icon, so a
	// sidebar full of items stays calm.
	if sel > 0.01 do draw_box(r, alpha(t.pressed, sel), t.radius)
	if hv > 0 && !selected do draw_box(r, alpha(t.hover, hv), t.radius)
	x := r.x + 8 + indent
	fg := mix(mix(t.text_muted, t.text, hv * 0.7), t.text, sel)
	if icon != .None {
		ic := color if color.a > 0 else mix(fg, t.accent, sel)
		draw_icon(icon, {x, r.y + 6, 16, 16}, ic, 1.75)
		x += 24
	}
	st := Text_Style{size = t.font_size, weight = .Medium if selected else .Regular}
	right := r.x + r.w - 8
	if count > 0 {
		cs := fmt.tprint(count)
		cst := Text_Style{size = 10.5, weight = .Semibold}
		cw := max(measure_text(cs, cst) + 10, 17)
		cr := Rect{right - cw, r.y + 5.5, cw, 17}
		draw_box(cr, lighten(t.accent, 0.08), 8.5, 0, {}, t.accent)
		draw_text_in(cr, cs, cst, contrast_text(t.accent), .Center)
		right = cr.x - 6
	}
	draw_text_clipped({x, r.y, right - x, r.h}, label, st, fg)
	return res.pressed
}

// A small uppercase-ish caption above a group of nav items.
section :: proc(s: string, loc := #caller_location) {
	t := &ctx.theme
	st := Text_Style{size = 11, weight = .Medium}
	r := place({measure_text(s, st), 26}, FILL)
	draw_text_in({r.x + 8, r.y + 6, r.w - 8, r.h - 6}, s, st, mix(t.text_faint, t.text_muted, 0.35))
}

// A collapsible header. Returns whether its contents should be shown.
collapsing :: proc(label: string, default_open := true, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	st_, fresh := state(id)
	if fresh do st_.flag = default_open
	r := place({0, 28}, FILL)
	res := interact(id, r)
	if res.pressed do st_.flag = !st_.flag
	hv := anim(id, 0, 1 if res.hovered else 0, 26)
	rot := anim(id, 1, 1 if st_.flag else 0, 26)
	if hv > 0 do draw_box(r, alpha(t.hover, hv), t.radius - 1)
	c := [2]f32{r.x + 12, r.y + r.h / 2}
	a := rot * math.PI / 2
	draw_chevron(c, a, 4, 1.6, t.text_muted)
	draw_text_in({r.x + 24, r.y, r.w - 24, r.h}, label, Text_Style{size = t.font_size, weight = .Medium}, t.text)
	return st_.flag
}

// A right-pointing chevron rotated by angle around c.
draw_chevron :: proc(c: [2]f32, angle: f32, size: f32, width: f32, color: Color) {
	ca, sa := math.cos(angle), math.sin(angle)
	rot :: proc(p: [2]f32, ca, sa: f32) -> [2]f32 { return {p.x * ca - p.y * sa, p.x * sa + p.y * ca} }
	p0 := c + rot({-size * 0.5, -size}, ca, sa)
	p1 := c + rot({size * 0.5, 0}, ca, sa)
	p2 := c + rot({-size * 0.5, size}, ca, sa)
	draw_line(p0, p1, width, color)
	draw_line(p1, p2, width, color)
}

// A row in a tree. `open` is nil for leaves. Returns true when clicked.
tree_item :: proc(label: string, icon: Icon, depth: int, open: ^bool = nil, selected := false, color: Color = {}, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := place({0, 26}, FILL)
	res := interact(id, r)
	hv := anim(id, 0, 1 if res.hovered else 0, 26)
	if selected {
		draw_box(r, t.pressed, 5)
	} else if hv > 0 {
		draw_box(r, alpha(t.hover, hv), 5)
	}
	x := r.x + 6 + f32(depth) * 14
	if open != nil {
		rot := anim(id, 1, 1 if open^ else 0, 30)
		draw_chevron({x + 5, r.y + r.h / 2}, rot * math.PI / 2, 3.5, 1.5, t.text_faint)
		if res.pressed do open^ = !open^
	}
	x += 14
	if icon != .None {
		draw_icon(icon, {x, r.y + 5, 16, 16}, color if color.a > 0 else t.text_muted, 1.8)
		x += 22
	}
	draw_text_clipped({x, r.y, r.x + r.w - x - 4, r.h}, label, text_style(.Body), t.text if selected else mix(t.text_muted, t.text, 0.5 + hv * 0.5))
	return res.pressed
}

// ---------------------------------------------------------------------------
// Dropdowns and menus

// A select box. Returns true when the selection changed.
dropdown :: proc(selected: ^int, options: []string, w: f32 = 200, placeholder := "Select…", loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := place({w if w > 0 else 160, t.control_h}, w)
	res := interact(id, r, {.Focusable})
	open := ctx.popup == id
	if res.pressed || (res.focused && !open && (key_pressed(.Enter) || key_pressed(.Space) || key_pressed(.Down))) {
		if open do close_popup()
		else do open_popup(id, r)
		open = ctx.popup == id
	}
	hv := anim(id, 0, 1 if res.hovered || open else 0, 26)
	focus_ring(r, t.radius, res.focused && !open)
	button_visual(r, .Default, hv, 0, false, t.radius)
	if open do draw_box(r, {}, t.radius, 1, t.accent)
	st := text_style(.Body)
	cur_label := options[selected^] if selected^ >= 0 && selected^ < len(options) else placeholder
	draw_text_clipped({r.x + 10, r.y, r.w - 34, r.h}, cur_label, st, t.text if selected^ >= 0 else t.text_faint)
	draw_icon(.Chevron_Down, {r.x + r.w - 23, r.y + (r.h - 14) / 2, 14, 14}, t.text_faint, 2)

	changed := false
	if popup(id, w = max(r.w, 160)) {
		pst, _ := state(id)
		hl := &pst.i[0]
		if key_pressed(.Down) do hl^ = min(hl^ + 1, len(options) - 1)
		if key_pressed(.Up) do hl^ = max(hl^ - 1, 0)
		for o, i in options {
			if menu_item(o, checked = i == selected^, highlighted = i == hl^) {
				selected^ = i
				changed = true
			}
		}
		if key_pressed(.Enter) && hl^ >= 0 && hl^ < len(options) {
			selected^ = hl^
			changed = true
			close_popup()
		}
	} else {
		pst, _ := state(id)
		pst.i[0] = selected^
	}
	return changed
}

// A button that opens a menu. Put menu_item()s inside:
//	if ui.menu("File") { if ui.menu_item("Open", "⌘O") {…} }
@(deferred_out=_end_popup)
menu :: proc(label: string, icon := Icon.None, style := Button_Style.Ghost, w: f32 = 220, loc := #caller_location) -> bool {
	id := make_id(loc)
	r: Rect
	clicked: bool
	{
		push_id_raw(id)
		defer pop_id()
		if label == "" {
			clicked = icon_button(icon, style = style, selected = ctx.popup == id)
		} else {
			clicked = button(label, icon, style)
		}
		r = ctx.last_rect
	}
	if clicked {
		if ctx.popup == id do close_popup()
		else do open_popup(id, r)
	}
	return begin_popup(id, w)
}

// Right-click menu for the widget declared just before it.
@(deferred_out=_end_popup)
context_menu :: proc(w: f32 = 220, loc := #caller_location) -> bool {
	id := make_id(loc)
	if ctx.last_hovered && ctx.mouse_pressed[1] {
		open_popup(id, {ctx.mouse.x, ctx.mouse.y, 0, 0})
	}
	return begin_popup(id, w)
}

menu_item :: proc(label: string, shortcut := "", icon := Icon.None, checked := false, highlighted := false, danger := false, disabled := false, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := place({0, 28}, FILL)
	res := interact(id, r)
	if disabled do res = {}
	hv := anim(id, 0, 1 if res.hovered || highlighted else 0, 50)
	if hv > 0 do draw_box(r, alpha(alpha(t.danger, 0.14) if danger else t.pressed, hv), 5)
	fg := t.text
	if danger do fg = t.danger
	if disabled do fg = t.text_faint
	x := r.x + 8
	if icon != .None {
		draw_icon(icon, {x, r.y + 6, 16, 16}, t.danger if danger else mix(t.text_muted, t.text, hv), 1.75)
		x += 24
	} else if checked {
		draw_icon(.Check, {x, r.y + 7, 14, 14}, t.accent, 2.4)
		x += 22
	} else {
		x += 2
	}
	draw_text_clipped({x, r.y, r.x + r.w - x - 8, r.h}, label, text_style(.Body), fg)
	if shortcut != "" {
		draw_text_in({r.x, r.y, r.w - 8, r.h}, shortcut, text_style(.Small), t.text_faint, .End)
	}
	if res.clicked {
		close_popup()
		return true
	}
	return false
}

menu_separator :: proc() {
	r := place({0, 9}, FILL)
	draw_rect({r.x - 5, r.y + 4, r.w + 10, 1}, ctx.theme.divider)
}

// ---------------------------------------------------------------------------
// Tooltips

// Shows a tooltip for the widget declared just before it, after hovering.
tooltip :: proc(text: string) {
	if !ctx.last_hovered || ctx.active != 0 do return
	if ctx.time - ctx.hover_since < 0.45 {
		wake_after(0.46 - (ctx.time - ctx.hover_since))
		return
	}
	tooltip_at(text, ctx.last_rect)
}

tooltip_at :: proc(text: string, anchor: Rect) {
	ctx.tooltip_text = strings.clone(text, context.temp_allocator)
	ctx.tooltip_rect = offset_rect(anchor, ctx.mouse_bias)
}

@(private)
draw_tooltip :: proc() {
	if ctx.tooltip_text == "" do return
	t := &ctx.theme
	pl, pc := set_layer(.Tooltip)
	defer restore_layer(pl, pc)
	st := Text_Style{size = 12}
	tw := measure_text(ctx.tooltip_text, st)
	w, h := tw + 16, f32(24)
	a := ctx.tooltip_rect
	x := clamp(a.x + a.w / 2 - w / 2, 4, ctx.size.x - w - 4)
	y := a.y + a.h + 6
	if y + h > ctx.size.y - 4 do y = a.y - h - 6
	r := Rect{math.round(x), math.round(y), w, h}
	draw_shadow(r, 6, 12, {0, 0, 8, 50 if !t.dark else 130}, {0, 4})
	draw_box(r, t.tooltip, 6, 1, {255, 255, 255, 24})
	draw_text_in(r, ctx.tooltip_text, st, t.tooltip_text, .Center)
}

// ---------------------------------------------------------------------------
// Cards

// A bordered, rounded container sized to its content. In a grid, cards in
// the same row get the same height.
@(deferred_out=_end_bool)
card :: proc(pad: f32 = 16, w: f32 = FILL, h: f32 = AUTO, gap: f32 = -1, bg: Color = {}, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := container_rect(w, h, true)
	l := push_layout(.Card, .Column, r, pad, t.gap if gap < 0 else gap, h == AUTO, id)
	p := Patch{layer = R.layer, bg = -1, shadow = -1}
	if !t.dark {
		p.shadow = len(R.layers[R.layer].prims)
		p.shadow_off = {0, 1, 0, 1}
		draw_shadow({r.x, r.y + 1, r.w, max(r.h, 1)}, t.radius_lg, 3, {0, 0, 8, 13})
		if len(R.layers[R.layer].prims) == p.shadow do p.shadow = -1
	}
	p.bg = len(R.layers[R.layer].prims)
	draw_box({r.x, r.y, r.w, max(r.h, 1)}, bg if bg.a > 0 else t.surface, t.radius_lg, 1, t.border)
	if len(R.layers[R.layer].prims) == p.bg do p.bg = -1
	l.bg = p
	l.has_bg = true
	return true
}

// ---------------------------------------------------------------------------
// Boxes

// A container sized to its content with an optional background and hover
// highlight: list items with rich content, message rows, tiles. Inside,
// box_hovered() / box_clicked() tell the content about the whole box.
@(deferred_out=_end_bool)
//
// lazy: once the box knows its height, a box that is entirely outside the
// visible area just takes up that space and skips its content (returns
// false). Long chat logs and feeds cost only what is on screen.
box :: proc(dir := Dir.Column, pad: f32 = 8, gap: f32 = -1, w: f32 = FILL, h: f32 = AUTO, bg: Color = {}, hover: Color = {}, border: Color = {}, radius: f32 = -1, selected := false, highlight := true, lazy := false, loc := #caller_location) -> bool {
	t := &ctx.theme
	id := make_id(loc)
	r := container_rect(w, h, true)
	st, fresh := state(id)
	hit := Rect{r.x, r.y, r.w, h if h > 0 else st.f[0]}
	if lazy && !fresh && hit.h > 0 {
		c := clip_rect()
		if hit.y + hit.h < c.y - 200 || hit.y > c.y + c.h + 200 {
			child_done(cur(), hit)
			return false
		}
	}
	res := interact(id, hit)
	inside := contains(intersect(hit, clip_rect()), mouse_pos()) && ctx.hot_layer <= R.layer && (ctx.active == 0 || ctx.active == id)
	res.hovered = inside
	hv := anim(id, 0, 1 if inside else 0, 30)
	rad := t.radius if radius < 0 else radius
	p := Patch{layer = R.layer, bg = -1, shadow = -1}
	fill := bg
	if selected do fill = alpha(t.accent, 0.12) if bg.a == 0 else over(bg, alpha(t.accent, 0.12))
	if fill.a > 0 || border.a > 0 {
		p.bg = len(R.layers[R.layer].prims)
		draw_box({r.x, r.y, r.w, max(hit.h, 1)}, fill, rad, 1 if border.a > 0 else 0, border)
		if len(R.layers[R.layer].prims) == p.bg do p.bg = -1
	}
	hc := hover if hover.a > 0 else t.hover
	if hv > 0.01 && highlight {
		p.shadow = len(R.layers[R.layer].prims)
		draw_box({r.x, r.y, r.w, max(hit.h, 1)}, alpha(hc, hv), rad)
		if len(R.layers[R.layer].prims) == p.shadow do p.shadow = -1
	}
	l := push_layout(.Box, dir, r, pad, t.gap if gap < 0 else gap, h == AUTO, id)
	l.hovered = inside
	l.box_res = res
	l.bg = p
	return true
}

@(private)
inner_box :: proc() -> ^Layout {
	for i := len(ctx.layouts) - 1; i >= 0; i -= 1 do if ctx.layouts[i].kind == .Box do return &ctx.layouts[i]
	return nil
}

box_hovered :: proc() -> bool { b := inner_box(); return b != nil && b.hovered }
box_clicked :: proc() -> bool { b := inner_box(); return b != nil && b.box_res.clicked }
box_pressed :: proc() -> bool { b := inner_box(); return b != nil && b.box_res.pressed }

// The rect of the innermost box as it was last frame (for overlays on it).
box_rect :: proc() -> Rect {
	b := inner_box()
	if b == nil do return {}
	st, _ := state(b.id)
	return {b.outer.x, b.outer.y, b.outer.w, st.f[0]}
}

// A floating container at an absolute rect; it takes no space in the
// layout around it. For hover toolbars, badges on top of things, etc.
@(deferred_out=_end_bool)
at :: proc(r: Rect, dir := Dir.Row, gap: f32 = -1, pad: f32 = 0, loc := #caller_location) -> bool {
	id := make_id(loc)
	push_layout(.Float, dir, r, pad, ctx.theme.gap if gap < 0 else gap, false, id)
	return true
}

// A horizontal rule with a label in the middle ("Today").
divider_label :: proc(s: string) {
	t := &ctx.theme
	st := Text_Style{size = 11.5, weight = .Semibold}
	r := place({0, 32}, FILL)
	tw := measure_text(s, st) + 22
	cy := math.round(r.y + r.h / 2)
	pill := Rect{math.round(r.x + (r.w - tw) / 2), cy - 11, tw, 22}
	draw_rect({r.x, cy, pill.x - r.x - 8, 1}, t.border)
	draw_rect({pill.x + pill.w + 8, cy, r.x + r.w - pill.x - pill.w - 8, 1}, t.border)
	draw_box(pill, t.bg, 11, 1, t.border)
	draw_text_in(pill, s, st, t.text_muted, .Center)
}
