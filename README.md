# frost

An immediate mode UI toolkit for Odin, on [glass](https://github.com/StanislavNikolov/glass) (window, input,
GL context) and OpenGL. Prototype; only macOS has been run.

```odin
package hello

import ui "../../frost"
import "core:strings"

name:  strings.Builder
count: int

main :: proc() { ui.run("Hello", frame) }

frame :: proc() {
	if ui.column(w = ui.FILL, pad = 24, gap = 12) {
		ui.title("Hello, frost")
		ui.text_box(&name, "What's your name?")
		if ui.row() {
			if ui.button("Click me", style = .Primary) do count += 1
			ui.text("Clicked", count, "times", kind = .Muted)
		}
	}
}
```

No IDs, no widget objects, no callbacks: the UI is code that runs when
something changes.

| | |
|---|---|
| ![](docs/gallery.png) | ![](docs/gallery-dark.png) |
| ![](docs/chat.png) | ![](docs/chat-dark.png) |
| ![](docs/dashboard.png) | ![](docs/editor-palette-dark.png) |

## Build and run

```bash
./build.sh
```

Builds every example into `bin/` (pass `-debug` for debug builds):

| | |
|---|---|
| `bin/tutorial` | Start here: twelve lessons, each with its code next to the live result |
| `bin/gallery` | Every widget, light and dark, accent colors |
| `bin/chat` | Channels, messages, reactions, composer |
| `bin/dashboard` | KPIs, charts, a 10,000-row table |
| `bin/editor .` | Code editor: tree, tabs, highlighting, find, ⌘P palette |
| `bin/hello` | The program above |
| `bin/viewport` | A drawjoy 3D scene inside the UI, with menus over it |
| `bin/nvda` | What NVDA shares and Polymarket "close above" tokens are worth at each month-end price |

`glass/` is a git submodule (frost imports `glass/glass`). It is frost's only
dependency: clone with `git clone --recursive`, or run
`git submodule update --init` in an existing clone. The viewport example also
needs [drawjoy](../042-drawjoy) next to this repo.

## How it works

- **One pass over your code.** Widgets are placed as they are declared.
  What is only known at the end of a container (its height, the room left
  for a `spacer`, the tallest card in a grid row) is remembered. If a pass
  assumed wrong, the frame is declared again, with input already handled,
  before anything is shown. So your frame proc may run more than once per
  frame drawn.
- **IDs come from the call site** plus a per-container counter, so loops and
  helper procs need none. `ui.scope(key)` gives items of a reorderable list a
  stable identity.
- **Hit testing uses the frame on screen.** The topmost rect under the mouse
  is hot; popups, dialogs and tooltips live in higher layers and win.
- **State by ID.** Scroll offsets, open flags, animations and carets live in
  a map from ID to a small struct, freed after five minutes unused.
- **Idle is idle.** A frame runs on input, while an animation moves, when a
  `wake_after` timer fires, or after `request_redraw`.
- **Rendering** (`render.odin`): every shape is one instance of a 4-vertex
  strip, evaluated as a signed distance field in one shader. A frame is one
  buffer upload and one draw call, plus one per texture `draw_image` brings
  in, with no MSAA.
- **Your own GL drawing** goes into a texture (a drawjoy render target, say)
  that `draw_image` shows, so it is clipped, rounded and covered by popups
  like the rest of the UI. Render it in `run`'s `before_draw`, which runs
  once per frame drawn, after the frame proc has settled.
- **Text** (`font.odin`): glyphs are rasterized on demand into an atlas at
  the physical pixel size. Core Text supplies glyphs and metrics on macOS;
  stb_truetype elsewhere, with synthesized weights.
- **Theme** (`theme.odin`): one struct of colors and metrics, light and
  dark, following the OS unless forced.

| File | Holds |
|---|---|
| `frost.odin` | Frame loop, input, IDs, state, interaction, layout, script runner |
| `widgets.odin`, `containers.odin`, `text_edit.odin`, `charts.odin` | The widgets, built on the public procs below |
| `draw.odin`, `icons.odin` | Drawing in logical pixels |
| `render.odin`, `font*.odin`, `theme.odin` | Renderer, text, colors |

Frame times were 0.2–0.4 ms for the examples (Apple Silicon, 2x display),
measured before the layout rewrite and not re-measured since. `F12` shows
frame time and primitive, glyph and widget counts.

## Scripted testing

`FROST_SCRIPT` drives any frost app with synthetic input:

```bash
FROST_SCRIPT="wait 10; move 200 80; click; type Ada; key enter; shot out.png; quit" bin/hello
```

