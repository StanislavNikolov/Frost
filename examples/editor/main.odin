package editor

import ui "../../frost"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:path/filepath"

Node :: struct {
	name, path: string,
	dir, open:  bool,
	loaded:     bool,
	children:   [dynamic]^Node,
}

Doc :: struct {
	path, name:    string,
	text:          strings.Builder,
	lines:         [dynamic]int, // byte offset where each line starts
	states:        [dynamic]u8,  // tokenizer state at the start of each line
	caret, anchor: int,
	scroll:        f32,
	dirty:         bool,
	id:            ui.ID,
	follow:        bool,         // scroll to the caret on the next frame
}

root:      ^Node
files:     [dynamic]string // every file under root, for the palette
docs:      [dynamic]^Doc
active     := -1
sidebar    := true
palette    := false
palette_q: strings.Builder
palette_i  := 0
find_open  := false
find_q:    strings.Builder

LINE_H :: 20
CODE   :: ui.Text_Style{size = 13, font = .Mono}

main :: proc() {
	dir, _ := filepath.abs(os.args[1] if len(os.args) > 1 else ".")
	root = new_node(dir, true)
	root.open = true
	collect_files(dir, 0)
	a, _ := filepath.join({dir, "frost", "frost.odin"})
	b, _ := filepath.join({dir, "examples", "editor", "main.odin"})
	open_doc(a)
	open_doc(b)
	ui.run("Frost Editor", frame, 1300, 840, unified_titlebar = true)
}

frame :: proc() {
	t := &ui.ctx.theme
	if ui.shortcut(.P) || ui.shortcut(.P, {ui.PRIMARY, .Shift}) { palette = true; palette_i = 0; strings.builder_reset(&palette_q) }
	if ui.shortcut(.F) do find_open = true
	if ui.shortcut(.B) do sidebar = !sidebar
	if ui.shortcut(.S) do save(cur_doc())
	if ui.shortcut(.W) && active >= 0 do close_doc(active)

	if sidebar {
		if ui.panel(.Left, 250, pad = 8, gap = 0, resizable = true, min_size = 160) do explorer()
	}
	if ui.panel(.Bottom, 28, pad = 0, bg = t.panel) do status_bar()
	if ui.panel(.Top, 40, pad = 0, bg = t.panel) {
		ui.window_drag_region()
		tab_bar()
	}
	if d := cur_doc(); d != nil {
		editor(d)
	} else if ui.center() {
		ui.draw_icon(.Code, ui.place({48, 48}), t.text_faint, 1.5)
		ui.space(8)
		ui.label("No file open", .Heading)
		ui.label("Pick one in the sidebar or press ⌘P", .Muted)
	}
	palette_ui()
}

cur_doc :: proc() -> ^Doc { return docs[active] if active >= 0 && active < len(docs) else nil }

// ---------------------------------------------------------------------------
// Explorer

new_node :: proc(path: string, dir: bool) -> ^Node {
	n := new(Node)
	n.path = strings.clone(path)
	n.name = strings.clone(filepath.base(path))
	n.dir = dir
	return n
}

skip :: proc(name: string) -> bool {
	return strings.has_prefix(name, ".") || name == "bin" || name == "shots" || strings.has_suffix(name, ".dSYM")
}

load_children :: proc(n: ^Node) {
	n.loaded = true
	infos, err := os.read_all_directory_by_path(n.path, context.temp_allocator)
	if err != nil do return
	for fi in infos {
		if skip(fi.name) do continue
		path, _ := filepath.join({n.path, fi.name}, context.temp_allocator)
		dir := fi.type == .Directory || fi.type == .Symlink && os.is_dir(path)
		append(&n.children, new_node(path, dir))
	}
	slice.sort_by(n.children[:], proc(a, b: ^Node) -> bool {
		if a.dir != b.dir do return a.dir
		return a.name < b.name
	})
}

collect_files :: proc(dir: string, depth: int) {
	if depth > 4 do return
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for fi in infos {
		if skip(fi.name) do continue
		// Join rather than use fullpath, which resolves symlinks (glass/).
		path, _ := filepath.join({dir, fi.name})
		if fi.type == .Directory || fi.type == .Symlink && os.is_dir(path) {
			collect_files(path, depth + 1)
		} else {
			append(&files, path)
		}
	}
}

