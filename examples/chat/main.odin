package chat

import ui "../../frost"
import "core:fmt"
import "core:strings"
import "core:math"

User :: struct { name, title: string, online: bool }
Reaction :: struct { icon: ui.Icon, count: int, mine: bool }
Message :: struct { author: int, text: string, time: string, reactions: [dynamic]Reaction }
Channel :: struct { name, topic: string, dm: int, unread: int, messages: [dynamic]Message }

ME :: 0
users := []User{
	{"Stan Nikolov", "Founder", true},
	{"Ada Lovelace", "Engineering", true},
	{"Grace Hopper", "Compilers", true},
	{"Alan Turing", "Research", false},
	{"Margaret Hamilton", "Flight software", true},
	{"Linus Torvalds", "Kernel", false},
	{"Barbara Liskov", "Design", true},
}

channels: [dynamic]Channel
current := 0
draft, search: strings.Builder
show_members := true
typing := -1        // who is typing a reply, or -1
today := 0          // index of the first message sent today, in #general
reply_at: f64       // when that reply arrives
emoji_open := false

main :: proc() {
	seed_history()
	ui.run("Frost Chat", frame, 1180, 780, unified_titlebar = true)
}

frame :: proc() {
	t := &ui.ctx.theme
	ch := &channels[current]
	if typing >= 0 && ui.ctx.time >= reply_at do deliver_reply()
	if typing >= 0 do ui.wake_after(reply_at - ui.ctx.time)
	jump := ui.shortcut(.K)

	if ui.panel(.Left, 264, pad = 10, gap = 2, resizable = true, min_size = 210, max_size = 420) {
		sidebar(jump)
	}
	if show_members {
		if ui.panel(.Right, 248, pad = 14, gap = 4) do members()
	}
	if ui.panel(.Top, 56, pad = 12, bg = t.bg) {
		ui.window_drag_region()
		header(ch)
	}
	if ui.panel(.Bottom, pad = 16, bg = t.bg, border = false) do composer(ch)

	if ui.scroll(pad = 0, gap = 0, stick_bottom = true) {
		ui.space(12)
		if ui.column(pad = 20, gap = 2) {
			channel_intro(ch)
		}
		for &m, i in ch.messages {
			first_today := current == 0 && i == today
			if first_today do ui.divider_label("Today")
			grouped := i > 0 && ch.messages[i-1].author == m.author && !first_today
			message(&m, grouped)
		}
		if typing >= 0 do typing_indicator()
		ui.space(8)
	}
}

sidebar :: proc(jump: bool) {
	t := &ui.ctx.theme
	// The window buttons live in the top left; the rest of that strip drags the window.
	if ui.row(h = 30) {
		ui.window_drag_region()
		ui.spacer()
		if ui.icon_button(.Pencil, "New message", size = 28) do ui.push_toast("Drafts are not implemented in this demo", .Info)
	}
	if ui.box(.Row, pad = 6, gap = 10, radius = 8) {
		r := ui.place({30, 30})
		ui.draw_box(r, t.accent, 8, 0, {}, ui.darken(t.accent, 0.3))
		ui.draw_text_in(r, "F", {size = 15, weight = .Bold}, {255, 255, 255, 255}, .Center)
		if ui.column(gap = 0) {
			ui.label("Frost Labs", .Strong)
			ui.label("12 members", .Small_Muted)
		}
		ui.spacer()
		ui.draw_icon(.Chevron_Down, ui.place({14, 14}), t.text_muted)
	}
	ui.space(6)
	ui.text_box(&search, "Jump to…  ⌘K", icon = .Search, focus = jump)
	ui.space(10)
	q := strings.to_lower(strings.to_string(search), context.temp_allocator)
	if ui.collapsing("Channels") {
		for &c, i in channels {
			if c.dm >= 0 || !strings.contains(c.name, q) do continue
			if ui.nav_item(c.name, .Hash, i == current, c.unread) do select(i)
		}
	}
	ui.space(6)
	if ui.collapsing("Direct messages") {
		for &c, i in channels {
			if c.dm < 0 || !strings.contains(strings.to_lower(c.name, context.temp_allocator), q) do continue
			if dm_item(&c, i == current) do select(i)
		}
	}
	ui.spacer()
	ui.separator()
	if ui.box(.Row, pad = 6, gap = 10, radius = 8) {
		ui.avatar(users[ME].name, 30, online = 1)
		if ui.column(gap = 0) {
			ui.label(users[ME].name, .Strong)
			ui.label("Active", .Small_Muted)
		}
		ui.spacer()
		if ui.menu("", .Settings, w = 220) {
			if ui.menu_item("Dark mode", checked = ui.ctx.theme_mode == .Dark) do ui.ctx.theme_mode = .Light if ui.ctx.theme_mode == .Dark else .Dark
			if ui.menu_item("Show members", checked = show_members) do show_members = !show_members
			ui.menu_separator()
			ui.menu_item("Sign out", icon = .Logout, danger = true)
		}
	}
}

