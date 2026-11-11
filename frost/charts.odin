package frost

import "core:fmt"
import "core:math"

// Rounds a range out to "nice" tick values (1, 2, 2.5, 5 x 10^n).
nice_range :: proc(lo, hi: f32, ticks := 4) -> (nlo, nhi, step: f32) {
	lo, hi := lo, hi
	if hi <= lo do hi = lo + 1
	raw := (hi - lo) / f32(ticks)
	mag := math.pow(10, math.floor(math.log10(raw)))
	for m in ([]f32{1, 2, 2.5, 5, 10}) {
		step = m * mag
		if step >= raw do break
	}
	nlo = math.floor(lo / step) * step
	nhi = math.ceil(hi / step) * step
	return
}

// Short human number: 1.2k, 3.4M.
short_num :: proc(v: f32, decimals := 1) -> string {
	a := abs(v)
	switch {
	case a >= 1e9: return fmt.tprintf("%.*fB", decimals, v / 1e9)
	case a >= 1e6: return fmt.tprintf("%.*fM", decimals, v / 1e6)
	case a >= 1e4: return fmt.tprintf("%.*fk", decimals, v / 1e3)
	case a >= 100 || v == math.floor(v): return fmt.tprintf("%.0f", v)
	}
	return fmt.tprintf("%.*f", decimals, v)
}

// Monotone cubic interpolation (Fritsch–Carlson): smooth, never overshoots.
@(private)
smooth_points :: proc(pts: [][2]f32, sub: int) -> [][2]f32 {
	n := len(pts)
	if n < 3 do return pts
	m := make([]f32, n, context.temp_allocator)
	d := make([]f32, n - 1, context.temp_allocator)
	for i in 0..<n-1 do d[i] = (pts[i+1].y - pts[i].y) / max(pts[i+1].x - pts[i].x, 1e-4)
	m[0], m[n-1] = d[0], d[n-2]
	for i in 1..<n-1 do m[i] = 0 if d[i-1] * d[i] <= 0 else (d[i-1] + d[i]) / 2
	for i in 0..<n-1 {
		if d[i] == 0 { m[i], m[i+1] = 0, 0; continue }
		a, b := m[i] / d[i], m[i+1] / d[i]
		s := a * a + b * b
		if s > 9 {
			k := 3 / math.sqrt(s)
			m[i], m[i+1] = k * a * d[i], k * b * d[i]
		}
	}
	out := make([dynamic][2]f32, 0, (n - 1) * sub + 1, context.temp_allocator)
	for i in 0..<n-1 {
		p0, p1 := pts[i], pts[i+1]
		hx := p1.x - p0.x
		for k in 0..<sub {
			t := f32(k) / f32(sub)
			t2, t3 := t * t, t * t * t
			h00 := 2*t3 - 3*t2 + 1
			h10 := t3 - 2*t2 + t
			h01 := -2*t3 + 3*t2
			h11 := t3 - t2
			append(&out, [2]f32{p0.x + hx * t, h00 * p0.y + h10 * hx * m[i] + h01 * p1.y + h11 * hx * m[i+1]})
		}
	}
	append(&out, pts[n-1])
	return out[:]
}

@(private)
draw_area :: proc(pts: [][2]f32, base_y: f32, color: Color) {
	top := alpha(color, 0.28 if ctx.theme.dark else 0.2)
	bot := alpha(color, 0)
	for i in 1..<len(pts) {
		a, b := pts[i-1], pts[i]
		draw_triangle({a.x, base_y}, {b.x, base_y}, a, bot, top)
		draw_triangle(a, b, {b.x, base_y}, top, bot)
	}
}

Chart_Series :: struct {
	name:   string,
	values: []f32,
	color:  Color, // zero: from the theme's series colors
}

