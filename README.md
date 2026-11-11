# frost

An immediate mode UI toolkit for Odin, built on [glass](../034-glass) (windows,
input, GL context) and [drawjoy](../042-drawjoy) (GL helpers, shader cache,
textures). Prototype, macOS first.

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

No IDs, no retained widget objects, no callbacks: the UI is just code that runs
when something changes.

| | |
|---|---|
| ![](docs/gallery.png) | ![](docs/gallery-dark.png) |
| ![](docs/chat.png) | ![](docs/chat-dark.png) |
| ![](docs/dashboard.png) | ![](docs/editor-palette-dark.png) |

## Build and run

```bash
./build.sh            # optimized builds of every example into bin/
./build.sh -debug
```

```bash
bin/gallery           # every widget, light/dark, accent colors
bin/chat              # Slack-style chat: channels, DMs, reactions, typing, composer
bin/dashboard         # analytics: KPIs, live chart, charts, 10k-row table
bin/editor .          # code editor: tree, tabs, highlighting, find, ⌘P palette
bin/hello
```

`glass/` and `drawjoy/` are symlinks to `../034-glass/glass` and
`../042-drawjoy/drawjoy`, the same way jed uses them. drawjoy is unchanged;
glass gained the features listed under "What frost needed from glass".

## What's in it

**Layout**: `panel` (docked sidebars/toolbars/status bars, optionally
resizable), `column`, `row`, `grid` (equal-height cards per row), `center`,
`scroll` (overlay scrollbar, stick-to-bottom, `visible_rows` virtualization),
`card`, `box` (hoverable/clickable container sized to its content, optionally
lazy), `at` (floating), `spacer`, `space`, `separator`.

**Widgets**: `text`/`label`/`heading`/`title`/`paragraph` (wrapped),
`button` (primary, default, ghost, subtle, danger, with icons),
`icon_button`, `link`, `checkbox`, `radio`, `toggle`, `slider`/`slider_int`,
`progress` (determinate and indeterminate), `spinner`, `text_box` (password,
icon, placeholder), `text_area` (wrapping, auto-growing, submit on Enter),
`dropdown`, `menu`/`menu_item`/`menu_separator`, `context_menu`, `tooltip`,
`tabs` (underline, segmented, pills), `nav_item`, `section`, `collapsing`,
`tree_item`, `badge`, `avatar`, `status_dot`, `kbd`, `divider_label`,
`modal`, `toast`, `table`/`table_row`/`cell`/`cell_badge`.

**Charts**: `line_chart` (smooth monotone curves, gradient area, hover
crosshair with tooltip), `bar_chart`, `donut`, `sparkline`, `legend`,
`metric` (KPI tile).

**Text editing** (`text_box`, `text_area`, and `edit_text` for custom
editors like the code editor): selection with mouse and keyboard, word and
line movement (⌥/⌘ + arrows, Home/End/PgUp/PgDn), double/triple click,
clipboard, undo/redo with typing coalesced, I-beam cursor, blinking caret.

**Everywhere**: light and dark themes that follow the OS (or are forced),
a custom accent color, ~60 vector icons, keyboard focus with Tab/Shift+Tab
and focus rings, short eased hover/press/toggle animations, HiDPI, and a
unified macOS title bar (`unified_titlebar = true`) with window dragging
and double-click-to-zoom from your own top bar.

## How it works