dm_item :: proc(c: ^Channel, selected: bool) -> bool {
	t := &ui.ctx.theme
	clicked := false
	if ui.box(.Row, pad = 4, gap = 10, h = 34, radius = 6, selected = selected) {
		ui.space(2)
		ui.avatar(c.name, 24, online = 1 if users[c.dm].online else 0)
		ui.label(c.name, .Body, t.text if selected || c.unread > 0 else t.text_muted)
		ui.spacer()
		if c.unread > 0 do ui.badge(fmt.tprint(c.unread), solid = true)
		clicked = ui.box_pressed()
	}
	return clicked
}

select :: proc(i: int) {
	current = i
	channels[i].unread = 0
}

header :: proc(ch: ^Channel) {
	t := &ui.ctx.theme
	if ui.row(gap = 10) {
		if ch.dm >= 0 {
			ui.avatar(ch.name, 28, online = 1 if users[ch.dm].online else 0)
		} else {
			ui.draw_icon(.Hash, ui.place({20, 20}), t.text_muted, 2.2)
		}
		ui.label(ch.name, .Heading)
		if ch.topic != "" {
			ui.separator()
			ui.label(ch.topic, .Muted)
		}
		ui.spacer()
		avatar_stack()
		ui.icon_button(.Video, "Start a call")
		ui.icon_button(.Search, "Search in channel")
		if ui.icon_button(.Users, "Members", selected = show_members) do show_members = !show_members
	}
}

avatar_stack :: proc() {
	t := &ui.ctx.theme
	r := ui.place({3 * 18 + 10, 28})
	for i in 0..<3 {
		a := ui.Rect{r.x + f32(i) * 18, r.y + 2, 24, 24}
		ui.draw_circle({a.x + 12, a.y + 12}, 14, t.bg)
		ui.draw_avatar(a, users[i + 1].name)
	}
}

channel_intro :: proc(ch: ^Channel) {
	t := &ui.ctx.theme
	if ch.dm >= 0 {
		ui.avatar(ch.name, 56)
	} else {
		r := ui.place({56, 56})
		ui.draw_box(r, ui.alpha(t.accent, 0.15), 14)
		ui.draw_icon(.Hash, ui.inset(r, 14), t.accent, 2.2)
	}
	ui.space(8)
	ui.label(fmt.tprintf("Welcome to %s%s", "#" if ch.dm < 0 else "", ch.name), .Title)
	ui.paragraph(fmt.tprintf("This is the very beginning of %s. %s", ch.name, ch.topic), .Muted)
	ui.space(12)
}

message :: proc(m: ^Message, grouped: bool) {
	t := &ui.ctx.theme
	u := users[m.author]
	if ui.box(.Row, pad = 0, gap = 12, radius = 0, lazy = true) {
		hovered := ui.box_hovered()
		ui.space(8)
		if grouped {
			r := ui.place({36, 20})
			if hovered do ui.draw_text_in({r.x, r.y + 2, r.w, r.h}, m.time[:5] if len(m.time) >= 5 else m.time, {size = 10}, t.text_faint, .Center)
		} else {
			if ui.column(w = 36, pad = 0) {
				ui.space(6)
				ui.avatar(u.name, 36)
			}
		}
		if ui.column(gap = 2, pad = 0) {
			ui.space(0 if grouped else 6)
			if !grouped {
				if ui.row(h = 20, gap = 8) {
					ui.label(u.name, .Strong)
					ui.label(m.time, .Small_Muted)
				}
			}
			ui.paragraph(m.text)
			if len(m.reactions) > 0 {
				ui.space(4)
				if ui.row(h = 26, gap = 6) {
					for &re in m.reactions do reaction_pill(&re)
				}
			}
			ui.space(2 if grouped else 4)
		}
		ui.space(16)
		if hovered {
			b := ui.box_rect()
			bar := ui.Rect{b.x + b.w - 130, b.y - 14, 114, 32}
			ui.draw_shadow(bar, 8, 10, ui.alpha(t.shadow, 0.6 if t.dark else 1))
			ui.draw_box(bar, t.raised, 8, 1, t.border_strong if t.dark else t.border)
			if ui.at(ui.inset(bar, 2), gap = 0) {
				if ui.icon_button(.Smile, "Add reaction", size = 28) do toggle_reaction(m, .Heart)
				if ui.icon_button(.Check, "Mark as done", size = 28) do toggle_reaction(m, .Check)
				if ui.icon_button(.Message, "Reply in thread", size = 28) do ui.push_toast("Threads are not part of this demo")
				ui.icon_button(.More, "More", size = 28)
			}
		}
	}
	if ui.context_menu() {
		ui.menu_item("Copy text", "⌘C", .Copy)
		if ui.menu_item("Add a heart", icon = .Heart) do toggle_reaction(m, .Heart)
		ui.menu_separator()
		ui.menu_item("Delete message", icon = .Trash, danger = true, disabled = m.author != ME)
	}
}

