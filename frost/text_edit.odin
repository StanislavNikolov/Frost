package frost

import "core:math"
import "core:strings"
import glass "../glass/glass"

Edit_Flag  :: enum u8 { Changed, Submitted }
Edit_Flags :: bit_set[Edit_Flag; u8]

@(private) Undo_Entry :: struct { text: string, caret, anchor: int }
@(private) undo_stack: [dynamic]Undo_Entry
@(private) redo_stack: [dynamic]Undo_Entry
@(private) undo_owner: ID
@(private) undo_time:  f64
@(private) undo_typing: bool

@(private)
push_undo :: proc(id: ID, b: ^strings.Builder, caret, anchor: int, typing: bool) {
	if undo_owner != id {
		for e in undo_stack do delete(e.text)
		for e in redo_stack do delete(e.text)
		clear(&undo_stack)
		clear(&redo_stack)
		undo_owner = id
	}
	if typing && undo_typing && ctx.time - undo_time < 1.2 {
		undo_time = ctx.time
		return
	}
	append(&undo_stack, Undo_Entry{strings.clone(strings.to_string(b^)), caret, anchor})
	for e in redo_stack do delete(e.text)
	clear(&redo_stack)
	undo_time = ctx.time
	undo_typing = typing
}

@(private)
swap_undo :: proc(from, to: ^[dynamic]Undo_Entry, b: ^strings.Builder, caret, anchor: ^int) -> bool {
	if len(from) == 0 do return false
	e := pop(from)
	append(to, Undo_Entry{strings.clone(strings.to_string(b^)), caret^, anchor^})
	strings.builder_reset(b)
	strings.write_string(b, e.text)
	caret^, anchor^ = e.caret, e.anchor
	delete(e.text)
	undo_typing = false
	return true
}

@(private) prev_rune :: proc(s: string, i: int) -> int {
	j := i - 1
	for j > 0 && s[j] & 0xC0 == 0x80 do j -= 1
	return max(j, 0)
}

@(private) next_rune :: proc(s: string, i: int) -> int {
	if i >= len(s) do return len(s)
	j := i + 1
	for j < len(s) && s[j] & 0xC0 == 0x80 do j += 1
	return j
}

@(private) is_word :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c >= 0x80
}

word_left :: proc(s: string, i: int) -> int {
	i := i
	for i > 0 && !is_word(s[i-1]) do i -= 1
	for i > 0 && is_word(s[i-1]) do i -= 1
	return i
}

word_right :: proc(s: string, i: int) -> int {
	i := i
	for i < len(s) && !is_word(s[i]) do i += 1
	for i < len(s) && is_word(s[i]) do i += 1
	return i
}

@(private) line_start :: proc(s: string, i: int) -> int {
	i := i
	for i > 0 && s[i-1] != '\n' do i -= 1
	return i
}

@(private) line_end :: proc(s: string, i: int) -> int {
	i := i
	for i < len(s) && s[i] != '\n' do i += 1
	return i
}

@(private)
replace_range :: proc(b: ^strings.Builder, lo, hi: int, with: string) {
	buf := &b.buf
	tail := len(buf) - hi
	diff := len(with) - (hi - lo)
	if diff > 0 do resize(buf, len(buf) + diff)
	copy(buf[lo + len(with):], buf[hi:][:tail])
	if diff < 0 do resize(buf, len(buf) + diff)
	copy(buf[lo:], with)
}

