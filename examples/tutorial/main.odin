package tutorial

/*
A tutorial for frost, written in frost. Each lesson shows a piece of real
code from lessons.odin next to the live result of running it.
*/

import ui "../../frost"
import "core:fmt"
import "core:slice"
import "core:strings"

Lesson :: struct {
	name:    string,   // in the sidebar
	title:   string,
	regions: []string, // `//> name` blocks to show as code
	demo:    proc(),
	intro:   []string,
	try:     []string,
}

LESSONS := []Lesson{
	{
		"Hello", "One proc is the whole UI", {"program", "hello"}, frame_demo,
		{
			"A frost app is one procedure that describes the whole window. frost calls it whenever something happened: a click, a key, a resize, an animation step. There are no widget objects to create, keep in sync or destroy, and no callbacks.",
			"A widget is a call. The call draws the widget and returns what the user did with it, so handling a click is an if.",
		},
		{
			"Click the button. The count lives in an ordinary variable; frost never sees it.",
			"Press Tab until the button has a focus ring, then press Space or Enter.",
		},
	},
	{
		"Layout", "Rows, columns and grids", {"layout"}, layout,
		{
			"Widgets are placed in the order you declare them. A container is an if with a body: what you declare inside goes inside. A column stacks downwards, a row goes left to right, a grid wraps after a number of columns.",
			"Sizes are AUTO (fit the content) or FILL (take what is left) unless you give a number. A spacer in a row eats the free space, which is how things get pushed to the right.",
		},
		{
			"Drag the slider: the grid is rebuilt with a different column count each frame.",
			"Resize the window. Nothing in the code reacts to it; the layout is simply computed again.",
		},
	},
	{
		"State", "Your variables are the state", {"state"}, order,
		{
			"Input widgets take a pointer to your variable, show its value, and write to it when the user changes something. There is no second copy inside the toolkit and nothing to keep in sync.",
			"Anything derived, like the price here, is computed right in the frame proc from the current values.",
		},
		{
			"Change any control and watch the summary follow in the same frame.",
			"Reset assigns to the variables. The controls show the new values because they read them every frame.",
		},
	},
	{
		"Text", "Text input", {"text"}, profile,
		{
			"Text fields edit a strings.Builder that you own. text_box is a single line, text_area wraps and grows. Both return flags: Changed when the text was edited this frame, Submitted when Enter was pressed.",
			"Selection, word and line movement, the clipboard, undo and redo are built in.",
		},
		{
			"Type a name and press Enter to see the Submitted flag fire.",
			"In the text area try double click, triple click, ⌥ and ⌘ with the arrow keys, and ⌘Z.",
		},
	},
	{
		"Lists", "Loops and identity", {"lists"}, todo_list,
		{
			"A list is a for loop. Call the same widgets once per item and frost tells them apart on its own, so there are no IDs to invent.",
			"By default a widget is identified by where it is called and how many times that call has run in its container. When items can be removed or reordered, ui.scope(key) ties the identity to the item instead of its position, so hover, focus and animations stay with the right row.",
		},
		{
			"Add a few tasks with Enter, tick some, then remove one from the middle.",
			"Collect the change during the loop and apply it after, as the remove index does here.",
		},
	},
	{
		"Containers", "Tabs, scrolling and collapsing", {"containers"}, containers,
		{
			"Containers that hide things are still just ifs. tabs writes the selected index to your variable and you switch on it. collapsing returns whether it is open. scroll clips its content and adds an overlay scrollbar.",
			"What is not declared this frame does not exist: the hidden tab costs nothing.",
		},
		{
			"Scroll the list with the wheel or drag the scrollbar.",
			"Switch tabs and back: the scroll position is still there. frost keeps a little state per widget, for a few minutes after it was last shown.",
		},
	},
	{
		"Overlays", "Menus, dialogs and toasts", {"overlays"}, overlays,
		{
			"Popups are declared in place, inside the if of the thing that opens them, and frost draws them in a layer above everything else. A menu item returns true when it is chosen.",
			"A modal is open while your bool is true. A toast is a single call from wherever something happened.",
		},
		{
			"Open the File menu and choose New.",
			"Choose Delete to open the dialog. Click outside it or press Escape to dismiss it.",
			"Hover the info button for a moment.",
		},
	},
	{
		"Data", "Charts and tables", {"data"}, data,
		{
			"Charts take slices of your numbers. There is no data binding: change the numbers and the next frame draws the new chart.",
			"A table declares only the rows that are visible. table_rows returns that range, so a table of a hundred thousand rows costs the same as one of twenty.",
		},
		{
			"Click a row to select a month, then drag the slider to change its value.",
			"Hover the bars.",
		},
	},
	{
		"Theme", "Themes and color", {"theme"}, theme,
		{
			"A theme is one struct of colors and metrics. frost follows the system's light or dark setting unless you set theme_mode, and every widget reads its colors from ui.ctx.theme.",
			"Use those colors in your own drawing and it follows the theme too.",
		},
		{
			"Switch between Light and Dark.",
			"Pick another accent color and look around the rest of the window.",
		},
	},
	{
		"Custom widgets", "Your own widget", {"custom"}, custom,
		{
			"A widget is a proc that does four things: makes an ID, reserves a rectangle in the layout, asks what the mouse did there, and draws. The built in widgets are written the same way, with the same public procs.",
			"Taking loc := #caller_location is what lets callers use your widget without passing an ID.",
		},
		{
			"Hover the stars: anim eases a value towards its target and keeps frames coming until it gets there.",
			"Click one to set the rating.",
		},
	},
	{
		"Time", "Frames, animation and timers", {"time"}, timing,
		{
			"A frame runs when there is input, while an animation is moving, or when a timer you set is due. Otherwise nothing runs and the app uses no CPU.",
			"So code that depends on the clock has to say when it wants to run next, with wake_after.",
		},
		{
			"Keep the mouse still: the counter ticks once a second, for the clock.",
			"Move the mouse or flip the toggle and watch how many frames that takes.",
		},
	},
	{
		"A whole app", "Putting it together", {"shell"}, shell,
		{
			"An app is a few docked panels and a content area. This is the frame proc of the tutorial you are using.",
		},
		{
			"Open examples/tutorial/lessons.odin, change a lesson and rebuild.",
			"Read examples/gallery for every widget, and examples/chat, dashboard and editor for larger apps.",
		},
	},
}

