package frost

import "core:math"

Theme :: struct {
	dark: bool,

	// Surfaces, back to front
	bg:            Color, // main content area
	panel:         Color, // sidebars, toolbars
	surface:       Color, // cards
	raised:        Color, // popups, menus, dialogs
	field:         Color, // text boxes, inputs
	hover:         Color, // translucent overlay on top of anything hovered
	pressed:       Color, // translucent overlay for pressed/selected
	border:        Color,
	border_strong: Color,
	divider:       Color,

	text:          Color,
	text_muted:    Color,
	text_faint:    Color,
	on_accent:     Color,

	accent:        Color,
	success:       Color,
	warning:       Color,
	danger:        Color,
	info:          Color,

	shadow:        Color,
	dim:           Color, // behind modal dialogs
	tooltip:       Color,
	tooltip_text:  Color,
	scrollbar:     Color,

	// Charts cycle through these
	series:        [6]Color,

	// Metrics, in logical pixels
	font_size:     f32,
	small_size:    f32,
	radius:        f32, // controls
	radius_lg:     f32, // cards, dialogs
	control_h:     f32,
	pad:           f32,
	gap:           f32,
}

rgb :: proc "contextless" (hex: u32) -> Color {
	return {u8(hex >> 16), u8(hex >> 8), u8(hex), 255}
}

rgba :: proc "contextless" (hex: u32, a: f32) -> Color {
	return {u8(hex >> 16), u8(hex >> 8), u8(hex), u8(clamp(a, 0, 1) * 255)}
}

alpha :: proc "contextless" (c: Color, a: f32) -> Color {
	return {c.r, c.g, c.b, u8(f32(c.a) * clamp(a, 0, 1))}
}

mix :: proc "contextless" (a, b: Color, t: f32) -> Color {
	t := clamp(t, 0, 1)
	return {
		u8(f32(a.r) + (f32(b.r) - f32(a.r)) * t + 0.5),
		u8(f32(a.g) + (f32(b.g) - f32(a.g)) * t + 0.5),
		u8(f32(a.b) + (f32(b.b) - f32(a.b)) * t + 0.5),
		u8(f32(a.a) + (f32(b.a) - f32(a.a)) * t + 0.5),
	}
}

// Composites a translucent color over an opaque one.
over :: proc "contextless" (base, top: Color) -> Color {
	return mix(base, {top.r, top.g, top.b, base.a}, f32(top.a) / 255)
}

lighten :: proc "contextless" (c: Color, t: f32) -> Color { return mix(c, {255, 255, 255, c.a}, t) }
darken  :: proc "contextless" (c: Color, t: f32) -> Color { return mix(c, {0, 0, 0, c.a}, t) }

// A readable text color for an arbitrary background.
contrast_text :: proc "contextless" (bg: Color) -> Color {
	l := 0.2126 * f32(bg.r) + 0.7152 * f32(bg.g) + 0.0722 * f32(bg.b)
	return {255, 255, 255, 255} if l < 160 else {20, 20, 24, 255}
}

hsv :: proc "contextless" (h, s, v: f32) -> Color {
	h := math.mod(h, 1) * 6
	i := int(h)
	f := h - f32(i)
	p, q, t := v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
	r, g, b: f32
	switch i {
	case 0: r, g, b = v, t, p
	case 1: r, g, b = q, v, p
	case 2: r, g, b = p, v, t
	case 3: r, g, b = p, q, v
	case 4: r, g, b = t, p, v
	case:   r, g, b = v, p, q
	}
	return {u8(r * 255), u8(g * 255), u8(b * 255), 255}
}