// The editing core shared by text_box and text_area: applies this frame's
// keys and typed text to b. Visual line navigation is delegated to
// `vertical`, which multi-line widgets provide.
edit_text :: proc(id: ID, b: ^strings.Builder, caret, anchor: ^int, multiline: bool, submit_on_enter: bool, vertical: proc(i: int, dir: int, data: rawptr) -> int = nil, vdata: rawptr = nil) -> (flags: Edit_Flags, moved: bool) {
	s := strings.to_string(b^)
	caret^ = clamp(caret^, 0, len(s))
	anchor^ = clamp(anchor^, 0, len(s))
	lo, hi := min(caret^, anchor^), max(caret^, anchor^)

	insert :: proc(id: ID, b: ^strings.Builder, caret, anchor: ^int, text: string, typing: bool) {
		lo, hi := min(caret^, anchor^), max(caret^, anchor^)
		push_undo(id, b, caret^, anchor^, typing && lo == hi)
		replace_range(b, lo, hi, text)
		caret^ = lo + len(text)
		anchor^ = caret^
	}

	if t := string(ctx.text_input[:]); len(t) > 0 {
		text := t
		if !multiline {
			text, _ = strings.replace_all(t, "\n", " ", context.temp_allocator)
		}
		insert(id, b, caret, anchor, text, true)
		flags += {.Changed}
		moved = true
	}

	for &e in ctx.keys {
		if e.key == .none do continue // consumed
		s = strings.to_string(b^)
		lo, hi = min(caret^, anchor^), max(caret^, anchor^)
		shift := .Shift in e.modifiers
		word := .Alt in e.modifiers if ODIN_OS == .Darwin else .Control in e.modifiers
		line := .Super in e.modifiers if ODIN_OS == .Darwin else false
		primary := PRIMARY in e.modifiers && .Alt not_in e.modifiers
		target := -1
		handled := true
		#partial switch e.key {
		case .arrow_left:
			if lo != hi && !shift && !word && !line do target = lo
			else if line do target = line_start(s, caret^)
			else if word do target = word_left(s, caret^)
			else do target = prev_rune(s, caret^)
		case .arrow_right:
			if lo != hi && !shift && !word && !line do target = hi
			else if line do target = line_end(s, caret^)
			else if word do target = word_right(s, caret^)
			else do target = next_rune(s, caret^)
		case .home:
			target = 0 if primary || !multiline else line_start(s, caret^)
		case .end:
			target = len(s) if primary || !multiline else line_end(s, caret^)
		case .arrow_up, .arrow_down:
			dir := -1 if e.key == .arrow_up else 1
			if line || !multiline {
				target = 0 if dir < 0 else len(s)
			} else if vertical != nil {
				target = vertical(caret^, dir, vdata)
			}
		case .page_up, .page_down:
			if vertical != nil && multiline {
				target = caret^
				for _ in 0..<12 do target = vertical(target, -1 if e.key == .page_up else 1, vdata)
			} else do handled = false
		case .backspace:
			if lo == hi {
				if line do lo = line_start(s, caret^)
				else if word do lo = word_left(s, caret^)
				else do lo = prev_rune(s, caret^)
			}
			if lo != hi {
				push_undo(id, b, caret^, anchor^, false)
				replace_range(b, lo, hi, "")
				caret^, anchor^ = lo, lo
				flags += {.Changed}
			}
			moved = true
		case .delete:
			if lo == hi do hi = word_right(s, caret^) if word else next_rune(s, caret^)
			if lo != hi {
				push_undo(id, b, caret^, anchor^, false)
				replace_range(b, lo, hi, "")
				caret^, anchor^ = lo, lo
				flags += {.Changed}
			}
			moved = true
		case .enter:
			if multiline && !(submit_on_enter && !shift) {
				insert(id, b, caret, anchor, "\n", false)
				flags += {.Changed}
				moved = true
			} else {
				flags += {.Submitted}
			}
		case .A:
			if primary { anchor^, caret^ = 0, len(s); moved = true } else do handled = false
		case .C, .X:
			if primary && lo != hi {
				glass.clipboard_set(s[lo:hi])
				if e.key == .X {
					push_undo(id, b, caret^, anchor^, false)
					replace_range(b, lo, hi, "")
					caret^, anchor^ = lo, lo
					flags += {.Changed}
				}
			} else if !primary do handled = false
		case .V:
			if primary {
				clip := glass.clipboard_get(context.temp_allocator)
				if !multiline do clip, _ = strings.replace_all(clip, "\n", " ", context.temp_allocator)
				if len(clip) > 0 {
					insert(id, b, caret, anchor, clip, false)
					flags += {.Changed}
				}
				moved = true
			} else do handled = false
		case .Z:
			if primary {
				ok := swap_undo(&redo_stack, &undo_stack, b, caret, anchor) if shift else swap_undo(&undo_stack, &redo_stack, b, caret, anchor)
				if ok do flags += {.Changed}
				moved = true
			} else do handled = false
		case:
			handled = false
		}
		if target >= 0 {
			caret^ = target
			if !shift do anchor^ = target
			moved = true
		}
		if handled do consume(&e)
	}
	return
}

