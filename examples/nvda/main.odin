package nvda

// What is a portfolio of NVDA shares and Polymarket "Will NVIDIA (NVDA)
// close above ___ end of November?" tokens worth for each closing price?

import ui "../../frost"
import "core:fmt"
import "core:strings"

// Snapshot of the NVDA quote and the Polymarket order books. Buying Yes costs
// the Yes ask; buying No costs the No ask, which is 1 - the Yes bid.
SNAPSHOT :: "NVDA and Polymarket prices as of Nov 13, 2026"
SPOT     :: f32(166.19)
X_LO     :: f32(110)
X_HI     :: f32(290)

Strike :: struct { k, yes_bid, yes_ask: f32 }

STRIKES := []Strike{
	{140, 0.855, 0.904}, {150, 0.775, 0.838}, {160, 0.660, 0.720}, {170, 0.500, 0.560},
	{180, 0.350, 0.420}, {190, 0.220, 0.250}, {200, 0.130, 0.180}, {210, 0.030, 0.044},
	{220, 0.005, 0.045}, {230, 0.002, 0.046}, {240, 0.002, 0.047}, {250, 0.002, 0.048},
	{260, 0.002, 0.049},
}

Kind :: enum u8 { Shares, Yes, No }

Position :: struct {
	kind:   Kind,
	strike: f32,
	price:  f32, // per share or per token
	amount: f32, // dollars spent
}

CASH :: f32(1000) // starting cash

// Everything there is to buy, at $0 until you spend on it: the shares, then
// a Yes and a No for each strike.
positions: []Position
scenario := SPOT

main :: proc() {
	positions = make([]Position, 1 + 2 * len(STRIKES))
	positions[0] = {kind = .Shares, price = SPOT, amount = 500}
	for s, i in STRIKES {
		positions[1 + 2 * i] = {kind = .Yes, strike = s.k, price = s.yes_ask}
		positions[2 + 2 * i] = {kind = .No, strike = s.k, price = 1 - s.yes_bid}
	}
	positions[1 + 2 * 4].amount = 100 // Yes, above $180
	ui.run("NVDA at month end", frame, 1180, 860, unified_titlebar = true)
}

// ---------------------------------------------------------------------------
// Model

units :: proc(p: ^Position) -> f32 { return p.amount / p.price }

// What one share or token pays if NVDA closes at s. Polymarket asks for a
// close strictly above the strike, so a close on it resolves No.
pays :: proc(kind: Kind, strike, s: f32) -> f32 {
	switch kind {
	case .Shares: return s
	case .Yes:    return 1 if s > strike else 0
	case .No:     return 1 if s <= strike else 0
	}
	return 0
}

payout :: proc(p: ^Position, s: f32) -> f32 { return units(p) * pays(p.kind, p.strike, s) }

spent :: proc() -> (total: f32) {
	for &p in positions do total += p.amount
	return
}

// Cash left over plus what every position pays.
value_at :: proc(s: f32) -> f32 {
	v := CASH - spent()
	for &p in positions do v += payout(&p, s)
	return v
}

// The market's odds for P(close > k): Yes mid prices, made non-increasing.
above :: proc(i: int) -> f32 {
	p: f32 = 1
	for j in 0..=i do p = min(p, (STRIKES[j].yes_bid + STRIKES[j].yes_ask) / 2)
	return clamp(p, 0, 1)
}

// Probability of each bucket between strikes, below the first and above the
// last, with a price that stands for the bucket. Binaries pay the same
// anywhere in a bucket; shares only approximately, by the midpoint.
Bucket :: struct { lo, hi, p, mid: f32 }

buckets :: proc() -> []Bucket {
	n := len(STRIKES)
	out := make([]Bucket, n + 1, context.temp_allocator)
	out[0] = {X_LO, STRIKES[0].k, 1 - above(0), (X_LO + STRIKES[0].k) / 2}
	for i in 1..<n {
		out[i] = {STRIKES[i-1].k, STRIKES[i].k, above(i-1) - above(i), (STRIKES[i-1].k + STRIKES[i].k) / 2}
	}
	out[n] = {STRIKES[n-1].k, X_HI, above(n-1), (STRIKES[n-1].k + X_HI) / 2}
	return out
}

