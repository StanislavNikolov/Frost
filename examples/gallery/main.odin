package gallery

import ui "../../frost"
import "core:strings"
import "core:fmt"
import "core:math"

Page :: enum { Components, Data, Overlays, Typography }
page: Page

theme_i := 0
accent_i := 0
search, name, password, notes: strings.Builder
agree := true
newsletter := false
wifi := true
bluetooth := false
plan := 1
volume: f32 = 0.62
quality := 72
size_i := 1
tab_a, tab_b, tab_c := 0, 1, 0
show_modal := false
sel_row := 2
sort_col := 0
sort_desc := false

ACCENTS := []ui.Color{{}, ui.rgb(0x8B5CF6), ui.rgb(0x10B981), ui.rgb(0xF97316), ui.rgb(0xEC4899), ui.rgb(0x0EA5E9)}

main :: proc() {
	ui.run("Frost Gallery", frame, 1240, 820, unified_titlebar = true)
}

frame :: proc() {
	if ui.panel(.Left, 236, resizable = true) {
		if ui.row(h = 22) do ui.window_drag_region() // the window buttons sit here
		brand()
		ui.space(10)
		ui.section("Components")
		icons := [Page]ui.Icon{.Components = .Grid, .Data = .Bar_Chart, .Overlays = .Layers, .Typography = .Pencil}
		for p in Page {
			if ui.nav_item(fmt.tprint(p), icons[p], page == p, count = 3 if p == .Overlays else 0) do page = p
		}
		ui.spacer()
		ui.label("Appearance", .Label)
		if ui.segmented(&theme_i, {"Auto", "Light", "Dark"}, w = ui.FILL) do ui.ctx.theme_mode = ui.Theme_Mode(theme_i)
		ui.space(4)
		if ui.row(h = 24, gap = 8) {
			for c, i in ACCENTS {
				if swatch(c if c.a > 0 else ui.ctx.theme.accent if i == accent_i else ui.rgb(0x6E7DFF), i == accent_i) {
					accent_i = i
					ui.ctx.accent = c
				}
			}
		}
	}

	if ui.panel(.Top, 56, pad = 12) {
		ui.window_drag_region()
		if ui.row() {
			ui.title(fmt.tprint(page))
			ui.spacer()
			ui.text_box(&search, "Search components…", w = 240, icon = .Search)
			ui.icon_button(.Bell, "Notifications")
			if ui.menu("", .More) {
				ui.menu_item("Preferences", "⌘,", .Settings)
				ui.menu_item("Keyboard shortcuts", "⌘/", .Code)
				ui.menu_separator()
				ui.menu_item("Sign out", icon = .Logout, danger = true)
			}
			if ui.button("New project", .Plus, .Primary) do show_modal = true
		}
	}

	if ui.scroll(pad = 24, gap = 20) {
		switch page {
		case .Components: components()
		case .Data:       data()
		case .Overlays:   overlays()
		case .Typography: typography()
		}
	}

	if ui.modal(&show_modal, "Create project", 460) {
		ui.paragraph("Projects group your files, settings and collaborators. You can change all of this later.", .Muted)
		ui.label("Name", .Label)
		ui.text_box(&name, "My new project")
		ui.label("Template", .Label)
		ui.dropdown(&size_i, {"Blank", "Dashboard", "Chat app", "Text editor"}, w = ui.FILL)
		ui.checkbox("Make it private", &agree)
		ui.space(4)
		if ui.row() {
			ui.spacer()
			if ui.button("Cancel", style = .Ghost) do show_modal = false
			if ui.button("Create", style = .Primary) {
				show_modal = false
				ui.push_toast(fmt.tprintf("Project “%s” created", strings.to_string(name) if strings.builder_len(name) > 0 else "Untitled"), .Success)
			}
		}
	}
}

brand :: proc() {
	if ui.row(h = 34, gap = 10) {
		r := ui.place({26, 26})
		ui.draw_box(r, ui.ctx.theme.accent, 7, 0, {}, ui.darken(ui.ctx.theme.accent, 0.25))
		ui.draw_icon(.Zap, ui.inset(r, 5), {255, 255, 255, 255}, 2.2)
		ui.label("Frost", .Heading)
		ui.badge("v0.1")
	}
}

swatch :: proc(c: ui.Color, selected: bool, loc := #caller_location) -> bool {
	id := ui.make_id(loc)
	r := ui.place({22, 22})
	res := ui.interact(id, r)
	h := ui.anim(id, 0, 1 if res.hovered || selected else 0)
	if selected do ui.draw_ring({r.x + 11, r.y + 11}, 11, 2, c)
	ui.draw_circle({r.x + 11, r.y + 11}, 7 + h, c)
	return res.pressed
}