@(private)
caret_visible :: proc(st: ^State) -> bool {
	if !ctx.window.focused do return false
	t := ctx.time - f64(st.f[2])
	phase := math.mod(t, 1.06)
	wake_after(0.53 - phase if phase < 0.53 else 1.06 - phase)
	return phase < 0.53
}

@(private)
field_frame :: proc(r: Rect, id: ID, res: Interaction, radius: f32) {
	t := &ctx.theme
	hv := anim(id, 0, 1 if res.hovered else 0, 26)
	fo := anim(id, 1, 1 if res.focused else 0, 26)
	// A well, not a key: flat, with the shadow of its top edge falling
	// inside. Focus swaps the edge for the accent and adds a soft halo.
	if fo > 0.01 do draw_box(inset(r, -3), {}, radius + 3, 3, alpha(t.accent, 0.22 * fo))
	border := mix(mix(t.border_strong, t.text_faint, hv * 0.6), t.accent, fo)
	draw_box(r, t.field, radius, 1, border)
	if !t.dark do draw_box({r.x + radius * 0.5, r.y + 1 / ctx.scale, r.w - radius, 1}, {0, 0, 8, 10})
}

// A single-line text input. Returns .Changed when the text was edited and
// .Submitted when Enter was pressed in it.
text_box :: proc(b: ^strings.Builder, placeholder := "", w: f32 = FILL, icon := Icon.None, password := false, autofocus := false, focus := false, h: f32 = 0, loc := #caller_location) -> (flags: Edit_Flags) {
	t := &ctx.theme
	id := make_id(loc)
	st, fresh := state(id)
	if focus || autofocus && appeared(st, fresh) {
		ctx.focus = id
		st.i[0], st.i[1] = len(b.buf), 0
	}
	r := place({180, h if h > 0 else t.control_h}, w, AUTO, true)
	res := interact(id, r, true)
	if res.hovered || res.down do set_cursor(.IBeam)
	caret, anchor := &st.i[0], &st.i[1]
	style := text_style(.Body)

	pad: f32 = 10
	inner := inset_xy(r, pad, 0)
	if icon != .None {
		inner.x += 22
		inner.w -= 22
	}
	s := strings.to_string(b^)
	shown := s
	if password {
		n := strings.rune_count(s)
		shown = strings.repeat("•", n, context.temp_allocator)
	}
	// byte index in s <-> byte index in shown
	to_shown :: proc(s: string, i: int, password: bool) -> int { return strings.rune_count(s[:i]) * 3 if password else i }
	from_shown :: proc(s: string, i: int, password: bool) -> int {
		if !password do return i
		n := i / 3
		k := 0
		for _, bi in s { if k == n do return bi; k += 1 }
		return len(s)
	}

	if res.pressed {
		x := ctx.mouse.x - inner.x + st.f[0]
		hit := from_shown(s, text_index_at(shown, style, x), password)
		if res.double {
			anchor^, caret^ = word_left(s, hit), word_right(s, hit)
		} else if ctx.click_count >= 3 {
			anchor^, caret^ = 0, len(s)
		} else {
			caret^ = hit
			if .Shift not_in ctx.mods do anchor^ = hit
		}
		st.f[2] = f32(ctx.time)
	} else if res.down && ctx.click_count < 2 {
		x := ctx.mouse.x - inner.x + st.f[0]
		caret^ = from_shown(s, text_index_at(shown, style, x), password)
	}

	if res.focused {
		f, moved := edit_text(id, b, caret, anchor, false, false)
		flags = f
		if moved do st.f[2] = f32(ctx.time)
		s = strings.to_string(b^)
		if password do shown = strings.repeat("•", strings.rune_count(s), context.temp_allocator)
		else do shown = s
	}
	caret^ = clamp(caret^, 0, len(s))
	anchor^ = clamp(anchor^, 0, len(s))

	field_frame(r, id, res, t.radius)
	if icon != .None do draw_icon(icon, {r.x + 8, r.y + (r.h - 15) / 2, 15, 15}, t.text_faint, 1.9)

	cx := text_x_of(shown, style, to_shown(s, caret^, password))
	tw := measure_text(shown, style)
	scroll := &st.f[0]
	if res.focused {
		if cx - scroll^ > inner.w - 2 do scroll^ = cx - inner.w + 2
		if cx - scroll^ < 0 do scroll^ = cx
	}
	scroll^ = clamp(scroll^, 0, max(tw - inner.w + 2, 0))

	push_clip(inset_xy(r, 1, 1))
	defer pop_clip()
	ox := inner.x - scroll^
	if caret^ != anchor^ {
		lo, hi := min(caret^, anchor^), max(caret^, anchor^)
		x0 := text_x_of(shown, style, to_shown(s, lo, password))
		x1 := text_x_of(shown, style, to_shown(s, hi, password))
		sel := alpha(t.accent, 0.32 if res.focused else 0.14)
		draw_box({ox + x0, r.y + 6, x1 - x0, r.h - 12}, sel, 3)
	}
	if len(s) == 0 && placeholder != "" {
		draw_text_in({inner.x, r.y, inner.w, r.h}, placeholder, style, t.text_faint)
	} else {
		draw_text_raw({ox, r.y}, r.h, shown, style, t.text)
	}
	if res.focused && caret_visible(st) {
		lh := line_height(style)
		draw_box({math.round(ox + cx - 0.5), r.y + (r.h - lh) / 2, 1.5 if ctx.scale > 1 else 1, lh}, t.accent)
	}
	return
}

