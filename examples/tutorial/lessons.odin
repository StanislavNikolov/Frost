package tutorial

/*
The lessons. Everything between a `//> name` line and the next `//<` line is
shown in the tutorial's code pane, so the code you read there is the code
that is running next to it.
*/

import ui "../../frost"
import "core:fmt"
import "core:math"
import "core:strings"

/*
//> program
package hello

import ui "frost"

main :: proc() {
	ui.run("Hello", frame)
}
//<
*/

//> hello
clicks: int

frame :: proc() {
	ui.heading("Hello, frost")
	if ui.button("Click me", style = .Primary) {
		clicks += 1
	}
	ui.text("Clicked", clicks, "times")
}
//<

//> layout
columns := 3

layout :: proc() {
	if ui.row() {
		ui.button("Back", .Arrow_Left)
		ui.spacer() // takes the free space
		ui.button("Skip", style = .Ghost)
		ui.button("Next", style = .Primary)
	}

	ui.slider_int("Columns", &columns, 1, 4)

	if ui.grid(columns) {
		for i in 1..=6 {
			if ui.card(pad = 12) {
				ui.text("Card", i)
			}
		}
	}
}
//<

//> state
SIZES := []string{"Small", "Medium", "Large"}

size     := 1
shots    := 2
oat_milk := true
to_go:   bool

order :: proc() {
	ui.segmented(&size, SIZES)
	ui.slider_int("Espresso shots", &shots, 1, 4)
	ui.checkbox("Oat milk", &oat_milk)
	ui.toggle("To go", &to_go)
	ui.separator()

	price := 2.5 + 0.5 * f32(size) + 0.8 * f32(shots - 1)
	if oat_milk do price += 0.6
	ui.text(SIZES[size], "coffee with", shots, "shots")
	ui.label(fmt.tprintf("$%.2f", price), .Heading)

	if ui.button("Reset") {
		size, shots, oat_milk, to_go = 1, 2, true, false
	}
}
//<

//> text
name, about: strings.Builder

profile :: proc() {
	ui.label("Name", .Label)
	flags := ui.text_box(&name, "Ada Lovelace", icon = .User)
	if .Submitted in flags { // Enter was pressed
		ui.push_toast("Saved", .Success)
	}

	ui.label("About", .Label)
	ui.text_area(&about, "A few words…", min_h = 72)

	left := 80 - strings.rune_count(strings.to_string(about))
	ui.text(left, "characters left", kind = .Muted)

	if strings.builder_len(name) > 0 {
		ui.text("Hello,", strings.to_string(name))
	}
}
//<

//> lists
Todo :: struct { key: int, text: string, done: bool }

todos:    [dynamic]Todo
draft:    strings.Builder
next_key: int

add_todo :: proc(text: string) {
	next_key += 1
	append(&todos, Todo{next_key, strings.clone(text), false})
}

todo_list :: proc() {
	added := ui.text_box(&draft, "Add a task, then press Enter")
	if .Submitted in added && strings.builder_len(draft) > 0 {
		add_todo(strings.to_string(draft))
		strings.builder_reset(&draft)
	}

	remove := -1
	for &t, i in todos {
		ui.scope(t.key) // identity follows the item
		if ui.row() {
			ui.checkbox(t.text, &t.done)
			ui.spacer()
			if ui.icon_button(.Trash, "Remove") do remove = i
		}
	}
	if remove >= 0 do ordered_remove(&todos, remove)
}
//<

//> containers
tab: int

containers :: proc() {
	ui.tabs(&tab, {"Scrolling", "Collapsing"})

	switch tab {
	case 0:
		if ui.scroll(h = 170) {
			for i in 1..=40 {
				ui.text("Row", i)
			}
		}
	case 1:
		if ui.collapsing("Shipping") {
			ui.muted("Arrives in two to four days.")
		}
		if ui.collapsing("Returns", default_open = false) {
			ui.muted("Free within 30 days.")
		}
	}
}
//<

//> overlays
confirm: bool
fruit:   int