// A line chart with an optional gradient area, grid, axis labels and a
// hover crosshair with a tooltip listing every series.
line_chart :: proc(series: []Chart_Series, x_labels: []string = nil, h: f32 = 220, area := true, smooth := true, y_fmt: proc(v: f32) -> string = nil, loc := #caller_location) {
	t := &ctx.theme
	id := make_id(loc)
	r := place({200, h}, FILL)
	if len(series) == 0 || len(series[0].values) < 2 do return
	n := len(series[0].values)
	lo, hi := f32(math.F32_MAX), f32(-math.F32_MAX)
	for s in series do for v in s.values { lo = min(lo, v); hi = max(hi, v) }
	if lo > 0 && lo < hi * 0.5 do lo = 0
	ylo, yhi, step := nice_range(lo, hi, 4)
	fmt_y := y_fmt if y_fmt != nil else proc(v: f32) -> string { return short_num(v) }

	small := text_style(.Small)
	lw: f32
	for v := ylo; v <= yhi + step * 0.5; v += step do lw = max(lw, measure_text(fmt_y(v), small))
	plot := Rect{r.x + lw + 10, r.y + 6, r.w - lw - 14, r.h - 6 - (22 if x_labels != nil else 4)}
	to_y :: proc(v, ylo, yhi: f32, plot: Rect) -> f32 { return plot.y + plot.h - (v - ylo) / (yhi - ylo) * plot.h }

	for v := ylo; v <= yhi + step * 0.5; v += step {
		y := math.round(to_y(v, ylo, yhi, plot))
		draw_rect({plot.x, y, plot.w, 1}, t.divider if t.dark else t.border)
		draw_text_in({r.x, y - 9, lw, 18}, fmt_y(v), small, t.text_faint, .End)
	}
	dx := plot.w / f32(n - 1)
	if x_labels != nil {
		every := max(1, int(math.ceil(f32(n) * 60 / plot.w)))
		for i := 0; i < n && i < len(x_labels); i += every {
			x := plot.x + f32(i) * dx
			draw_text_in({x - 40, plot.y + plot.h + 4, 80, 18}, x_labels[i], small, t.text_faint, .Center)
		}
	}

	res := interact(id, plot)
	hover := -1
	if res.hovered {
		hover = clamp(int(math.round((mouse_pos().x - plot.x) / dx)), 0, n - 1)
	}
	hx := anim(id, 0, plot.x + f32(max(hover, 0)) * dx, 30)
	ha := anim(id, 1, 1 if hover >= 0 else 0, 20)

	push_clip(inset(plot, -3))
	for s, si in series {
		col := s.color if s.color.a > 0 else t.series[si % len(t.series)]
		pts := make([][2]f32, len(s.values), context.temp_allocator)
		for v, i in s.values do pts[i] = {plot.x + f32(i) * dx, to_y(v, ylo, yhi, plot)}
		line := smooth_points(pts, 8) if smooth else pts
		if area && si == 0 do draw_area(line, plot.y + plot.h, col)
		draw_polyline(line, 2, col)
	}
	pop_clip()

	if ha > 0.01 && hover >= 0 {
		draw_rect({math.round(hx), plot.y, 1, plot.h}, alpha(t.text_faint, ha * 0.8))
		for s, si in series {
			col := s.color if s.color.a > 0 else t.series[si % len(t.series)]
			y := to_y(s.values[hover], ylo, yhi, plot)
			draw_circle({hx, y}, 5.5, t.surface)
			draw_circle({hx, y}, 4, col)
		}
		// tooltip card
		pl, pc := set_layer(.Tooltip)
		defer restore_layer(pl, pc)
		bst := Text_Style{size = 12, weight = .Semibold}
		w: f32 = 0
		title := x_labels[hover] if x_labels != nil && hover < len(x_labels) else fmt.tprint(hover)
		w = measure_text(title, bst)
		for s in series do w = max(w, measure_text(s.name, small) + measure_text(fmt_y(s.values[hover]), bst) + 36)
		w += 20
		th := 30 + f32(len(series)) * 20
		tx := hx + 14
		if tx + w > r.x + r.w do tx = hx - 14 - w
		ty := clamp(mouse_pos().y - th / 2, plot.y, plot.y + plot.h - th)
		tr := offset_rect({math.round(tx), math.round(ty), w, th}, ctx.mouse_bias)
		ctx.opacity = ha
		draw_shadow({tr.x, tr.y + 4, tr.w, tr.h}, 8, 16, alpha(t.shadow, 1 if t.dark else 1.6))
		draw_box(tr, t.raised, 8, 1, t.border_strong if t.dark else t.border)
		draw_text({tr.x + 10, tr.y + 6}, title, bst, t.text)
		for s, si in series {
			col := s.color if s.color.a > 0 else t.series[si % len(t.series)]
			y := tr.y + 26 + f32(si) * 20
			draw_circle({tr.x + 14, y + 9}, 3.5, col)
			draw_text({tr.x + 24, y}, s.name, small, t.text_muted)
			draw_text_in({tr.x, y, tr.w - 10, 18}, fmt_y(s.values[hover]), bst, t.text, .End)
		}
		ctx.opacity = 1
	}
}

