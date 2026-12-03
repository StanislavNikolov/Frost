package dashboard

import ui "../../frost"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"

Order :: struct {
	id:       int,
	customer: string,
	product:  int,
	status:   int, // 0 paid, 1 pending, 2 refunded, 3 failed
	amount:   f32,
	day:      int,
}

PRODUCTS := []string{"Frost Pro", "Frost Teams", "Glass Runtime", "Drawjoy Studio", "Support Plan"}
STATUS   := []string{"Paid", "Pending", "Refunded", "Failed"}
NAMES    := []string{"Acme", "Globex", "Initech", "Umbrella", "Hooli", "Soylent", "Stark", "Wayne", "Wonka", "Cyberdyne", "Tyrell", "Aperture", "Black Mesa", "Massive Dynamic", "Vandelay"}
COLS     := []ui.Table_Column{{"Order", 90, .Start}, {"Customer", 0, .Start}, {"Product", 0, .Start}, {"Status", 130, .Start}, {"Date", 110, .Start}, {"Amount", 110, .End}}
RANGES   := []string{"7D", "30D", "90D", "12M"}
MONTHS   := []string{"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
SUFFIX   := []string{"Inc", "Corp", "Ltd", "GmbH", "LLC"}
DAYS     := [4]int{7, 30, 90, 365}

orders:   [dynamic]Order
view:     [dynamic]int // filtered + sorted indices into orders
view_key: string
query:    strings.Builder
status_f := 0
range_i  := 1
sort_col := 0
sort_desc := true
selected := -1
page     := 0
live:     [120]f32
live_t:   f64
live_total := 1284

main :: proc() {
	generate()
	ui.run("Frost Analytics", frame, 1320, 880, unified_titlebar = true)
}

frame :: proc() {
	tick_live()
	t := &ui.ctx.theme

	if ui.panel(.Left, 232, pad = 12, gap = 2) do sidebar()
	if ui.panel(.Top, 64, pad = 16, bg = t.bg) {
		ui.window_drag_region()
		if ui.row(h = 32) {
			if ui.column(gap = 0) {
				ui.label("Overview", .Title)
			}
			ui.space(12)
			ui.badge("Live", t.success)
			ui.spacer()
			ui.segmented(&range_i, RANGES)
			if ui.button("Export", .Download) do ui.push_toast("Exported 10,000 orders to orders.csv", .Success)
			ui.avatar("Stan Nikolov", 30)
		}
	}
	if ui.scroll(pad = 24, gap = 20) {
		kpis()
		if ui.row(h = ui.AUTO, gap = 20) {
			if ui.card(w = ui.FILL, h = 380) do revenue_chart()
			if ui.card(w = 340, h = 380) do live_card()
		}
		if ui.grid(3, gap = 20) {
			if ui.card() do channels_card()
			if ui.card() do products_card()
			if ui.card() do sources_card()
		}
		if ui.card(pad = 0, h = 560, gap = 0) do orders_table()
	}
}

sidebar :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 28) do ui.window_drag_region()
	if ui.row(h = 40, gap = 10) {
		r := ui.place({28, 28})
		ui.draw_box(r, t.accent, 8, 0, {}, ui.darken(t.accent, 0.3))
		ui.draw_icon(.Activity, ui.inset(r, 6), {255, 255, 255, 255}, 2.4)
		ui.label("Analytics", .Heading)
	}
	ui.space(10)
	ui.section("Workspace")
	@(static) nav := 0
	items := []struct{ s: string, i: ui.Icon, n: int }{
		{"Overview", .Home, 0}, {"Revenue", .Trending_Up, 0}, {"Orders", .Inbox, 18}, {"Customers", .Users, 0},
		{"Products", .Box, 0}, {"Reports", .Bar_Chart, 0},
	}
	for it, i in items do if ui.nav_item(it.s, it.i, nav == i, it.n) do nav = i
	ui.space(10)
	ui.section("Settings")
	ui.nav_item("Integrations", .Zap)
	ui.nav_item("Team", .Users)
	ui.nav_item("Preferences", .Settings)
	ui.spacer()
	if ui.card(pad = 14, gap = 6, bg = ui.alpha(t.accent, 0.08)) {
		ui.label("Pro trial", .Strong)
		ui.label("9 of 14 days used", .Small_Muted)
		ui.progress(9.0 / 14)
		ui.space(2)
		if ui.button("Upgrade", .Zap, .Primary, w = ui.FILL) do ui.push_toast("Thanks for upgrading!", .Success)
	}
}