overlays :: proc() {
	if ui.row() {
		if ui.menu("File", .File, .Default) {
			if ui.menu_item("New", "⌘N", .Plus) {
				ui.push_toast("New file")
			}
			ui.menu_item("Open…", "⌘O", .Folder)
			ui.menu_separator()
			if ui.menu_item("Delete", icon = .Trash, danger = true) {
				confirm = true
			}
		}
		ui.dropdown(&fruit, {"Apple", "Pear", "Plum"}, w = 130)
		ui.icon_button(.Info, "The tooltip is an argument")
	}

	if ui.modal(&confirm, "Delete the file?", 360) {
		ui.paragraph("This cannot be undone.", .Muted)
		if ui.row() {
			ui.spacer()
			if ui.button("Cancel", style = .Ghost) {
				confirm = false
			}
			if ui.button("Delete", style = .Danger) {
				confirm = false
				ui.push_toast("Deleted", .Success)
			}
		}
	}
}
//<

//> data
MONTHS := []string{"Jan", "Feb", "Mar", "Apr", "May", "Jun"}
sales  := [6]f32{12, 18, 15, 22, 28, 24}
month  := 3

COLUMNS := []ui.Table_Column{
	{"Month", 0, .Start},
	{"Sales", 90, .End},
}

data :: proc() {
	ui.bar_chart(sales[:], MONTHS, h = 120, highlight = month)
	ui.slider(MONTHS[month], &sales[month], 0, 40, format = "%.0f")

	if ui.card(pad = 0, h = 190) {
		if ui.table(COLUMNS) {
			first, last := ui.table_rows(len(sales))
			for i in first..<last {
				if ui.table_row(month == i) do month = i
				ui.cell(MONTHS[i])
				ui.cell(fmt.tprintf("%.0f", sales[i]))
			}
		}
	}
}
//<

//> theme
ACCENT_NAMES := []string{"Indigo", "Green", "Orange", "Pink"}
ACCENTS := []ui.Color{
	{}, // zero means the theme's own accent
	ui.rgb(0x10B981), ui.rgb(0xF97316), ui.rgb(0xEC4899),
}
accent: int

theme :: proc() {
	if ui.segmented(&theme_mode, {"System", "Light", "Dark"}) {
		ui.ctx.theme_mode = ui.Theme_Mode(theme_mode)
	}
	if ui.segmented(&accent, ACCENT_NAMES) {
		ui.ctx.accent = ACCENTS[accent]
	}

	t := ui.ctx.theme // the colors in use right now
	if ui.row(gap = 6) {
		ui.badge("accent", t.accent)
		ui.badge("success", t.success)
		ui.badge("warning", t.warning)
		ui.badge("danger", t.danger)
	}
	ui.progress(0.6)
	ui.button("Primary", style = .Primary)
}
//<

//> custom
rating := 3

stars :: proc(value: ^int, loc := #caller_location) {
	t := ui.ctx.theme
	if ui.row(h = 30, gap = 2) {
		for i in 1..=5 {
			id  := ui.make_id(loc)       // who am I
			r   := ui.place({30, 30})    // where am I
			res := ui.interact(id, r)    // what did the mouse do
			if res.clicked do value^ = i

			grow  := ui.anim(id, 0, 1 if res.hovered else 0)
			color := t.warning if i <= value^ else t.text_faint
			ui.draw_icon(.Star, ui.inset(r, 5 - 2 * grow), color)
		}
	}
}

custom :: proc() {
	stars(&rating)
	ui.text("You rated it", rating, "out of 5")
}
//<

//> time
runs: int
wide: bool

timing :: proc() {
	runs += 1
	ui.text("This proc has run", runs, "times")

	ui.toggle("Wide", &wide)
	id := ui.make_id(#location())
	w  := ui.anim(id, 0, 1 if wide else 0.25, speed = 8)
	r  := ui.place({0, 12}, ui.FILL)
	ui.draw_rect(r, ui.ctx.theme.track, 6)
	ui.draw_rect({r.x, r.y, r.w * w, r.h}, ui.ctx.theme.accent, 6)

	// Nothing here changes by itself, so ask for a frame
	// when the next whole second starts.
	now := ui.ctx.time
	ui.text(int(now), "seconds since launch")
	ui.wake_after(1 - math.mod(now, 1))
}
//<

shell :: proc() {
	ui.paragraph("You are looking at it. The code on the left is this tutorial's own frame proc: the lesson list is a panel on the left, the bar with the title is a panel on top, and everything else is one scroll area.")
	ui.paragraph("Panels dock to an edge of the window and take their space from what is left; whatever is declared after them fills the rest.", .Muted)
}