explorer :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 30) do ui.window_drag_region()
	if ui.row(h = 28, pad = 0) {
		ui.space(6)
		ui.label("EXPLORER", .Label)
		ui.spacer()
		if ui.icon_button(.Search, "Go to file  ⌘P", size = 24) do palette = true
		if ui.icon_button(.Minus, "Collapse all", size = 24) do collapse(root)
	}
	if ui.scroll(gap = 0) {
		if !root.loaded do load_children(root)
		for c in root.children do tree(c, 0)
	}
	_ = t
}

collapse :: proc(n: ^Node) {
	for c in n.children { c.open = false; collapse(c) }
}

tree :: proc(n: ^Node, depth: int) {
	t := &ui.ctx.theme
	ui.scope(n.path)
	d := cur_doc()
	selected := d != nil && d.path == n.path
	if n.dir {
		if ui.tree_item(n.name, .Folder, depth, &n.open, color = t.warning) && !n.loaded do load_children(n)
		if n.open {
			if !n.loaded do load_children(n)
			for c in n.children do tree(c, depth + 1)
		}
	} else {
		if ui.tree_item(n.name, file_icon(n.name), depth, selected = selected, color = file_color(n.name)) do open_doc(n.path)
	}
}

file_icon :: proc(name: string) -> ui.Icon {
	switch filepath.ext(name) {
	case ".odin", ".c", ".h", ".py", ".js", ".ts", ".sh": return .Code
	case ".png", ".jpg", ".svg":                         return .Image
	case ".md", ".txt":                                  return .File
	}
	return .File
}

file_color :: proc(name: string) -> ui.Color {
	t := &ui.ctx.theme
	switch filepath.ext(name) {
	case ".odin": return t.info
	case ".md":   return t.success
	case ".png", ".jpg": return t.series[3]
	}
	return t.text_faint
}

// ---------------------------------------------------------------------------
// Documents

open_doc :: proc(path: string) {
	for d, i in docs do if d.path == path { active = i; return }
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		ui.push_toast(fmt.tprintf("Could not open %s", filepath.base(path)), .Error)
		return
	}
	d := new(Doc)
	d.path = strings.clone(path)
	d.name = strings.clone(filepath.base(path))
	strings.write_bytes(&d.text, data)
	delete(data)
	d.id = ui.ID(len(docs) + 1) * 0x9E3779B97F4A7C15 | 1
	reindex(d)
	append(&docs, d)
	active = len(docs) - 1
	ui.focus(d.id)
}

close_doc :: proc(i: int) {
	ordered_remove(&docs, i)
	if active >= len(docs) do active = len(docs) - 1
	if d := cur_doc(); d != nil do ui.focus(d.id)
}

save :: proc(d: ^Doc) {
	if d == nil do return
	if err := os.write_entire_file(d.path, strings.to_string(d.text)); err != nil {
		ui.push_toast("Save failed", .Error)
		return
	}
	d.dirty = false
	ui.push_toast(fmt.tprintf("Saved %s", d.name), .Success, 1.8)
}

// Line starts and the tokenizer state at each line start, so drawing any
// visible line never needs to look at the lines above it.
reindex :: proc(d: ^Doc) {
	s := strings.to_string(d.text)
	clear(&d.lines)
	clear(&d.states)
	append(&d.lines, 0)
	for c, i in transmute([]u8)s do if c == '\n' do append(&d.lines, i + 1)
	scratch := make([dynamic]Span, 0, 64, context.temp_allocator)
	state: u8
	for i in 0..<len(d.lines) {
		append(&d.states, state)
		clear(&scratch)
		state = highlight(line_text(d, i), state, &scratch)
	}
}

line_text :: proc(d: ^Doc, i: int) -> string {
	s := strings.to_string(d.text)
	a := d.lines[i]
	b := d.lines[i + 1] - 1 if i + 1 < len(d.lines) else len(s)
	return s[a:max(a, b)]
}

line_of :: proc(d: ^Doc, idx: int) -> int {
	i, _ := slice.binary_search(d.lines[:], idx)
	if i < len(d.lines) && d.lines[i] == idx do return i
	return max(i - 1, 0)
}