reaction_pill :: proc(re: ^Reaction, loc := #caller_location) {
	t := &ui.ctx.theme
	id := ui.make_id(loc)
	r := ui.place({48, 26})
	res := ui.interact(id, r)
	if res.clicked {
		re.mine = !re.mine
		re.count += 1 if re.mine else -1
	}
	hv := ui.anim(id, 0, 1 if res.hovered else 0)
	fill := ui.alpha(t.accent, 0.16) if re.mine else ui.over(t.bg, ui.alpha(t.hover, 1 + hv))
	ui.draw_box(r, fill, 13, 1, ui.alpha(t.accent, 0.6) if re.mine else t.border)
	ui.draw_icon(re.icon, {r.x + 8, r.y + 6, 14, 14}, t.danger if re.icon == .Heart else t.success, 2.2)
	ui.draw_text_in({r.x + 26, r.y, 20, r.h}, fmt.tprint(re.count), {size = 12, weight = .Semibold}, t.accent if re.mine else t.text_muted)
}

toggle_reaction :: proc(m: ^Message, icon: ui.Icon) {
	for &re in m.reactions {
		if re.icon == icon {
			re.mine = !re.mine
			re.count += 1 if re.mine else -1
			return
		}
	}
	append(&m.reactions, Reaction{icon, 1, true})
}

typing_indicator :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 28, gap = 8, pad = 0) {
		ui.space(64)
		r := ui.place({28, 20})
		for k in 0..<3 {
			ph := f32(ui.ctx.time * 6) - f32(k) * 0.9
			y := r.y + 10 - max(math.sin(ph), 0) * 3
			ui.draw_circle({r.x + 4 + f32(k) * 9, y}, 3, ui.alpha(t.text_muted, 0.5 + 0.5 * max(math.sin(ph), 0)))
		}
		ui.text(users[typing].name, "is typing…", kind = .Small_Muted)
	}
	ui.request_redraw()
}

composer :: proc(ch: ^Channel) {
	t := &ui.ctx.theme
	if ui.box(.Column, pad = 8, gap = 4, bg = t.field, border = t.border_strong, radius = 10, highlight = false) {
		res := ui.text_area(&draft, fmt.tprintf("Message %s%s", "#" if ch.dm < 0 else "", ch.name), min_h = 26, max_h = 240, submit_on_enter = true, borderless = true, autofocus = true)
		if .Submitted in res do send(ch)
		if ui.row(h = 30, gap = 2) {
			ui.icon_button(.Attach, "Attach a file", size = 28)
			ui.icon_button(.At, "Mention someone", size = 28)
			ui.icon_button(.Smile, "Emoji", size = 28)
			ui.icon_button(.Code, "Code block", size = 28)
			ui.spacer()
			ui.label("⇧↩ new line", .Small_Muted)
			ui.space(8)
			empty := strings.builder_len(draft) == 0
			if ui.icon_button(.Send, "Send", .Primary if !empty else .Ghost, size = 30) do send(ch)
		}
	}
}

send :: proc(ch: ^Channel) {
	text := strings.trim_space(strings.to_string(draft))
	if text == "" do return
	append(&ch.messages, Message{author = ME, text = strings.clone(text), time = now_str()})
	strings.builder_reset(&draft)
	// Someone answers after a moment.
	typing = ch.dm if ch.dm > 0 else 1 + int(ui.ctx.time * 7) % (len(users) - 1)
	reply_at = ui.ctx.time + 1.6
}