components :: proc() {
	if ui.grid(2) {
		if ui.card() {
			ui.heading("Buttons")
			ui.muted("Five styles, with icons, keyboard focus and press states.")
			if ui.row() {
				ui.button("Primary", style = .Primary)
				ui.button("Default")
				ui.button("Ghost", style = .Ghost)
				ui.button("Subtle", style = .Subtle)
				ui.button("Delete", .Trash, .Danger)
			}
			if ui.row() {
				ui.button("Download", .Download)
				ui.button("Disabled", disabled = true)
				ui.icon_button(.Pencil, "Edit")
				ui.icon_button(.Copy, "Duplicate")
				ui.icon_button(.Star, "Favorite", .Default)
				ui.link("Learn more")
			}
		}
		if ui.card() {
			ui.heading("Selection")
			ui.muted("Checkboxes, radio buttons and switches.")
			if ui.row(h = ui.AUTO, gap = 40) {
				if ui.column(w = 170, gap = 6) {
					ui.checkbox("I agree to the terms", &agree)
					ui.checkbox("Send me the newsletter", &newsletter)
					ui.toggle("Wi-Fi", &wifi)
					ui.toggle("Bluetooth", &bluetooth)
				}
				if ui.column(gap = 6) {
					ui.radio("Hobby", &plan, 0)
					ui.radio("Pro", &plan, 1)
					ui.radio("Enterprise", &plan, 2)
				}
			}
		}
		if ui.card() {
			ui.heading("Inputs")
			ui.text_box(&name, "Your name", icon = .User)
			ui.text_box(&password, "Password", icon = .Lock, password = true)
			ui.text_area(&notes, "Notes… (wraps and grows as you type)", min_h = 64, max_h = 140)
			if ui.row() {
				ui.dropdown(&size_i, {"Small", "Medium", "Large", "Extra large"}, w = 160)
				ui.spacer()
				ui.kbd("⌘")
				ui.kbd("K")
			}
		}
		if ui.card() {
			ui.heading("Sliders & progress")
			ui.slider("Volume", &volume, 0, 1, format = "%.2f")
			ui.slider_int("Quality", &quality, 0, 100)
			ui.progress(volume)
			ui.progress(f32(quality) / 100, color = ui.ctx.theme.success)
			if ui.row(h = 24) {
				ui.spinner()
				ui.text("Syncing 1,204 files…", kind = .Muted)
				ui.spacer()
				ui.progress(-1, w = 120)
			}
		}
		if ui.card() {
			ui.heading("Tabs")
			ui.tabs(&tab_a, {"Overview", "Activity", "Settings", "Members"})
			ui.segmented(&tab_b, {"Day", "Week", "Month", "Year"})
			ui.tabs(&tab_c, {"All", "Unread", "Mentions"}, .Pills)
		}
		if ui.card() {
			ui.heading("Badges & avatars")
			if ui.row(gap = 6) {
				ui.badge("Default")
				ui.badge("Success", ui.ctx.theme.success)
				ui.badge("Warning", ui.ctx.theme.warning)
				ui.badge("Error", ui.ctx.theme.danger)
				ui.badge("12", solid = true)
			}
			if ui.row(h = 40, gap = 10) {
				ui.avatar("Ada Lovelace", 36, online = 1)
				ui.avatar("Grace Hopper", 36, online = 0)
				ui.avatar("Alan Turing", 36)
				ui.avatar("Linus Torvalds", 36)
				ui.avatar("Margaret Hamilton", 36, online = 1)
			}
		}
	}
}

Order :: struct { id: int, customer: string, status: int, amount: f32, date: string }
ORDERS := []Order{
	{1042, "Acme Corp", 0, 1240.00, "Nov 11"},
	{1041, "Globex", 1, 89.50, "Nov 11"},
	{1040, "Initech", 0, 3210.75, "Nov 10"},
	{1039, "Umbrella", 2, 640.00, "Nov 10"},
	{1038, "Hooli", 0, 120.00, "Nov 9"},
	{1037, "Soylent", 1, 980.20, "Nov 9"},
	{1036, "Stark Industries", 0, 15400.00, "Nov 8"},
	{1035, "Wayne Enterprises", 0, 7200.00, "Nov 8"},
}
STATUS := []string{"Paid", "Pending", "Refunded"}
ORDER_COLS := []ui.Table_Column{{"Order", 90, .Start}, {"Customer", 0, .Start}, {"Status", 140, .Start}, {"Date", 100, .Start}, {"Amount", 120, .End}}