// ---------------------------------------------------------------------------
// Tabs and status bar

tab_bar :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 40, gap = 0) {
		if !sidebar do ui.space(ui.ctx.titlebar_inset.x)
		tabs: for d, i in docs {
			ui.scope(d.path)
			switch doc_tab(d, i == active) {
			case .None:
			case .Select: active = i
			case .Close:
				close_doc(i)
				break tabs
			}
		}
		ui.spacer()
		if ui.icon_button(.Split, "Toggle sidebar  ⌘B", size = 28) do sidebar = !sidebar
		ui.space(6)
	}
}

Tab_Action :: enum { None, Select, Close }

doc_tab :: proc(d: ^Doc, selected: bool, loc := #caller_location) -> Tab_Action {
	t := &ui.ctx.theme
	st := ui.Text_Style{size = 12.5, weight = .Medium if selected else .Regular}
	w := ui.measure_text(d.name, st) + 64
	r := ui.place({w, 40})
	id := ui.make_id(loc)
	res := ui.interact(id, r)
	if selected {
		ui.draw_rect({r.x, r.y, r.w, r.h + 1}, t.bg)
		ui.draw_rect({r.x, r.y, r.w, 2}, t.accent)
	} else if res.hovered {
		ui.draw_rect(r, t.hover)
	}
	ui.draw_rect({r.x + r.w - 1, r.y + 8, 1, r.h - 16}, t.border)
	ui.draw_icon(file_icon(d.name), {r.x + 12, r.y + 12, 16, 16}, file_color(d.name), 1.8)
	ui.draw_text_in({r.x + 34, r.y, w - 60, r.h}, d.name, st, t.text if selected else t.text_muted)
	cr := ui.Rect{r.x + r.w - 26, r.y + 11, 18, 18}
	cid := ui.make_id(loc, 1)
	cres := ui.interact(cid, cr)
	if cres.hovered do ui.draw_box(cr, t.pressed, 4)
	if d.dirty && !res.hovered && !cres.hovered {
		ui.draw_circle({cr.x + 9, cr.y + 9}, 4, t.text_muted)
	} else if res.hovered || cres.hovered || selected {
		ui.draw_icon(.Close, ui.inset(cr, 3), t.text_muted, 2.2)
	}
	if cres.clicked do return .Close
	if res.pressed do return .Select
	return .None
}

status_bar :: proc() {
	t := &ui.ctx.theme
	d := cur_doc()
	if ui.row(h = 28, gap = 14, pad = 0) {
		ui.space(4)
		item :: proc(icon: ui.Icon, s: string) {
			t := &ui.ctx.theme
			st := ui.text_style(.Small)
			r := ui.place({ui.measure_text(s, st) + (20 if icon != .None else 0), 28})
			x := r.x
			if icon != .None {
				ui.draw_icon(icon, {x, r.y + 7, 14, 14}, t.text_muted, 2)
				x += 20
			}
			ui.draw_text_in({x, r.y, r.w, r.h}, s, st, t.text_muted)
		}
		item(.Split, "main")
		item(.Warning, "0")
		item(.Info, "0")
		ui.spacer()
		if d != nil {
			ln := line_of(d, d.caret)
			col := len(line_text(d, ln)[:d.caret - d.lines[ln]]) + 1
			sel := abs(d.caret - d.anchor)
			item(.None, fmt.tprintf("Ln %d, Col %d%s", ln + 1, col, fmt.tprintf("  (%d selected)", sel) if sel > 0 else ""))
			item(.None, fmt.tprintf("%d lines", len(d.lines)))
			item(.None, "UTF-8")
			item(.None, "Odin" if filepath.ext(d.name) == ".odin" else "Plain text")
		}
		dark := t.dark
		if ui.icon_button(.Sun if dark else .Moon, "Toggle theme", size = 24) do ui.ctx.theme_mode = .Light if dark else .Dark
		ui.space(4)
	}
}

// ---------------------------------------------------------------------------
// The editor itself: a custom widget on top of frost's primitives