// Vertical bars with rounded tops. Hovering a bar shows its value.
bar_chart :: proc(values: []f32, labels: []string = nil, color: Color = {}, h: f32 = 200, highlight := -1, loc := #caller_location) {
	t := &ctx.theme
	id := make_id(loc)
	r := place({200, h}, FILL)
	n := len(values)
	if n == 0 do return
	hi: f32 = 0
	for v in values do hi = max(hi, v)
	_, yhi, step := nice_range(0, hi, 4)
	small := text_style(.Small)
	lw := measure_text(short_num(yhi), small)
	plot := Rect{r.x + lw + 10, r.y + 6, r.w - lw - 12, r.h - 6 - (22 if labels != nil else 4)}
	for v: f32 = 0; v <= yhi + step * 0.5; v += step {
		y := math.round(plot.y + plot.h - v / yhi * plot.h)
		draw_rect({plot.x, y, plot.w, 1}, t.divider if t.dark else t.border)
		draw_text_in({r.x, y - 9, lw, 18}, short_num(v), small, t.text_faint, .End)
	}
	slot := plot.w / f32(n)
	bw := min(slot * 0.62, 44)
	col := color if color.a > 0 else t.accent
	for v, i in values {
		x := plot.x + slot * f32(i) + (slot - bw) / 2
		bh := v / yhi * plot.h
		br := Rect{math.round(x), plot.y + plot.h - bh, math.round(bw), bh}
		bid := make_id(loc, u64(i) + 1)
		res := interact(bid, {plot.x + slot * f32(i), plot.y, slot, plot.h})
		hv := anim(bid, 0, 1 if res.hovered else 0, 26)
		c := col
		if highlight >= 0 && highlight != i do c = alpha(col, 0.45)
		c = mix(c, lighten(col, 0.18), hv)
		rad := min(5, bw / 2)
		draw_box(br, c, {rad, rad, 0, 0}, 0, {}, mix(c, darken(c, 0.12), 0.6))
		if labels != nil && i < len(labels) {
			draw_text_in({plot.x + slot * f32(i), plot.y + plot.h + 4, slot, 18}, labels[i], small, t.text_faint if hv < 0.5 else t.text, .Center)
		}
		if res.hovered do tooltip_at(fmt.tprintf("%s  %s", labels[i] if labels != nil && i < len(labels) else "", short_num(v, 2)), br)
	}
}

// A tiny line chart without axes.
sparkline :: proc(values: []f32, color: Color = {}, w: f32 = 96, h: f32 = 32, area := true) {
	r := place({w, h}, w)
	draw_sparkline(r, values, color, area)
}

draw_sparkline :: proc(r: Rect, values: []f32, color: Color = {}, area := true) {
	if len(values) < 2 do return
	col := color if color.a > 0 else ctx.theme.accent
	lo, hi := values[0], values[0]
	for v in values { lo = min(lo, v); hi = max(hi, v) }
	if hi == lo do hi = lo + 1
	pts := make([][2]f32, len(values), context.temp_allocator)
	for v, i in values {
		pts[i] = {r.x + f32(i) / f32(len(values) - 1) * r.w, r.y + 2 + (1 - (v - lo) / (hi - lo)) * (r.h - 4)}
	}
	line := smooth_points(pts, 6)
	if area do draw_area(line, r.y + r.h, col)
	draw_polyline(line, 1.75, col)
}