Steps: `wait N` (frames), `move x y`, `click`, `dclick`, `rclick`, `down`,
`up`, `scroll dy`, `type text`, `key [cmd|ctrl|shift|alt|primary] name`,
`theme dark|light`, `size w h`, `shot path`, `quit`. Key names are glass's
(`enter`, `escape`, `f12`, a letter); `left`, `right`, `up`, `down` also work.

Add `GLASS_HEADLESS=1` to run the script with no window on screen and without
taking focus (macOS). Screenshots still work, and several runs can go at once:

```bash
GLASS_HEADLESS=1 FROST_SCRIPT="wait 10; shot out.png; quit" bin/gallery
```

## Known gaps

- Windows, Linux and the web have not been run.
- No IME, right-to-left or complex script shaping, or emoji.
- The first frame showing new text costs 5–15 ms while glyphs are cached.
- Undo is shared by whichever text field is focused.
- No horizontal scrolling.
- No unified title bar or window dragging on Windows.

## API

Containers return `bool` and are used as `if ui.card() { ... }`; they close
themselves at the end of the block. Sizes take a number, `ui.AUTO` (fit the
content) or `ui.FILL`. Keys, modifiers and cursors are glass's types.

**Running**

- `run(title, frame, width, height, init, before_draw, unified_titlebar)`
- `request_redraw()`, `wake_after(seconds)`
- `ctx`: `theme`, `theme_mode`, `accent`, `time`, `mouse`, `mods`, `size`,
  `scroll_px`, `click_count`, `titlebar_inset`

**Layout**

- `column`, `row`, `grid(cols)`, `center`
- `panel(side, size, resizable)`: docked sidebar, toolbar or status bar
- `scroll(h, stick_bottom)`, `visible_rows(count, row_h)`
- `card`, `box` (hoverable, clickable, optionally lazy), `at(rect)` (floating)
- `box_hovered`, `box_clicked`, `box_pressed`, `box_rect`
- `spacer`, `space(size)`, `separator`, `divider_label`
- `remaining()`, `window_drag_region(rect)`

**Text**

- `text(..args, kind)`, `label`, `heading`, `title`, `muted`, `paragraph`
- `text_box` (icon, password), `text_area` (wraps, grows, submit on Enter)
- `badge`, `kbd`, `avatar`, `link`

**Controls**

- `button`, `icon_button`
- `checkbox`, `radio`, `toggle`
- `slider`, `slider_int`, `progress`, `spinner`
- `tabs` (underline, segmented, pills), `segmented`
- `dropdown`
- `nav_item`, `section`, `collapsing`, `tree_item`

**Overlays**

- `menu`, `context_menu`, `menu_item`, `menu_separator`
- `popup(id)`, `open_popup(id, anchor)`, `close_popup()`
- `modal(&open, title)`, `push_toast(text, kind)`
- `tooltip(text)`, `tooltip_at(text, rect)`

**Tables and charts**

- `table(columns, &sort_col, &sort_desc)`, `table_rows(count)`, `table_row`,
  `cell`, `cell_badge`, `cell_rect`
- `line_chart`, `bar_chart`, `donut`, `sparkline`, `legend`, `metric`
- `nice_range`, `short_num`

**Keyboard**

- `key_pressed(key)`, `shortcut(key, mods)`, `consume(&event)`
- `focus(id)`, `PRIMARY`

**Writing your own widget**

- `make_id(loc)`, `scope(key)`, `push_id`, `pop_id`
- `place(size, w, h)`: a rect in the current layout
- `interact(id, rect, focusable)`: hovered, pressed, down, clicked, right,
  double, focused
- `state(id)`, `anim(id, slot, target, speed)`
- `set_cursor`, `push_clip`, `pop_clip`, `clip_rect`
- `edit_text`, `word_left`, `word_right`: the editing core, for custom editors

**Drawing**

- `draw_box` (radii, border, gradient), `draw_rect`, `draw_shadow`,
  `draw_elevation`
- `draw_line`, `draw_polyline`, `draw_circle`, `draw_ring`, `draw_arc`,
  `draw_triangle`
- `draw_text`, `draw_text_in`, `draw_text_clipped`
- `draw_image(texture, rect, uv, tint, radius, srgb)`
- `draw_icon`, `draw_avatar`, `draw_chevron`, `draw_sparkline`
- `measure_text`, `line_height`, `text_style`, `text_color`, `wrap_text`,
  `wrap_text_cached`, `text_index_at`, `text_x_of`

**Geometry and color**

- `contains`, `intersect`, `inset`, `inset_xy`, `offset_rect`
- `rgb`, `alpha`, `mix`, `over`, `lighten`, `darken`, `contrast_text`,
  `color_for`
