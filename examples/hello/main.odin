package hello

import ui "../../frost"
import "core:strings"

name:  strings.Builder
count: int
dark:  bool

main :: proc() {
	ui.run("Hello", frame, 440, 320)
}

frame :: proc() {
	if ui.column(w = ui.FILL, pad = 24, gap = 12) {
		ui.title("Hello, frost")
		ui.text_box(&name, "What's your name?")
		if ui.row() {
			if ui.button("Click me", style = .Primary) do count += 1
			ui.text("Clicked", count, "times", kind = .Muted)
		}
		if ui.toggle("Dark mode", &dark) do ui.ctx.theme_mode = .Dark if dark else .Light
		if strings.builder_len(name) > 0 do ui.text("Nice to meet you,", strings.to_string(name))
	}
}