data :: proc() {
	t := &ui.ctx.theme
	if ui.grid(3) {
		names  := [3]string{"Revenue", "Active users", "Churn"}
		values := [3]string{"$48.2k", "2,841", "1.9%"}
		deltas := [3]f32{12.4, 4.1, -0.6}
		for k in 0..<3 {
			if ui.card() {
				spark := []f32{4, 6, 5, 8, 7, 9, 12, 11, 14} if k != 2 else []f32{9, 8, 8, 7, 7, 6, 5, 5, 4}
				ui.metric(names[k], values[k], deltas[k], spark)
			}
		}
	}
	if ui.card() {
		if ui.row() {
			ui.heading("Traffic")
			ui.spacer()
			ui.legend({"Visitors", "Signups"})
		}
		days := []string{"Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"}
		ui.line_chart({
			{name = "Visitors", values = {120, 180, 150, 220, 260, 210, 300, 280, 340, 320, 390, 420}},
			{name = "Signups", values = {40, 60, 45, 80, 70, 95, 110, 90, 130, 120, 150, 170}},
		}, days, h = 240)
	}
	if ui.grid(2) {
		if ui.card() {
			ui.heading("Sales by month")
			ui.bar_chart({12, 18, 15, 22, 28, 24, 31, 27}, {"Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"}, h = 200)
		}
		if ui.card() {
			ui.heading("Plans")
			if ui.row(h = ui.AUTO, gap = 24) {
				ui.donut({52, 31, 17}, {"Pro", "Hobby", "Enterprise"}, center_title = "2,841", center_sub = "customers")
				if ui.column(gap = 10) {
					ui.space(30)
					ui.legend({"Pro"}, {t.series[0]})
					ui.legend({"Hobby"}, {t.series[1]})
					ui.legend({"Enterprise"}, {t.series[2]})
				}
			}
		}
	}
	if ui.card(pad = 0, h = 360) {
		if ui.table(ORDER_COLS, &sort_col, &sort_desc) {
			first, last := ui.table_rows(len(ORDERS) * 4)
			for i in first..<last {
				o := ORDERS[i % len(ORDERS)]
				if ui.table_row(sel_row == i) do sel_row = i
				ui.cell(fmt.tprintf("#%d", o.id - i / len(ORDERS) * 10), kind = .Muted)
				ui.cell(o.customer)
				ui.cell_badge(STATUS[o.status], []ui.Color{t.success, t.warning, t.text_faint}[o.status])
				ui.cell(o.date, kind = .Muted)
				ui.cell(fmt.tprintf("$%.2f", o.amount))
			}
		}
	}
}

overlays :: proc() {
	if ui.grid(2) {
		if ui.card() {
			ui.heading("Dialogs & toasts")
			ui.muted("Modal dialogs dim the window and trap input. Toasts stack in the corner.")
			if ui.row() {
				if ui.button("Open dialog", .Layers, .Primary) do show_modal = true
				if ui.button("Success") do ui.push_toast("Changes saved", .Success)
				if ui.button("Warning") do ui.push_toast("Storage is almost full", .Warning)
				if ui.button("Error") do ui.push_toast("Could not reach the server. Retrying in 30 seconds.", .Error)
			}
		}
		if ui.card() {
			ui.heading("Menus")
			ui.muted("Dropdown menus, selects, and right-click context menus.")
			if ui.row() {
				if ui.menu("Edit", .Pencil, .Default) {
					ui.menu_item("Undo", "⌘Z")
					ui.menu_item("Redo", "⇧⌘Z")
					ui.menu_separator()
					ui.menu_item("Cut", "⌘X", .Close)
					ui.menu_item("Copy", "⌘C", .Copy)
					ui.menu_item("Paste", "⌘V", .Download)
				}
				ui.dropdown(&size_i, {"Small", "Medium", "Large"}, w = 140)
			}
			r := ui.place({0, 64}, ui.FILL)
			ui.interact(ui.make_id(#location()), r)
			ui.draw_box(r, ui.alpha(ui.ctx.theme.accent, 0.06), 8, 1, ui.alpha(ui.ctx.theme.accent, 0.4))
			ui.draw_text_in(r, "Right-click me", ui.text_style(.Body), ui.ctx.theme.text_muted, .Center)
			if ui.context_menu() {
				ui.menu_item("Rename", icon = .Pencil)
				ui.menu_item("Duplicate", icon = .Copy)
				ui.menu_separator()
				ui.menu_item("Delete", icon = .Trash, danger = true)
			}
		}
		if ui.card() {
			ui.heading("Tooltips")
			ui.muted("Hover any icon button for a moment.")
			if ui.row() {
				ui.icon_button(.Pencil, "Edit text")
				ui.icon_button(.Image, "Insert image")
				ui.icon_button(.Code, "Code block")
				ui.icon_button(.Globe, "Insert link")
				ui.icon_button(.Smile, "Emoji")
			}
		}
		if ui.card() {
			ui.heading("Collapsible")
			if ui.collapsing("Advanced settings", false) {
				ui.toggle("Hardware acceleration", &wifi)
				ui.toggle("Experimental features", &bluetooth)
			}
			if ui.collapsing("About") {
				ui.paragraph("Frost is an immediate mode UI toolkit built on glass and OpenGL.", .Muted)
			}
		}
	}
}

typography :: proc() {
	if ui.card(pad = 28) {
		ui.label("Display text", .Display)
		ui.label("A title for a page", .Title)
		ui.label("Section heading", .Heading)
		ui.paragraph("Body text is 13 points, the macOS system size. Line height is 1.4 times the size, and text is positioned with a third of a pixel precision so spacing stays even at any scale. Long paragraphs wrap at word boundaries and only the visible lines are drawn.")
		ui.paragraph("Muted text is for secondary information like descriptions and timestamps.", .Muted)
		ui.label("SMALL LABEL", .Label)
		ui.label("func main() { fmt.println(\"monospace\") }", .Mono)
		ui.label("Unicode: café, naïve, Ελληνικά, Кирилица, → ⌘ ⇧ ⌥ ✓", .Body)
	}
}