// Odds for the close: the market's, or every price in U_LO..U_HI equally likely.
Odds :: enum u8 { Market, Uniform }
U_LO :: f32(120)
U_HI :: f32(220)

// What one share or token is expected to pay.
expected_pay :: proc(kind: Kind, strike: f32, odds: Odds) -> (e: f32) {
	switch odds {
	case .Market:
		for b in buckets() do e += b.p * pays(kind, strike, b.mid)
	case .Uniform:
		up := clamp((U_HI - strike) / (U_HI - U_LO), 0, 1) // share of the range above the strike
		switch kind {
		case .Shares: e = (U_LO + U_HI) / 2
		case .Yes:    e = up
		case .No:     e = 1 - up
		}
	}
	return
}

expected_value :: proc(odds: Odds) -> f32 {
	v := CASH - spent()
	for &p in positions do v += units(&p) * expected_pay(p.kind, p.strike, odds)
	return v
}

money :: proc(v: f32, sign := false) -> string {
	digits := fmt.tprintf("%.0f", abs(v))
	b := strings.builder_make(context.temp_allocator)
	if digits != "0" {
		if v < 0 do strings.write_byte(&b, '-')
		else if sign do strings.write_byte(&b, '+')
	}
	strings.write_byte(&b, '$')
	for c, i in digits {
		if i > 0 && (len(digits) - i) % 3 == 0 do strings.write_byte(&b, ',')
		strings.write_rune(&b, c)
	}
	return strings.to_string(b)
}

// ---------------------------------------------------------------------------
// UI

frame :: proc() {
	t := &ui.ctx.theme
	if ui.panel(.Top, 64, pad = 16, bg = t.bg) {
		ui.window_drag_region()
		if ui.row(h = 32, gap = 12) {
			ui.space(ui.ctx.titlebar_inset.x)
			ui.label("Portfolio at month end", .Title)
			ui.spacer()
			ui.label("Starting cash", .Muted)
			ui.label(money(CASH), .Strong)
		}
	}
	if ui.scroll(pad = 24, gap = 20) {
		summary()
		if ui.card(gap = 10) {
			if ui.row(h = 30) {
				ui.label("Value on Nov 30 by NVDA close", .Heading)
				ui.spacer()
				ui.legend({"Portfolio", "Market odds"}, {t.accent, t.text_faint})
			}
			ui.label("Drag across the chart to pick a closing price. Bars show the chance Polymarket gives each range.", .Small_Muted)
			payoff_chart(320)
			if ui.row(h = ui.AUTO, gap = 12) {
				ui.slider("NVDA close", &scenario, X_LO, X_HI, 0, "$%.2f")
				if ui.button("Today", .Refresh) do scenario = SPOT
			}
		}
		if ui.card(gap = 6) do position_list()
	}
}


summary :: proc() {
	t := &ui.ctx.theme
	start := CASH
	v := value_at(scenario)
	lo, hi := f32(1e30), f32(-1e30)
	for x := X_LO; x <= X_HI; x += 0.5 {
		w := value_at(x)
		lo, hi = min(lo, w), max(hi, w)
	}
	pct :: proc(v, start: f32) -> f32 { return (v - start) / start * 100 if start > 0 else 0 }
	if ui.grid(3, gap = 20) {
		if ui.card() {
			ui.metric(fmt.tprintf("If NVDA closes at $%.2f", scenario), money(v), pct(v, start))
			ui.spacer()
			ui.label(fmt.tprintf("%s–%s for $%.0f–$%.0f closes", money(lo), money(hi), X_LO, X_HI), .Small_Muted)
		}
		titles := [Odds]string{.Market = "Expected at market odds", .Uniform = fmt.tprintf("Expected, flat $%.0f–$%.0f", U_LO, U_HI)}
		for odds in Odds {
			ui.scope(int(odds))
			if ui.card() {
				ev := expected_value(odds)
				ui.metric(titles[odds], money(ev), pct(ev, start), icon = .Activity if odds == .Market else .Sliders)
			}
		}
	}
	if spent() > start + 0.5 {
		if ui.card(pad = 12, bg = ui.alpha(t.warning, 0.12)) {
			ui.text("Positions cost", money(spent()), "but starting cash is", money(start), "— the difference is counted as borrowed.", kind = .Muted)
		}
	}
}