deliver_reply :: proc() {
	replies := []string{
		"Makes sense to me. Ship it!",
		"Let me take a look after lunch and get back to you.",
		"Nice! That frame time is ridiculous — less than a tenth of a millisecond.",
		"Could you write that down in the doc so the others see it too?",
		"+1, and let's add a test for the edge case we hit last week.",
	}
	ch := &channels[current]
	append(&ch.messages, Message{author = typing, text = replies[int(ui.ctx.time * 13) % len(replies)], time = now_str()})
	typing = -1
}

now_str :: proc() -> string {
	m := int(ui.ctx.time / 60)
	return fmt.aprintf("%d:%02d PM", 3 + m / 60, (21 + m) % 60)
}

members :: proc() {
	t := &ui.ctx.theme
	if ui.row(h = 30) {
		ui.label("Members", .Heading)
		ui.spacer()
		ui.badge(fmt.tprint(len(users)))
	}
	ui.space(8)
	for online in ([]bool{true, false}) {
		ui.section("ONLINE" if online else "OFFLINE")
		for u, i in users {
			if u.online != online do continue
			if ui.box(.Row, pad = 6, gap = 10, radius = 8) {
				ui.avatar(u.name, 32, online = 1 if u.online else 0)
				if ui.column(gap = 0) {
					ui.label(u.name if i != ME else fmt.tprint(u.name, "(you)"), .Body, t.text if online else t.text_muted)
					ui.label(u.title, .Small_Muted)
				}
			}
		}
		ui.space(10)
	}
}

seed_history :: proc() {
	add :: proc(name, topic: string, dm := -1, unread := 0) -> ^Channel {
		append(&channels, Channel{name = name, topic = topic, dm = dm, unread = unread})
		return &channels[len(channels) - 1]
	}
	msg :: proc(c: ^Channel, author: int, text: string, time: string, reactions: ..Reaction) {
		m := Message{author = author, text = text, time = time}
		for r in reactions do append(&m.reactions, r)
		append(&c.messages, m)
	}
	add("general", "Company-wide announcements and work-based matters")
	add("design", "Pixels, type and taste", unread = 3)
	add("engineering", "Builds, benchmarks and bugs", unread = 12)
	add("random", "Non-work banter and water cooler conversation")
	for i in 1..<len(users) do add(users[i].name, "", dm = i, unread = 2 if i == 2 else 0)
	g := &channels[0] // only now: appending above moves the array

	lines := []string{
		"Morning! Did anyone get a chance to look at the new renderer?",
		"Yes — everything is one instanced draw call now. Rounded rects, shadows and text are all signed distance fields in a single shader.",
		"How does it handle hover when the layout changes between frames?",
		"Hit testing uses last frame's final rects, so what you click is always what was on screen.",
		"Neat. And idle CPU?",
		"Zero. A frame only runs when there is input, an animation, or a timer.",
		"I pushed the typography changes: 13pt body, 1.4 line height, a third of a pixel horizontal positioning.",
		"The text looks crisp on the external display too.",
	}
	names := []int{1, 2, 4, 2, 6, 2, 4, 1}
	// Plenty of history, to show that long logs stay fast.
	for k in 0..<40 {
		for l, i in lines {
			if k < 39 || i < 2 do msg(g, names[i], l, fmt.aprintf("%d:%02d AM", 9 + (k * 8 + i) / 60 % 3, (k * 8 + i) % 60))
		}
	}
	today = len(g.messages)
	msg(g, 4, "Release checklist for Thursday:\n1. Freeze the API\n2. Write the migration notes\n3. Record the demo video", "2:58 PM", Reaction{.Check, 4, false})
	msg(g, 6, "Looks good. I'll take the migration notes.", "3:02 PM")
	msg(g, 2, "Here's the latency breakdown from the profiler: input to present is one display refresh, and the UI work itself is well under a millisecond.", "3:05 PM", Reaction{.Heart, 3, true}, Reaction{.Check, 1, false})
	msg(g, 1, "That's what I like to hear.", "3:06 PM")
	msg(g, 1, "Shall we demo it at the all-hands?", "3:06 PM")
	msg(g, 4, "Absolutely. Let's do it.", "3:09 PM")
	for i in 1..<len(channels) {
		c := &channels[i]
		if c.dm >= 0 {
			msg(c, c.dm, "Hey! Do you have a minute later today?", "11:20 AM")
			msg(c, ME, "Sure, after 2 works for me.", "11:24 AM")
		} else {
			msg(c, 2, fmt.aprintf("Welcome to #%s!", c.name), "10:00 AM")
			msg(c, 6, "Let's keep this channel focused.", "10:04 AM")
		}
	}
}
