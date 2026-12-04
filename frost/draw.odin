package frost

// Drawing in logical pixels. Everything here emits primitives into the
// current layer, clipped to the current clip rect. Rect edges snap to
// physical pixels so 1px borders stay crisp at any scale.

import "core:math"

@(private)
opacity_mul :: #force_inline proc(c: Color) -> Color {
	if ctx.opacity >= 1 do return c
	return {c.r, c.g, c.b, u8(f32(c.a) * ctx.opacity)}
}

// A rectangle with optional rounded corners (tl, tr, br, bl), an inside
// border, and a vertical gradient from fill to fill2.
draw_box :: proc(r: Rect, fill: Color, radius: [4]f32 = 0, border: f32 = 0, border_color: Color = {}, fill2: Maybe(Color) = nil) {
	if r.w <= 0 || r.h <= 0 do return
	f2 := fill2.? or_else fill
	if fill.a == 0 && f2.a == 0 && (border <= 0 || border_color.a == 0) do return
	s := ctx.scale
	x0, y0 := math.round(r.x * s), math.round(r.y * s)
	x1, y1 := math.round((r.x + r.w) * s), math.round((r.y + r.h) * s)
	// Hairlines: a 1 unit border or a rect 1 unit thick is one physical
	// pixel, whatever the display scale.
	if r.w == 1 do x1 = x0 + 1
	if r.h == 1 do y1 = y0 + 1
	bw: f32
	if border > 0 do bw = 1 if border <= 1 else math.round(border * s)
	p := Prim{
		kind = .Rect,
		a = {x0, y0, x1, y1},
		b = radius * s,
		color = opacity_mul(fill),
		color2 = opacity_mul(f2),
		bcolor = opacity_mul(border_color),
		border = bw,
	}
	bounds := [4]f32{x0 - 1, y0 - 1, x1 + 1, y1 + 1}
	if fill.a == 0 && f2.a == 0 { // only the border: its inside costs nothing
		in_ := max(radius.x, radius.y, radius.z, radius.w) * s + bw + 1
		push_hollow(p, bounds, {x0 + in_, y0 + in_, x1 - in_, y1 - in_})
	} else {
		push_prim(p, bounds)
	}
}

draw_rect :: proc(r: Rect, color: Color, radius: f32 = 0) {
	draw_box(r, color, radius)
}

// A soft drop shadow for a rounded rect. blur is the visual blur radius.
// hole: where it need not be drawn, as something opaque covers it.
draw_shadow :: proc(r: Rect, radius: f32, blur: f32, color: Color, offset: [2]f32 = {0, 0}, spread: f32 = 0, hole: Rect = {}) {
	if color.a == 0 do return
	s := ctx.scale
	r := inset(offset_rect(r, offset), -spread)
	x0, y0 := r.x * s, r.y * s
	x1, y1 := (r.x + r.w) * s, (r.y + r.h) * s
	sigma := max(blur * s * 0.5, 0.5)
	pad := sigma * 3 + 1
	p := Prim{
		kind = .Shadow,
		a = {x0, y0, x1, y1},
		b = {min(radius * s, min(x1 - x0, y1 - y0) / 2), sigma, 0, 0},
		color = opacity_mul(color),
	}
	h := [4]f32{math.ceil(hole.x * s), math.ceil(hole.y * s), math.floor((hole.x + hole.w) * s), math.floor((hole.y + hole.h) * s)}
	push_hollow(p, {x0 - pad, y0 - pad, x1 + pad, y1 + pad}, h)
}

// The drop shadow of something floating above the page: 1 for a resting
// card or control, 2 for menus and popovers, 3 for dialogs. Two layers, a
// tight contact shadow and a wide ambient one, read as depth where a single
// blur reads as a smudge. Not drawn under the box itself, but for its
// corners, unless it is fading: put something opaque on it.
draw_elevation :: proc(r: Rect, radius: f32, level: int) {
	hole := inset(r, radius + 1) if ctx.opacity >= 1 else {}
	k: f32 = 2.4 if ctx.theme.dark else 1
	sh :: proc(a, k: f32) -> Color { return {0, 0, 8, u8(min(a * k, 255))} }
	switch level {
	case 1:
		draw_shadow(r, radius, 2, sh(15, k), {0, 1}, hole = hole)
	case 2:
		draw_shadow(r, radius, 28, sh(30, k), {0, 10}, hole = hole)
		draw_shadow(r, radius, 5, sh(20, k), {0, 2}, hole = hole)
	case:
		draw_shadow(r, radius, 64, sh(52, k), {0, 28}, hole = hole)
		draw_shadow(r, radius, 14, sh(24, k), {0, 6}, hole = hole)
	}
}