editor :: proc(d: ^Doc) {
	t := &ui.ctx.theme
	r := ui.place({0, 0}, ui.FILL, ui.FILL)
	res := ui.interact(d.id, r, true)
	if res.hovered || res.down do ui.set_cursor(.IBeam)

	cw := ui.measure_text("0", CODE)
	digits := len(fmt.tprint(len(d.lines)))
	gutter := f32(max(digits, 3)) * cw + 40
	tx := r.x + gutter
	n := len(d.lines)

	hit :: proc(d: ^Doc, r: ui.Rect, tx: f32, p: [2]f32) -> int {
		ln := clamp(int((p.y - r.y + d.scroll) / LINE_H), 0, len(d.lines) - 1)
		return d.lines[ln] + ui.text_index_at(line_text(d, ln), CODE, p.x - tx)
	}
	if res.pressed {
		h := hit(d, r, tx, ui.ctx.mouse)
		if res.double {
			s := strings.to_string(d.text)
			d.anchor, d.caret = ui.word_left(s, h), ui.word_right(s, h)
		} else {
			d.caret = h
			if .Shift not_in ui.ctx.mods do d.anchor = h
		}
	} else if res.down && ui.ctx.click_count < 2 {
		d.caret = hit(d, r, tx, ui.ctx.mouse)
		d.follow = true
	}

	if res.focused {
		if ui.key_pressed(.tab) {
			insert(d, "\t")
		}
		vertical :: proc(i: int, dir: int, data: rawptr) -> int {
			d := cast(^Doc)data
			ln := line_of(d, i)
			target := clamp(ln + dir, 0, len(d.lines) - 1)
			if target == ln do return 0 if dir < 0 else len(d.text.buf)
			x := ui.text_x_of(line_text(d, ln), CODE, i - d.lines[ln])
			return d.lines[target] + ui.text_index_at(line_text(d, target), CODE, x)
		}
		flags, moved := ui.edit_text(d.id, &d.text, &d.caret, &d.anchor, true, false, vertical, d)
		if .Changed in flags { d.dirty = true; reindex(d) }
		if moved || .Changed in flags do d.follow = true
		if find_open && ui.key_pressed(.escape) do find_open = false
	}

	// wheel and keeping the caret in view
	if ui.contains(r, ui.ctx.mouse) && ui.ctx.scroll_px.y != 0 && ui.ctx.hot_layer == .Base {
		d.scroll -= ui.ctx.scroll_px.y
		d.follow = false
	}
	if d.follow {
		cy := f32(line_of(d, d.caret)) * LINE_H
		if cy < d.scroll do d.scroll = cy
		if cy + LINE_H > d.scroll + r.h - LINE_H do d.scroll = cy + 2 * LINE_H - r.h
		d.follow = false
	}
	d.scroll = clamp(d.scroll, 0, max(f32(n) * LINE_H - r.h * 0.5, 0))

	// paint
	ui.push_clip(r)
	defer ui.pop_clip()
	first := clamp(int(d.scroll / LINE_H), 0, n)
	last := clamp(int((d.scroll + r.h) / LINE_H) + 1, 0, n)
	caret_ln := line_of(d, d.caret)
	lo, hi := min(d.caret, d.anchor), max(d.caret, d.anchor)
	q := strings.to_string(find_q) if find_open else ""
	matches := 0
	colors := palette_colors()
	spans := make([dynamic]Span, 0, 64, context.temp_allocator)
	for i in first..<last {
		y := r.y + f32(i) * LINE_H - d.scroll
		line := line_text(d, i)
		if i == caret_ln && lo == hi do ui.draw_rect({r.x, y, r.w, LINE_H}, ui.alpha(t.text, 0.04 if t.dark else 0.035))
		ui.draw_text_in({r.x, y, gutter - 20, LINE_H}, fmt.tprint(i + 1), CODE, t.text_muted if i == caret_ln else ui.alpha(t.text_faint, 0.8), .End)
		// selection
		a, b := d.lines[i], d.lines[i] + len(line)
		if lo != hi && hi >= a && lo <= b {
			x0 := ui.text_x_of(line, CODE, max(lo, a) - a)
			x1 := ui.text_x_of(line, CODE, min(hi, b) - a) + (cw * 0.6 if hi > b else 0)
			ui.draw_box({tx + x0, y, x1 - x0, LINE_H}, ui.alpha(t.accent, 0.3 if res.focused else 0.15), 3)
		}
		// find matches
		if len(q) > 0 {
			for k := 0; k + len(q) <= len(line); {
				j := strings.index(line[k:], q)
				if j < 0 do break
				x0 := ui.text_x_of(line, CODE, k + j)
				x1 := ui.text_x_of(line, CODE, k + j + len(q))
				ui.draw_box({tx + x0 - 1, y + 1, x1 - x0 + 2, LINE_H - 2}, ui.alpha(t.warning, 0.32), 3, 1, ui.alpha(t.warning, 0.7))
				k += j + len(q)
				matches += 1
			}
		}
		// syntax colored text
		clear(&spans)
		highlight(line, d.states[i], &spans)
		for sp in spans {
			x := ui.text_x_of(line, CODE, sp.start)
			if tx + x > r.x + r.w do break
			ui.draw_text_in({tx + x, y, 4000, LINE_H}, line[sp.start:sp.end], CODE, colors[sp.tok])
		}
		// caret
		if res.focused && i == caret_ln {
			cx := ui.text_x_of(line, CODE, d.caret - a)
			ui.draw_box({tx + cx - 0.5, y + 1, 2, LINE_H - 2}, t.accent)
		}
	}
	ui.draw_rect({r.x + gutter - 12, r.y, 1, r.h}, ui.alpha(t.border, 0.6))

	if find_open do find_bar(d, r)
}