kpis :: proc() {
	days := f32(DAYS[range_i])
	k := days / 30
	if ui.grid(4, gap = 20) {
		if ui.card() do ui.metric("Revenue", fmt.tprintf("$%s", ui.short_num(48230 * k + f32(live_total) * 39)), 12.4, spark(1, 16), .Trending_Up)
		if ui.card() do ui.metric("Orders", ui.short_num(1204 * k + f32(live_total - 1284)), 8.1, spark(2, 16), .Inbox)
		if ui.card() do ui.metric("New customers", ui.short_num(318 * k), -2.3, spark(3, 16, -1), .Users)
		if ui.card() do ui.metric("Conversion", fmt.tprintf("%.2f%%", 3.42 + 0.1 * math.sin(f32(range_i))), 0.6, spark(4, 16), .Activity)
	}
}

spark :: proc(seed: int, n: int, trend: f32 = 1) -> []f32 {
	out := make([]f32, n, context.temp_allocator)
	for i in 0..<n {
		out[i] = 10 + trend * f32(i) * 0.5 + 1.6 * math.sin(f32(i) * 0.8 + f32(seed + range_i)) + rnd(seed * 100 + i) * 0.8
	}
	return out
}

revenue_chart :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 30) {
		if ui.column(gap = 0) {
			ui.label("Revenue", .Heading)
		}
		ui.spacer()
		ui.legend({"This period", "Previous period"}, {t.series[0], t.text_faint})
	}
	ui.label(fmt.tprintf("Compared with the previous %s", RANGES[range_i]), .Small_Muted)
	ui.space(8)
	n := 24
	cur := make([]f32, n, context.temp_allocator)
	prev := make([]f32, n, context.temp_allocator)
	labels := make([]string, n, context.temp_allocator)
	for i in 0..<n {
		x := f32(i)
		cur[i] = 1800 + x * 60 + 420 * math.sin(x * 0.55 + f32(range_i)) + rnd(i + 7 * range_i) * 250
		prev[i] = 1600 + x * 35 + 380 * math.sin(x * 0.5 + 1.3) + rnd(i + 99) * 200
		labels[i] = fmt.tprintf("%s %d", MONTHS[9 + i / 16 % 2], i % 16 * 2 + 1) if range_i < 3 else MONTHS[i / 2]
	}
	ui.line_chart({{name = "This period", values = cur}, {name = "Previous period", values = prev, color = t.text_faint}}, labels, h = 270,
		y_fmt = proc(v: f32) -> string { return fmt.tprintf("$%s", ui.short_num(v)) })
}

live_card :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 30, gap = 8) {
		ui.label("Live visitors", .Heading)
		ui.spacer()
		pulse := 0.5 + 0.5 * math.sin(f32(ui.ctx.time) * 4)
		r := ui.place({10, 10})
		ui.draw_circle({r.x + 5, r.y + 5}, 5 + 3 * pulse, ui.alpha(t.success, 0.25 * (1 - pulse)))
		ui.draw_circle({r.x + 5, r.y + 5}, 4, t.success)
		ui.label("Real time", .Small_Muted)
	}
	cur := live[len(live) - 1]
	if ui.row(h = ui.AUTO, gap = 8) {
		ui.label(fmt.tprintf("%.0f", cur), .Display)
		if ui.column(gap = 0) {
			ui.space(14)
			ui.label("on the site now", .Muted)
		}
	}
	ui.space(4)
	r := ui.place({0, 150}, ui.FILL)
	ui.draw_sparkline(r, live[:], t.accent)
	ui.space(10)
	ui.separator()
	if ui.row(h = 26) {
		ui.label("Orders today", .Muted)
		ui.spacer()
		ui.label(fmt.tprint(live_total), .Strong)
	}
	if ui.row(h = 26) {
		ui.label("Avg. session", .Muted)
		ui.spacer()
		ui.label("4m 12s", .Strong)
	}
}

// Advances the live chart ten times a second. Between ticks the app is idle.
tick_live :: proc() {
	visitors :: proc(k: f32) -> f32 {
		return 150 + 22 * math.sin(k * 0.07) + 9 * math.sin(k * 0.23 + 1) + 4 * math.sin(k * 0.61)
	}
	if live_t == 0 {
		for i in 0..<len(live) do live[i] = visitors(f32(i))
		live_t = ui.ctx.time
	}
	for ui.ctx.time - live_t >= 0.1 {
		live_t += 0.1
		copy(live[:], live[1:])
		k := f32(live_t * 10) + f32(len(live))
		live[len(live) - 1] = visitors(k) + rnd(int(k)) * 1.5
		if int(k) % 17 == 0 do live_total += 1
	}
	ui.wake_after(live_t + 0.1 - ui.ctx.time)
}

channels_card :: proc() {
	ui.label("Sales by channel", .Heading)
	ui.label("Units sold this period", .Small_Muted)
	ui.space(8)
	ui.bar_chart({420, 380, 260, 310, 190, 120}, {"Web", "iOS", "Android", "API", "Partners", "Retail"}, h = 220)
}