// An anti-aliased line with round caps.
draw_line :: proc(a, b: [2]f32, width: f32, color: Color) {
	s := ctx.scale
	pa, pb := a * s, b * s
	w := width * s
	pad := w * 0.5 + 2
	push_prim(Prim{
		kind = .Segment,
		a = {pa.x, pa.y, pb.x, pb.y},
		b = {w, 0, 0, 0},
		color = opacity_mul(color),
	}, {min(pa.x, pb.x) - pad, min(pa.y, pb.y) - pad, max(pa.x, pb.x) + pad, max(pa.y, pb.y) + pad})
}

draw_polyline :: proc(points: [][2]f32, width: f32, color: Color) {
	for i in 1..<len(points) do draw_line(points[i-1], points[i], width, color)
}

draw_circle :: proc(center: [2]f32, radius: f32, color: Color) {
	draw_box({center.x - radius, center.y - radius, radius * 2, radius * 2}, color, radius)
}

draw_ring :: proc(center: [2]f32, radius: f32, width: f32, color: Color) {
	draw_box({center.x - radius, center.y - radius, radius * 2, radius * 2}, {}, radius, width, color)
}

// An arc from angle a0 to a1 (radians, 0 = right, clockwise on screen).
draw_arc :: proc(center: [2]f32, radius: f32, a0, a1: f32, width: f32, color: Color) {
	n := clamp(int(abs(a1 - a0) * radius * ctx.scale / 5), 3, 128)
	prev := center + radius * [2]f32{math.cos(a0), math.sin(a0)}
	for i in 1..=n {
		t := a0 + (a1 - a0) * f32(i) / f32(n)
		p := center + radius * [2]f32{math.cos(t), math.sin(t)}
		draw_line(prev, p, width, color)
		prev = p
	}
}

// A filled triangle; c gets color_c (for gradients), the others color.
draw_triangle :: proc(a, b, c: [2]f32, color: Color, color_c: Maybe(Color) = nil) {
	s := ctx.scale
	pa, pb, pc := a * s, b * s, c * s
	push_prim(Prim{
		kind = .Triangle,
		a = {pa.x, pa.y, pb.x, pb.y},
		b = {pc.x, pc.y, 0, 0},
		color = opacity_mul(color),
		color2 = opacity_mul(color_c.? or_else color),
	}, {min(pa.x, pb.x, pc.x), min(pa.y, pb.y, pc.y), max(pa.x, pb.x, pc.x), max(pa.y, pb.y, pc.y)})
}

// A GL texture in r, with rounded corners. uv picks the part of the texture
// (a render target is stored bottom up: pass {0, 1, 1, 0}). srgb says the
// texture has an sRGB format, like drawjoy's render targets and uploads.
draw_image :: proc(texture: u32, r: Rect, uv: [4]f32 = {0, 0, 1, 1}, tint: Color = {255, 255, 255, 255}, radius: [4]f32 = 0, srgb := false) {
	s := ctx.scale
	x0, y0 := math.round(r.x * s), math.round(r.y * s)
	x1, y1 := math.round((r.x + r.w) * s), math.round((r.y + r.h) * s)
	push_image_prim(Prim{
		kind = .Image,
		a = {x0, y0, x1, y1},
		b = radius * s,
		uv = uv,
		color = opacity_mul(tint),
		color2 = opacity_mul(tint),
		border = 1 if srgb else 0,
	}, {x0 - 1, y0 - 1, x1 + 1, y1 + 1}, texture)
}

// One line of text with its top-left at pos. Returns its width.
draw_text :: proc(pos: [2]f32, text: string, style: Text_Style, color: Color) -> f32 {
	return draw_text_raw(pos, line_height(style), text, style, opacity_mul(color))
}

// One line of text aligned inside r (vertically centered).
draw_text_in :: proc(r: Rect, text: string, style: Text_Style, color: Color, align := Align.Start) -> f32 {
	x := r.x
	if align != .Start {
		w := measure_text(text, style)
		x = r.x + (r.w - w) / 2 if align == .Center else r.x + r.w - w
	}
	return draw_text_raw({x, r.y}, r.h, text, style, opacity_mul(color))
}

// Text with an ellipsis if it does not fit in max_w.
draw_text_clipped :: proc(r: Rect, text: string, style: Text_Style, color: Color, align := Align.Start) {
	w := measure_text(text, style)
	if w <= r.w {
		draw_text_in(r, text, style, color, align)
		return
	}
	ell := "…"
	ew := measure_text(ell, style)
	idx := text_index_at(text, style, r.w - ew)
	for idx > 0 && text_x_of(text, style, idx) > r.w - ew do idx -= 1
	x := draw_text_raw({r.x, r.y}, r.h, text[:idx], style, opacity_mul(color))
	draw_text_raw({r.x + x, r.y}, r.h, ell, style, opacity_mul(color))
}