insert :: proc(d: ^Doc, s: string) {
	lo, hi := min(d.caret, d.anchor), max(d.caret, d.anchor)
	buf := strings.to_string(d.text)
	tail := strings.clone(buf[hi:], context.temp_allocator)
	resize(&d.text.buf, lo)
	strings.write_string(&d.text, s)
	strings.write_string(&d.text, tail)
	d.caret = lo + len(s)
	d.anchor = d.caret
	d.dirty = true
	reindex(d)
}

find_bar :: proc(d: ^Doc, r: ui.Rect) {
	t := &ui.ctx.theme
	bar := ui.Rect{r.x + r.w - 400, r.y + 10, 380, 44}
	ui.draw_shadow(bar, 10, 16, ui.alpha(t.shadow, 0.8 if t.dark else 1.4), {0, 4})
	ui.draw_box(bar, t.raised, 10, 1, t.border_strong if t.dark else t.border)
	if ui.at(ui.inset(bar, 7), gap = 6) {
		res := ui.text_box(&find_q, "Find", icon = .Search, autofocus = true, h = 30)
		q := strings.to_string(find_q)
		count := strings.count(strings.to_string(d.text), q) if len(q) > 0 else 0
		ui.label(fmt.tprintf("%d", count) if len(q) > 0 else "", .Small_Muted, w = 34, align = .Center)
		if (.Submitted in res || ui.icon_button(.Chevron_Down, "Next match", size = 28)) && len(q) > 0 {
			s := strings.to_string(d.text)
			from := max(d.caret, d.anchor)
			j := strings.index(s[from:], q)
			if j < 0 { j = strings.index(s, q); from = 0 }
			if j >= 0 { d.anchor = from + j; d.caret = from + j + len(q); d.follow = true }
		}
		if ui.icon_button(.Close, "Close  Esc", size = 28) || ui.key_pressed(.escape) {
			find_open = false
			ui.focus(d.id)
		}
	}
}

// ---------------------------------------------------------------------------
// Command palette