@(private) Area_Lines :: struct { text: string, lines: []Text_Line, style: Text_Style }

@(private)
area_line_of :: proc(a: ^Area_Lines, i: int) -> int {
	for ln, k in a.lines {
		if k + 1 == len(a.lines) do return k
		if i < a.lines[k+1].start do return k
		_ = ln
	}
	return 0
}

@(private)
area_vertical :: proc(i: int, dir: int, data: rawptr) -> int {
	a := cast(^Area_Lines)data
	k := area_line_of(a, i)
	n := k + dir
	if n < 0 do return 0
	if n >= len(a.lines) do return len(a.text)
	cur_ln := a.lines[k]
	x := text_x_of(a.text[cur_ln.start:cur_ln.end], a.style, i - cur_ln.start)
	ln := a.lines[n]
	return ln.start + text_index_at(a.text[ln.start:ln.end], a.style, x)
}

// A multi-line, word-wrapping text input that grows from min_h to max_h
// and scrolls after that. With submit_on_enter, Enter submits and
// Shift+Enter inserts a newline (chat composers).
text_area :: proc(b: ^strings.Builder, placeholder := "", w: f32 = FILL, min_h: f32 = 0, max_h: f32 = 200, submit_on_enter := false, borderless := false, autofocus := false, loc := #caller_location) -> (flags: Edit_Flags) {
	t := &ctx.theme
	id := make_id(loc)
	st, fresh := state(id)
	if autofocus && appeared(st, fresh) do ctx.focus = id
	caret, anchor := &st.i[0], &st.i[1]
	style := text_style(.Body)
	lh := line_height(style)
	padx: f32 = 10 if !borderless else 2
	pady: f32 = (t.control_h - lh) / 2

	l := cur()
	probe := layout_place(l, {180, 0}, w, AUTO, true)
	inner_w := probe.w - 2 * padx

	area := Area_Lines{text = strings.to_string(b^), style = style}
	area.lines = wrap_text(area.text, style, inner_w)
	content_h := f32(len(area.lines)) * lh + 2 * pady
	minh := min_h if min_h > 0 else t.control_h
	h := clamp(content_h, minh, max_h)
	r := Rect{probe.x, probe.y, probe.w, h}
	child_done(l, r)

	res := interact(id, r, true)
	if res.hovered || res.down do set_cursor(.IBeam)
	scroll := &st.f[0]
	inner := Rect{r.x + padx, r.y + pady - scroll^, inner_w, content_h}

	hit_at :: proc(a: ^Area_Lines, inner: Rect, p: [2]f32) -> int {
		lh := line_height(a.style)
		k := clamp(int((p.y - inner.y) / lh), 0, len(a.lines) - 1)
		ln := a.lines[k]
		return ln.start + text_index_at(a.text[ln.start:ln.end], a.style, p.x - inner.x)
	}

	if res.pressed {
		hit := hit_at(&area, inner, ctx.mouse)
		if res.double {
			anchor^, caret^ = word_left(area.text, hit), word_right(area.text, hit)
		} else if ctx.click_count >= 3 {
			anchor^, caret^ = line_start(area.text, hit), line_end(area.text, hit)
		} else {
			caret^ = hit
			if .Shift not_in ctx.mods do anchor^ = hit
		}
		st.f[2] = f32(ctx.time)
	} else if res.down && ctx.click_count < 2 {
		caret^ = hit_at(&area, inner, ctx.mouse)
	}

	if res.focused {
		f, moved := edit_text(id, b, caret, anchor, true, submit_on_enter, area_vertical, &area)
		flags = f
		if moved do st.f[2] = f32(ctx.time)
		if .Changed in f {
			area.text = strings.to_string(b^)
			area.lines = wrap_text(area.text, style, inner_w)
			content_h = f32(len(area.lines)) * lh + 2 * pady
			if clamp(content_h, minh, max_h) != h do ctx.redraw = true
		}
	}
	caret^ = clamp(caret^, 0, len(area.text))
	anchor^ = clamp(anchor^, 0, len(area.text))

	// keep the caret in view
	ck := area_line_of(&area, caret^)
	cy := f32(ck) * lh
	view_h := h - 2 * pady
	if res.focused {
		if cy - scroll^ < 0 do scroll^ = cy
		if cy + lh - scroll^ > view_h do scroll^ = cy + lh - view_h
	}
	if ctx.scroll_target == 0 && contains(r, ctx.mouse) && ctx.scroll_px.y != 0 do scroll^ -= ctx.scroll_px.y
	scroll^ = clamp(scroll^, 0, max(content_h - h, 0))
	inner.y = r.y + pady - scroll^

	if !borderless do field_frame(r, id, res, t.radius)
	push_clip(inset_xy(r, 1, 1))
	defer pop_clip()
	lo, hi := min(caret^, anchor^), max(caret^, anchor^)
	sel := alpha(t.accent, 0.32 if res.focused else 0.14)
	if len(area.text) == 0 && placeholder != "" {
		draw_text({inner.x, inner.y}, placeholder, style, t.text_faint)
	}
	for ln, k in area.lines {
		y := inner.y + f32(k) * lh
		if y > r.y + r.h || y + lh < r.y do continue
		seg := area.text[ln.start:ln.end]
		if lo != hi && hi >= ln.start && lo <= ln.end && !(lo == hi) {
			a := max(lo, ln.start) - ln.start
			z := min(hi, ln.end) - ln.start
			x0 := text_x_of(seg, style, a)
			x1 := text_x_of(seg, style, z)
			if hi > ln.end && k + 1 < len(area.lines) do x1 += 5
			if x1 > x0 do draw_box({inner.x + x0, y, x1 - x0, lh}, sel, 2)
		}
		draw_text({inner.x, y}, seg, style, t.text)
	}
	if res.focused && caret_visible(st) {
		ln := area.lines[ck]
		cx := text_x_of(area.text[ln.start:ln.end], style, caret^ - ln.start)
		draw_box({math.round(inner.x + cx - 0.5), inner.y + cy + 1, 1.5 if ctx.scale > 1 else 1, lh - 2}, t.accent)
	}
	return
}