**Renderer** (`render.odin`). Every shape is one instance of a 4-vertex
strip, evaluated as a signed distance field in a single shader: rounded rects
with per-corner radii, borders and vertical gradients, Gaussian box shadows
(Evan Wallace's closed form), round-capped line segments for icons and
charts, glyphs, images with rounded corners, and plain triangles. A frame is
one buffer upload and usually **one draw call**. Shapes are anti-aliased
analytically, so they look the same at 1x and 2x and need no MSAA. It knows
nothing about widgets; it is written to be moved into drawjoy as-is.

**Text** (`font.odin`, `font_darwin.odin`). Glyphs are rasterized on demand
into a 2048² atlas, per physical pixel size, at a third of a pixel horizontal
precision. On macOS Core Text supplies the glyphs and metrics, so text is the
real system font: true Medium/Semibold/Bold, the optical size and tracking
Apple designed for each point size (headings get the Display cut), kerning,
and SF Mono at its regular weight. frost keeps its own layout and caches;
Core Text is asked once per glyph and once per letter pair, and the widths
match `CTLine` exactly. Elsewhere stb_truetype draws the system font and
heavier weights are synthesized. Fallback fonts (symbols, CJK) load the first
time a glyph is missing. Blending is in sRGB space like a browser, so colors
match their hex codes, with a luminance-dependent coverage curve so
light-on-dark text does not look thin.

**Look** (`theme.odin`, `draw.odin`). A theme is one struct of colors and
metrics. Borders are translucent and one physical pixel wide at any scale
(a 1 unit border or rule is a hairline), so they sit quietly on any surface.
Depth comes from `draw_elevation`: a tight contact shadow plus a wide ambient
one. Filled buttons get a top-lit gradient and an inner rim light; inputs are
flat wells with an accent halo on focus; selection in lists is a neutral wash
with the accent kept for the icon.

**Layout is single pass, with no frame of lag.** Widgets are placed as they
are declared. Things only known at the end of a container (its height, where
a `spacer` pushes the rest of a row, centering) are resolved by patching or
translating the primitives and hit rects that were already emitted. That is
how cards size to their content, rows can right-align things, and cards in a
grid row get equal heights, in the same frame.

**Hit testing uses the previous frame's final rects.** At the start of a frame
the topmost widget under the mouse becomes `hot`, so hover and clicks always
land on what was actually on screen. Popups, menus, dialogs and tooltips live
in higher layers and win automatically. If what is under the mouse changed
during a frame, another frame is drawn right away.

**IDs come from the call site** (`#caller_location`) plus a per-container
occurrence counter, so loops and helper procs need no manual IDs. For
reorderable lists, `ui.scope(key)` gives items a stable identity.

**Idle is idle.** A frame runs only when there was input, an animation is
moving, a timer set with `wake_after` fires, or `request_redraw` is called.
Animations are exponential and frame-rate independent, and they keep frames
coming only until they settle.

## Measurements

Apple Silicon, 6K display at 2x scale, optimized builds, CPU time for a whole frame
(building the UI, layout, and GL submission), mouse sweeping over everything:

| App | Frame time (avg) | Primitives | Draw calls |
|---|---|---|---|
| gallery | 0.23 ms | 800–1380 | 1–2 |
| chat (330 messages) | 0.33 ms | 1340 | 1 |
| dashboard (10k orders) | 0.35 ms | 4900 | 1–2 |
| editor (670-line file) | 0.28 ms | 950–1240 | 1 |

That is well under 1% of a 120 Hz frame budget, so input-to-photon latency is
whatever glass and the display add. The first frame after an idle period is
drawn as soon as the input arrives, not at the next display refresh.

Idle (nothing animating, mouse still): **0% CPU** for the editor and hello;
~1% for chat, whose composer caret blinks; the dashboard's live chart and the
gallery's spinner keep drawing because they are animating. Binaries are
~650 KB. RSS is ~108 MB, of which ~82 MB is glass + AppKit + the GL context
with nothing drawn.

`F12` (or ⌥⌘I) toggles a live overlay with frame time, primitives, draw calls
and glyph/widget counts.

## Testing without a mouse

`FROST_SCRIPT` drives any frost app with synthetic input and saves screenshots:

```bash
FROST_SCRIPT="wait 10; move 200 80; click; type Ada; key enter; shot out.png; quit" bin/hello
```

Commands: `wait N`, `move x y`, `click`, `dclick`, `rclick`, `down`, `up`,
`scroll dy`, `type text`, `key [cmd|ctrl|shift|alt|primary] name`,
`theme dark|light`, `size w h`, `shot path` (GL framebuffer), `winshot path`
(the real window via screencapture), `perf label` (prints frame stats),
`stats`, `quit`.

## What frost needed from glass

These were added to glass (in `034-glass`, uncommitted) for frost and are
useful to any glass app:

1. **Press and release counts and click counts** on `Pointer` (`presses`,
   `releases`, `clicks`), so a quick tap whose down and up both land between
   two frames is still a click, and double clicks follow the OS setting.
2. **Home, End, Page Up, Page Down** in `glass.Key`.
3. **Modifiers on each key event** (`Text_Event.modifiers`), so ⌘C is still
   ⌘C if ⌘ is released before the frame that handles it.
4. **Focus tracking on macOS** (`Window.focused` was never set there).
5. **`clipboard_set` / `clipboard_get`** and **`set_cursor_shape`**.
6. **`pause_when_idle` + `request_frame(w, after)`**: the display link stops
   once on_render keeps returning false, and input or `request_frame` wakes
   it. A frost app that is not animating uses 0% CPU (it was ~5% before, all
   of it display link wake ups). On Windows the loop waits for input or the
   next requested frame instead of a 50 ms tick.
7. **`msaa_samples`** (frost uses 0: ~50 MB less GPU memory on a big
   retina window) and macOS now honours `depth_bits` / `stencil_bits` too.
8. **`set_unified_titlebar`, `titlebar_inset`, `start_window_drag`,
   `zoom_window`** for apps that draw their own title bar.
9. **`accept_first_mouse`**, and glass activates the app on launch so the
   window does not open behind the terminal.

frost has no platform hooks of its own any more; `platform_darwin.odin` only
holds the `winshot` helper for scripted screenshots.

Still open: a unified title bar and window dragging on Windows, the real
browser clipboard on the web, and moving `render.odin` / `font.odin` into
drawjoy (a candidate replacement for its 2D batcher and font: antialiased SDF
shapes, shadows, multiple sizes and weights, Unicode, kerning). Today frost
uses drawjoy for `init`, the shader binary cache, `upload_texture`, and as
the API inside `draw_custom` for mixing raw drawjoy drawing into the UI.

## Known gaps

- macOS is the only platform exercised. The Windows/Linux paths compile in
  principle (fonts, stubs) but have not been run. They draw text with
  stb_truetype, so weights there are synthesized and there is no optical
  sizing.
- The first frame that shows new text costs 5–15 ms while glyphs and letter
  pairs are cached; after that frames are back under half a millisecond.
- No IME, no right-to-left or complex script shaping, no emoji (stb has no
  color glyphs).
- Text edit undo is shared by whichever field is focused; the code editor
  inherits that (switching tabs resets it).
- Horizontal scrolling in `scroll` and the editor is not implemented.