products_card :: proc() {
	t := &ui.ctx.theme
	ui.label("Top products", .Heading)
	ui.label("Share of revenue", .Small_Muted)
	ui.space(6)
	shares := []f32{0.38, 0.24, 0.17, 0.12, 0.09}
	for p, i in PRODUCTS {
		if ui.row(h = 22) {
			ui.label(p)
			ui.spacer()
			ui.label(fmt.tprintf("%.0f%%", shares[i] * 100), .Muted)
		}
		ui.progress(shares[i] / shares[0], h = 6, color = t.series[i % len(t.series)])
		ui.space(4)
	}
}

sources_card :: proc() {
	t := &ui.ctx.theme
	ui.label("Traffic sources", .Heading)
	ui.label("Sessions this period", .Small_Muted)
	ui.space(10)
	if ui.row(h = ui.AUTO, gap = 20) {
		ui.donut({46, 27, 15, 12}, {"Search", "Direct", "Social", "Email"}, size = 170, thickness = 16, center_title = "84.2k", center_sub = "sessions")
		if ui.column(gap = 12) {
			ui.space(24)
			names := []string{"Search", "Direct", "Social", "Email"}
			vals := []string{"46%", "27%", "15%", "12%"}
			for n, i in names {
				if ui.row(h = 20, gap = 8, w = 120) {
					r := ui.place({8, 8})
					ui.draw_circle({r.x + 4, r.y + 4}, 4, t.series[i])
					ui.label(n, .Muted)
					ui.spacer()
					ui.label(vals[i], .Strong)
				}
			}
		}
	}
}

orders_table :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = ui.AUTO, pad = 16, gap = 10) {
		if ui.column(gap = 0) {
			ui.label("Orders", .Heading)
			ui.label(fmt.tprintf("%d orders · click a header to sort", len(view)), .Small_Muted)
		}
		ui.spacer()
		ui.text_box(&query, "Search customers…", w = 220, icon = .Search)
		ui.dropdown(&status_f, {"All statuses", "Paid", "Pending", "Refunded", "Failed"}, w = 150)
	}
	refresh_view()
	if ui.table(COLS, &sort_col, &sort_desc) {
		first, last := ui.table_rows(len(view))
		for vi in first..<last {
			o := &orders[view[vi]]
			if ui.table_row(selected == o.id) do selected = o.id
			ui.cell(fmt.tprintf("#%d", o.id), kind = .Muted)
			ui.cell(o.customer)
			ui.cell(PRODUCTS[o.product])
			ui.cell_badge(STATUS[o.status], []ui.Color{t.success, t.warning, t.text_faint, t.danger}[o.status])
			ui.cell(fmt.tprintf("Nov %d", 11 - o.day % 30 if o.day % 30 < 11 else 30 - o.day % 30 + 11), kind = .Muted)
			ui.cell(fmt.tprintf("$%.2f", o.amount))
		}
	}
}

// Rebuilds the filtered/sorted index only when its inputs change.
refresh_view :: proc() {
	key := fmt.tprintf("%s|%d|%d|%v", strings.to_string(query), status_f, sort_col, sort_desc)
	if key == view_key do return
	delete(view_key)
	view_key = strings.clone(key)
	clear(&view)
	q := strings.to_lower(strings.to_string(query), context.temp_allocator)
	for o, i in orders {
		if status_f > 0 && o.status != status_f - 1 do continue
		if q != "" && !strings.contains(strings.to_lower(o.customer, context.temp_allocator), q) do continue
		append(&view, i)
	}
	less :: proc(a, b: int) -> bool {
		x, y := &orders[a], &orders[b]
		r: bool
		switch sort_col {
		case 0: r = x.id < y.id
		case 1: r = x.customer < y.customer
		case 2: r = x.product < y.product
		case 3: r = x.status < y.status
		case 4: r = x.day > y.day
		case:   r = x.amount < y.amount
		}
		return !r if sort_desc else r
	}
	slice.stable_sort_by(view[:], less)
}

rnd :: proc(i: int) -> f32 {
	x := u32(i) * 747796405 + 2891336453
	x = ((x >> ((x >> 28) + 4)) ~ x) * 277803737
	x = (x >> 22) ~ x
	return f32(x % 10000) / 5000 - 1
}

generate :: proc() {
	for i in 0..<10_000 {
		r := rnd(i * 7) * 0.5 + 0.5
		st := 0
		switch {
		case r > 0.93: st = 3
		case r > 0.85: st = 2
		case r > 0.70: st = 1
		}
		append(&orders, Order{
			id = 20000 + i,
			customer = fmt.aprintf("%s %s", NAMES[(i * 7 + i / 3) % len(NAMES)], SUFFIX[i % 5]),
			product = (i * 13) % len(PRODUCTS),
			status = st,
			amount = 40 + (rnd(i * 3) * 0.5 + 0.5) * 2400,
			day = i / 40,
		})
	}
}