// A ring chart. Hovering a segment shows its share.
donut :: proc(values: []f32, names: []string = nil, colors: []Color = nil, size: f32 = 150, thickness: f32 = 14, center_title := "", center_sub := "", loc := #caller_location) {
	t := &ctx.theme
	id := make_id(loc)
	r := place({size, size})
	c := [2]f32{r.x + size / 2, r.y + size / 2}
	rad := size / 2 - thickness / 2 - 3
	total: f32
	for v in values do total += v
	if total <= 0 do return
	res := interact(id, r)
	m := mouse_pos() - c
	md := math.sqrt(m.x * m.x + m.y * m.y)
	ma := math.atan2(m.y, m.x) + math.PI / 2
	if ma < 0 do ma += 2 * math.PI
	gap := (thickness * 0.5 + 2.5) / rad
	a := f32(0)
	hover := -1
	for v, i in values {
		span := v / total * 2 * math.PI
		if res.hovered && abs(md - rad) < thickness && ma >= a && ma < a + span do hover = i
		a += span
	}
	a = 0
	for v, i in values {
		span := v / total * 2 * math.PI
		col := colors[i] if colors != nil && i < len(colors) else t.series[i % len(t.series)]
		hv := anim(make_id(loc, u64(i) + 1), 0, 1 if hover == i else 0, 24)
		a0 := a - math.PI / 2 + gap / 2
		a1 := a + span - math.PI / 2 - gap / 2
		if a1 > a0 do draw_arc(c, rad, a0, a1, thickness + hv * 4, col)
		else do draw_circle(c + rad * [2]f32{math.cos(a0), math.sin(a0)}, thickness / 2, col)
		a += span
	}
	if hover >= 0 {
		name := names[hover] if names != nil && hover < len(names) else ""
		draw_text_in({r.x, c.y - 18, size, 22}, fmt.tprintf("%.0f%%", values[hover] / total * 100), Text_Style{size = 20, weight = .Semibold}, t.text, .Center)
		draw_text_in({r.x, c.y + 4, size, 16}, name, text_style(.Small), t.text_muted, .Center)
	} else {
		if center_title != "" do draw_text_in({r.x, c.y - 18, size, 22}, center_title, Text_Style{size = 20, weight = .Semibold}, t.text, .Center)
		if center_sub != "" do draw_text_in({r.x, c.y + 4, size, 16}, center_sub, text_style(.Small), t.text_muted, .Center)
	}
}

// A row of colored dots with names.
legend :: proc(names: []string, colors: []Color = nil) {
	t := &ctx.theme
	st := text_style(.Small)
	total := f32(len(names) - 1) * 16
	for n in names do total += measure_text(n, st) + 14
	if row(h = 20, gap = 16, w = total) {
		for n, i in names {
			col := colors[i] if colors != nil && i < len(colors) else t.series[i % len(t.series)]
			r := place({measure_text(n, st) + 14, 20})
			draw_circle({r.x + 4, r.y + 10}, 4, col)
			draw_text_in({r.x + 14, r.y, r.w - 14, r.h}, n, st, t.text_muted)
		}
	}
}

// A KPI tile body: label, big value, change vs. previous period and an
// optional sparkline. Put it in a card().
metric :: proc(label: string, value: string, delta: f32 = math.F32_MAX, spark: []f32 = nil, icon := Icon.None) {
	t := &ctx.theme
	if row(h = 20, gap = 6) {
		if icon != .None {
			r := place({16, 16})
			draw_icon(icon, r, t.text_muted, 2)
		}
		text(label, kind = .Muted)
	}
	space(2)
	if row(h = AUTO, gap = 10) {
		vs := Text_Style{size = 26, weight = .Semibold}
		r := place({measure_text(value, vs), 34})
		draw_text_in(r, value, vs, t.text)
		if delta != math.F32_MAX {
			up := delta >= 0
			col := t.success if up else t.danger
			s := fmt.tprintf("%s%.1f%%", "+" if up else "", delta)
			st := Text_Style{size = 11.5, weight = .Semibold}
			tw := measure_text(s, st)
			br := place({tw + 26, 22})
			br.y = r.y + (r.h - 22) / 2 + 2
			draw_box(br, alpha(col, 0.15), 11)
			draw_icon(.Trending_Up if up else .Trending_Down, {br.x + 6, br.y + 4, 14, 14}, col, 2.2)
			draw_text_in({br.x + 21, br.y, tw + 2, br.h}, s, st, lighten(col, 0.1) if t.dark else darken(col, 0.1))
		}
	}
	if spark != nil {
		space(6)
		r := place({0, 36}, FILL)
		draw_sparkline(r, spark, t.success if len(spark) > 1 && spark[len(spark)-1] >= spark[0] else t.danger)
	}
}