palette_ui :: proc() {
	t := &ui.ctx.theme
	if ui.modal(&palette, "", 620, top = 70, pad = 8) {
		if ui.key_pressed(.arrow_down) do palette_i += 1
		if ui.key_pressed(.arrow_up) do palette_i = max(palette_i - 1, 0)
		res := ui.text_box(&palette_q, "Search files by name…", icon = .Search, autofocus = true, h = 38)
		q := strings.to_lower(strings.to_string(palette_q), context.temp_allocator)
		Hit :: struct { path: string, score: int }
		hits := make([dynamic]Hit, 0, 64, context.temp_allocator)
		for f in files {
			if s, ok := fuzzy(q, strings.to_lower(rel(f), context.temp_allocator)); ok do append(&hits, Hit{f, s})
		}
		slice.sort_by(hits[:], proc(a, b: Hit) -> bool { return a.score > b.score })
		palette_i = clamp(palette_i, 0, max(min(len(hits), 10) - 1, 0))
		if ui.column(gap = 2) do for h, i in hits[:min(len(hits), 10)] {
			ui.scope(h.path)
			if ui.box(.Row, pad = 7, gap = 10, radius = 6, selected = i == palette_i) {
				ui.draw_icon(file_icon(h.path), ui.place({16, 16}), file_color(h.path), 1.8)
				ui.label(filepath.base(h.path))
				ui.label(filepath.dir(rel(h.path)), .Small_Muted)
				ui.spacer()
				if i == palette_i do ui.kbd("↩")
				if ui.box_clicked() { open_doc(h.path); palette = false }
			}
		}
		if len(hits) == 0 do ui.label("No matching files", .Muted)
		if .Submitted in res && len(hits) > 0 {
			open_doc(hits[palette_i].path)
			palette = false
		}
	}
}

rel :: proc(p: string) -> string {
	return strings.trim_prefix(strings.trim_prefix(p, root.path), "/")
}

// Characters of q in order in s; consecutive and word-start matches score higher.
fuzzy :: proc(q, s: string) -> (score: int, ok: bool) {
	if len(q) == 0 do return 0, true
	qi := 0
	prev := -2
	for i in 0..<len(s) {
		if qi < len(q) && s[i] == q[qi] {
			score += 1
			if prev == i - 1 do score += 5
			if i == 0 || s[i-1] == '/' || s[i-1] == '_' || s[i-1] == '.' do score += 8
			prev = i
			qi += 1
		}
	}
	return score - len(s) / 8, qi == len(q)
}

// ---------------------------------------------------------------------------
// Syntax highlighting (Odin, and good enough for C-like files)

Tok :: enum u8 { Text, Keyword, Type, String, Number, Comment, Function, Directive, Punct }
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
	"true", "false", "foreign", "where", "matrix", "size_of", "align_of", "offset_of",
}
TYPES := []string{"int", "uint", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f16", "f32", "f64", "bool", "b32", "string", "cstring", "rune", "rawptr", "any", "byte", "uintptr", "typeid"}

// Splits one line into colored spans. state carries block comments (1) and
// raw strings (2) over line breaks.
highlight :: proc(line: string, state: u8, out: ^[dynamic]Span) -> u8 {
	state := state
	i := 0
	n := len(line)
	push :: proc(out: ^[dynamic]Span, a, b: int, tok: Tok) { if b > a do append(out, Span{a, b, tok}) }
	for i < n {
		if state == 1 {
			j := strings.index(line[i:], "*/")
			if j < 0 { push(out, i, n, .Comment); return 1 }
			push(out, i, i + j + 2, .Comment)
			i += j + 2
			state = 0
			continue
		}
		if state == 2 {
			j := strings.index_byte(line[i:], '`')
			if j < 0 { push(out, i, n, .String); return 2 }
			push(out, i, i + j + 1, .String)
			i += j + 1
			state = 0
			continue
		}
		c := line[i]
		switch {
		case c == ' ' || c == '\t':
			i += 1
		case c == '/' && i + 1 < n && line[i+1] == '/':
			push(out, i, n, .Comment)
			return 0
		case c == '/' && i + 1 < n && line[i+1] == '*':
			state = 1
			push(out, i, i + 2, .Comment)
			i += 2
		case c == '`':
			state = 2
			push(out, i, i + 1, .String)
			i += 1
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
			tok := Tok.Text
			k := j
			for k < n && line[k] == ' ' do k += 1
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
			for j < n && !is_ident(line[j]) && line[j] != ' ' && line[j] != '"' && line[j] != '\'' && line[j] != '`' && line[j] != '#' && line[j] != '@' && !(line[j] == '/' && j + 1 < n && (line[j+1] == '/' || line[j+1] == '*')) do j += 1
			push(out, i, j, .Punct)
			i = j
		}
	}
	return state
}

is_ident :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c >= 0x80
}