current:    int
theme_mode: int
regions:    map[string][]string

main :: proc() {
	load_regions(#load("lessons.odin", string))
	load_regions(#load("main.odin", string))
	for s in ([]string{"Read the tutorial", "Build something small", "Show a friend"}) do add_todo(s)
	todos[0].done = true
	ui.run("frost tutorial", app, 1280, 840, unified_titlebar = true)
}

// The first lesson's code is called frame, like in a real app; this app's
// own frame proc is `app`.
frame_demo :: proc() { frame() }

//> shell
app :: proc() {
	if ui.panel(.Left, 232) {
		if ui.row(h = 22) do ui.window_drag_region()
		ui.label("frost tutorial", .Heading)
		ui.space(8)
		for l, i in LESSONS {
			label := fmt.tprintf("%d   %s", i + 1, l.name)
			if ui.nav_item(label, selected = current == i) {
				current = i
			}
		}
	}

	if ui.panel(.Top, 56, pad = 12) {
		ui.window_drag_region()
		if ui.row() {
			ui.title(LESSONS[current].title)
			ui.spacer()
			ui.text(current + 1, "of", len(LESSONS), kind = .Muted)
			if ui.button("Back", .Arrow_Left, disabled = current == 0) {
				current -= 1
			}
			last := current == len(LESSONS) - 1
			if ui.button("Next", style = .Primary, disabled = last) {
				current += 1
			}
		}
	}

	if ui.scroll(pad = 24, gap = 18) {
		ui.scope(current) // each lesson keeps its own widget state
		lesson(LESSONS[current])
	}
}
//<

lesson :: proc(l: Lesson) {
	if ui.column(w = ui.FILL, gap = 8) {
		for p, i in l.intro do ui.paragraph(p, .Body if i == 0 else .Muted)
	}
	// The code gets the wider share: its lines do not wrap.
	code_w := (ui.remaining().w - 18) * 0.58
	if ui.row(h = ui.AUTO, gap = 18) {
		if ui.card(w = code_w) {
			ui.label("CODE", .Label, ui.ctx.theme.text_faint)
			for name, i in l.regions {
				if i > 0 do ui.separator(6)
				code_view(regions[name])
			}
		}
		if ui.card() {
			ui.label("RESULT", .Label, ui.ctx.theme.text_faint)
			l.demo()
		}
	}
	if ui.card() {
		ui.heading("Try it")
		for s, i in l.try {
			if ui.row(h = ui.AUTO, gap = 10) {
				ui.badge(fmt.tprint(i + 1))
				ui.paragraph(s)
			}
		}
	}
}

// ---------------------------------------------------------------------------
// The code pane

LINE_H :: 19
CODE   :: ui.Text_Style{size = 12, font = .Mono}

// Collects the lines between `//> name` and `//<` markers.
load_regions :: proc(source: string) {
	lines := strings.split_lines(source)
	name := ""
	start := 0
	for line, i in lines {
		trimmed := strings.trim_space(line)
		switch {
		case name == "" && strings.has_prefix(trimmed, "//> "):
			name = trimmed[4:]
			start = i + 1
		case name != "" && trimmed == "//<":
			block := make([dynamic]string)
			for l in lines[start:i] {
				s, _ := strings.replace_all(l, "\t", "    ")
				append(&block, s)
			}
			regions[name] = block[:]
			name = ""
		}
	}
}

spans: [dynamic]Span

code_view :: proc(lines: []string) {
	colors := palette_colors()
	r := ui.place({0, f32(len(lines)) * LINE_H}, ui.FILL)
	ui.push_clip(r)
	state: u8
	for line, i in lines {
		clear(&spans)
		state = highlight(line, state, &spans)
		y := r.y + f32(i) * LINE_H
		for sp in spans {
			x := ui.text_x_of(line, CODE, sp.start)
			ui.draw_text_in({r.x + x, y, 4000, LINE_H}, line[sp.start:sp.end], CODE, colors[sp.tok])
		}
	}
	ui.pop_clip()
}

// Syntax highlighting for Odin, the same as examples/editor.

Tok  :: enum u8 { Text, Keyword, Type, String, Number, Comment, Function, Directive, Punct }
Span :: struct { start, end: int, tok: Tok }

palette_colors :: proc() -> [Tok]ui.Color {
	if ui.ctx.theme.dark {
		return {
			.Text = ui.rgb(0xD4D6DD), .Keyword = ui.rgb(0xC792EA), .Type = ui.rgb(0xF2C97D), .String = ui.rgb(0xA5D6A7),
			.Number = ui.rgb(0xF6A878), .Comment = ui.rgb(0x6B7180), .Function = ui.rgb(0x82AAFF), .Directive = ui.rgb(0x6FD3E3), .Punct = ui.rgb(0x8F95A3),
		}
	}
	return {
		.Text = ui.rgb(0x2E3138), .Keyword = ui.rgb(0x8F3FD6), .Type = ui.rgb(0xA35F00), .String = ui.rgb(0x2E8B47),
		.Number = ui.rgb(0xC2541B), .Comment = ui.rgb(0x9A9FAA), .Function = ui.rgb(0x2F62D8), .Directive = ui.rgb(0x0B8296), .Punct = ui.rgb(0x6B7280),
	}
}

KEYWORDS := []string{
	"package", "import", "proc", "struct", "enum", "union", "bit_set", "map", "dynamic", "distinct", "using",
	"if", "else", "when", "for", "in", "not_in", "switch", "case", "break", "continue", "fallthrough",
	"return", "defer", "do", "or_else", "or_return", "cast", "transmute", "auto_cast", "context", "nil",
	"true", "false",
}
TYPES := []string{"int", "uint", "u8", "u32", "u64", "i32", "i64", "f32", "f64", "bool", "string", "rune", "rawptr", "any"}

highlight :: proc(line: string, state: u8, out: ^[dynamic]Span) -> u8 {
	push :: proc(out: ^[dynamic]Span, a, b: int, tok: Tok) { if b > a do append(out, Span{a, b, tok}) }
	is_ident :: proc(c: u8) -> bool {
		return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c >= 0x80
	}
	i, n := 0, len(line)
	for i < n {
		c := line[i]
		switch {
		case c == ' ':
			i += 1
		case c == '/' && i + 1 < n && line[i+1] == '/':
			push(out, i, n, .Comment)
			return 0
		case c == '"' || c == '\'':
			j := i + 1
			for j < n && line[j] != c { if line[j] == '\\' do j += 1; j += 1 }
			push(out, i, min(j + 1, n), .String)
			i = min(j + 1, n)
		case c >= '0' && c <= '9':
			j := i
			for j < n && (is_ident(line[j]) || line[j] == '.') do j += 1
			push(out, i, j, .Number)
			i = j
		case c == '#' || c == '@':
			j := i + 1
			for j < n && is_ident(line[j]) do j += 1
			push(out, i, j, .Directive)
			i = j
		case is_ident(c):
			j := i
			for j < n && is_ident(line[j]) do j += 1
			w := line[i:j]
			k := j
			for k < n && line[k] == ' ' do k += 1
			tok := Tok.Text
			switch {
			case slice.contains(KEYWORDS, w):                     tok = .Keyword
			case slice.contains(TYPES, w):                        tok = .Type
			case k < n && line[k] == '(':                         tok = .Function
			case k + 1 < n && line[k] == ':' && line[k+1] == ':': tok = .Function
			case w[0] >= 'A' && w[0] <= 'Z':                      tok = .Type
			}
			push(out, i, j, tok)
			i = j
		case:
			j := i + 1
			for j < n && !is_ident(line[j]) && line[j] != ' ' && line[j] != '"' && line[j] != '\'' && line[j] != '#' && line[j] != '@' && line[j] != '/' do j += 1
			push(out, i, j, .Punct)
			i = j
		}
	}
	return state
}