payoff_chart :: proc(h: f32, loc := #caller_location) {
	t := &ui.ctx.theme
	id := ui.make_id(loc)
	r := ui.place({300, h}, ui.FILL)
	small := ui.text_style(.Small)
	start := CASH

	n := 361
	vals := make([]f32, n, context.temp_allocator)
	for i in 0..<n do vals[i] = value_at(X_LO + (X_HI - X_LO) * f32(i) / f32(n - 1))
	ylo, yhi, step := f32(0), f32(2000), f32(250) // fixed, so charts compare across portfolios
	lw: f32
	for v := ylo; v <= yhi + step / 2; v += step do lw = max(lw, ui.measure_text(money(v), small))
	plot := ui.Rect{r.x + lw + 10, r.y + 24, r.w - lw - 16, r.h - 24 - 22}
	px :: proc(s: f32, plot: ui.Rect) -> f32 { return plot.x + (s - X_LO) / (X_HI - X_LO) * plot.w }
	py :: proc(v, ylo, yhi: f32, plot: ui.Rect) -> f32 { return plot.y + plot.h - (v - ylo) / (yhi - ylo) * plot.h }

	// grid, axes
	for v := ylo; v <= yhi + step / 2; v += step {
		y := f32(int(py(v, ylo, yhi, plot)))
		ui.draw_rect({plot.x, y, plot.w, 1}, t.divider)
		ui.draw_text_in({r.x, y - 9, lw, 18}, money(v), small, t.text_faint, .End)
	}
	for s := f32(120); s <= X_HI; s += 20 {
		x := px(s, plot)
		ui.draw_text_in({x - 30, plot.y + plot.h + 4, 60, 18}, fmt.tprintf("$%.0f", s), small, t.text_faint, .Center)
	}

	// market odds, as bars along the bottom
	bs := buckets()
	pmax: f32
	for b in bs do pmax = max(pmax, b.p / (b.hi - b.lo))
	for b in bs {
		bh := b.p / (b.hi - b.lo) / pmax * plot.h * 0.35
		x0, x1 := px(b.lo, plot) + 1, px(b.hi, plot) - 1
		ui.draw_box({x0, plot.y + plot.h - bh, x1 - x0, bh}, ui.alpha(t.text_faint, 0.16), {3, 3, 0, 0})
		if b.p >= 0.03 do ui.draw_text_in({x0, plot.y + plot.h - bh - 18, x1 - x0, 16}, fmt.tprintf("%.0f%%", b.p * 100), small, t.text_faint, .Center)
	}

	// value curve, green above the starting cash and red below
	base := py(start, ylo, yhi, plot)
	pts := make([][2]f32, n, context.temp_allocator)
	for v, i in vals do pts[i] = {plot.x + plot.w * f32(i) / f32(n - 1), py(v, ylo, yhi, plot)}
	ui.push_clip(ui.inset(plot, -1))
	for i in 1..<n {
		a, b := pts[i-1], pts[i]
		col := t.success if (a.y + b.y) / 2 <= base else t.danger
		strong, faint := ui.alpha(col, 0.22), ui.alpha(col, 0.02)
		ui.draw_triangle({a.x, base}, {b.x, base}, a, faint, strong)
		ui.draw_triangle(a, b, {b.x, base}, strong, faint)
	}
	ui.draw_rect({plot.x, f32(int(base)), plot.w, 1}, ui.alpha(t.text_muted, 0.6))
	ui.draw_text({plot.x + 6, base - 18}, fmt.tprintf("start %s", money(start)), small, t.text_muted)
	ui.draw_polyline(pts, 2, t.accent)
	ui.pop_clip()

	// today's price
	sx := px(SPOT, plot)
	for y := plot.y; y < plot.y + plot.h; y += 6 do ui.draw_rect({sx, y, 1, 3}, t.text_faint)
	ui.draw_text_in({sx - 50, r.y, 100, 18}, fmt.tprintf("today $%.2f", SPOT), small, t.text_faint, .Center)

	// the chosen close; drag to move it
	res := ui.interact(id, plot)
	if res.hovered || res.down do ui.set_cursor(.Crosshair)
	if res.down do scenario = clamp(X_LO + (ui.ctx.mouse.x - plot.x) / plot.w * (X_HI - X_LO), X_LO, X_HI)
	cx := ui.anim(id, 0, px(scenario, plot), 0 if res.down else 30)
	cv := value_at(scenario)
	cy := clamp(py(cv, ylo, yhi, plot), plot.y, plot.y + plot.h) // off the chart: pinned to its edge
	ui.draw_rect({cx - 0.75, plot.y, 1.5, plot.h}, t.accent)
	ui.draw_circle({cx, cy}, 6.5, t.surface)
	ui.draw_circle({cx, cy}, 4.5, t.accent)
	bold := ui.Text_Style{size = 12, weight = .Semibold}
	tag := fmt.tprintf("$%.2f  →  %s", scenario, money(cv))
	tw := ui.measure_text(tag, bold) + 16
	tx := clamp(cx - tw / 2, plot.x, plot.x + plot.w - tw)
	ty := clamp(cy - 34, plot.y, plot.y + plot.h - 22)
	ui.draw_elevation({tx, ty, tw, 22}, 6, 1)
	ui.draw_box({tx, ty, tw, 22}, t.raised, 6, 1, t.border_strong)
	ui.draw_text_in({tx, ty, tw, 22}, tag, bold, t.text, .Center)
}