DARK :: Theme{
	dark          = true,
	bg            = {0x10, 0x11, 0x14, 255},
	panel         = {0x15, 0x16, 0x1A, 255},
	surface       = {0x18, 0x19, 0x1E, 255},
	raised        = {0x1E, 0x1F, 0x25, 255},
	field         = {0x1B, 0x1C, 0x22, 255},
	hover         = {255, 255, 255, 12},
	pressed       = {255, 255, 255, 22},
	border        = {0x28, 0x29, 0x31, 255},
	border_strong = {0x36, 0x38, 0x42, 255},
	divider       = {0x22, 0x23, 0x29, 255},
	text          = {0xEC, 0xED, 0xF1, 255},
	text_muted    = {0xA0, 0xA3, 0xAE, 255},
	text_faint    = {0x6C, 0x6F, 0x7B, 255},
	on_accent     = {255, 255, 255, 255},
	accent        = {0x6E, 0x7D, 0xFF, 255},
	success       = {0x3C, 0xCB, 0x7F, 255},
	warning       = {0xF2, 0xB3, 0x3D, 255},
	danger        = {0xF0, 0x55, 0x5A, 255},
	info          = {0x4C, 0xA6, 0xFF, 255},
	shadow        = {0, 0, 0, 150},
	dim           = {0, 0, 0, 140},
	tooltip       = {0x2B, 0x2C, 0x33, 255},
	tooltip_text  = {0xF4, 0xF4, 0xF6, 255},
	scrollbar     = {255, 255, 255, 60},
	series        = {{0x6E, 0x7D, 0xFF, 255}, {0x3C, 0xCB, 0x7F, 255}, {0xF2, 0xB3, 0x3D, 255}, {0xE8, 0x6A, 0xC4, 255}, {0x4C, 0xC9, 0xE0, 255}, {0xF0, 0x7A, 0x55, 255}},
	font_size     = 13,
	small_size    = 11.5,
	radius        = 7,
	radius_lg     = 12,
	control_h     = 30,
	pad           = 12,
	gap           = 8,
}

LIGHT :: Theme{
	dark          = false,
	bg            = {0xFF, 0xFF, 0xFF, 255},
	panel         = {0xF7, 0xF7, 0xF8, 255},
	surface       = {0xFF, 0xFF, 0xFF, 255},
	raised        = {0xFF, 0xFF, 0xFF, 255},
	field         = {0xFF, 0xFF, 0xFF, 255},
	hover         = {0, 0, 0, 10},
	pressed       = {0, 0, 0, 18},
	border        = {0xE4, 0xE4, 0xE9, 255},
	border_strong = {0xD0, 0xD0, 0xD8, 255},
	divider       = {0xEE, 0xEE, 0xF1, 255},
	text          = {0x17, 0x17, 0x1C, 255},
	text_muted    = {0x5F, 0x60, 0x6C, 255},
	text_faint    = {0x9A, 0x9B, 0xA6, 255},
	on_accent     = {255, 255, 255, 255},
	accent        = {0x4F, 0x5B, 0xF0, 255},
	success       = {0x1F, 0xA8, 0x63, 255},
	warning       = {0xD9, 0x8E, 0x0B, 255},
	danger        = {0xE0, 0x3A, 0x40, 255},
	info          = {0x1E, 0x88, 0xE5, 255},
	shadow        = {0x10, 0x14, 0x28, 34},
	dim           = {0x10, 0x12, 0x1A, 90},
	tooltip       = {0x1F, 0x20, 0x26, 255},
	tooltip_text  = {0xF6, 0xF6, 0xF8, 255},
	scrollbar     = {0, 0, 0, 70},
	series        = {{0x4F, 0x5B, 0xF0, 255}, {0x1F, 0xB8, 0x6B, 255}, {0xF0, 0xA0, 0x20, 255}, {0xD9, 0x4F, 0xB0, 255}, {0x21, 0xAE, 0xC8, 255}, {0xEB, 0x63, 0x3C, 255}},
	font_size     = 13,
	small_size    = 11.5,
	radius        = 7,
	radius_lg     = 12,
	control_h     = 30,
	pad           = 12,
	gap           = 8,
}