position_list :: proc() {
	if ui.row(h = 30) {
		ui.label("Positions", .Heading)
		ui.spacer()
		if ui.button("Sell all", .Refresh, .Ghost) do for &p in positions do p.amount = 0
	}
	ui.label(SNAPSHOT + ". Drag a slider to buy. Each token pays $1 if it resolves your way; fees and slippage are not counted.", .Small_Muted)
	ui.space(6)
	if ui.row(h = 18, gap = 12) {
		ui.label("Strike", .Small_Muted, w = 56)
		ui.label("Chance", .Small_Muted, w = 48, align = .End)
		ui.label("Yes: closes above the strike", .Small_Muted, w = ui.FILL)
		ui.label("No: closes at or below it", .Small_Muted, w = ui.FILL)
		ui.label(fmt.tprintf("Pays at $%.2f", scenario), .Small_Muted, w = 96, align = .End)
	}
	ui.separator(0)
	if ui.row(h = 40, gap = 12) {
		ui.label("Shares", .Strong, w = 56)
		ui.label("", w = 48)
		side(&positions[0])
		ui.label("", w = ui.FILL)
		pays_cell({&positions[0]})
	}
	for s, i in STRIKES {
		ui.scope(i)
		ui.separator(0)
		yes, no := &positions[1 + 2 * i], &positions[2 + 2 * i]
		if ui.row(h = 40, gap = 12) {
			ui.label(fmt.tprintf("$%.0f", s.k), .Strong, w = 56)
			ui.label(fmt.tprintf("%.0f%%", above(i) * 100), .Muted, w = 48, align = .End)
			side(yes)
			side(no)
			pays_cell({yes, no})
		}
	}
}

// Price, a slider for what is spent on it, and the amount. The price is
// green when the position pays at the chosen close.
side :: proc(p: ^Position) {
	t := &ui.ctx.theme
	if ui.row(w = ui.FILL, gap = 10) {
		price := fmt.tprintf("$%.2f", p.price) if p.kind == .Shares else fmt.tprintf("%.1f¢", p.price * 100)
		wins := p.kind != .Shares && pays(p.kind, p.strike, scenario) > 0
		ui.label(price, .Muted, color = t.success if wins else {}, w = 52, align = .End)
		ui.slider("", &p.amount, 0, CASH, 10)
		ui.label(money(p.amount), .Strong if p.amount > 0 else .Faint, w = 52, align = .End)
	}
}

// What a row pays at the chosen close, and the gain on what it cost.
pays_cell :: proc(ps: []^Position) {
	t := &ui.ctx.theme
	pay, cost: f32
	for p in ps { pay += payout(p, scenario); cost += p.amount }
	if cost == 0 {
		ui.label("–", .Faint, w = 96, align = .End)
	} else if ui.column(w = 96, gap = 0, align = .End) {
		gain := pay - cost
		ui.label(money(pay), .Strong)
		ui.label(money(gain, sign = true), .Small, color = t.success if gain >= 0 else t.danger)
	}
}
