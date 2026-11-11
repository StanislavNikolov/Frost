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
	border:        Color, // borders are translucent so they sit on any surface
	border_strong: Color,
	divider:       Color,
	track:         Color, // the groove of sliders, progress bars and segmented controls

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
	bg            = {0x11, 0x11, 0x13, 255},
	panel         = {0x16, 0x16, 0x19, 255},
	surface       = {0x19, 0x19, 0x1C, 255},
	raised        = {0x21, 0x21, 0x25, 255},
	field         = {255, 255, 255, 11},
	hover         = {255, 255, 255, 14},
	pressed       = {255, 255, 255, 24},
	border        = {255, 255, 255, 22},
	border_strong = {255, 255, 255, 36},
	divider       = {255, 255, 255, 15},
	track         = {255, 255, 255, 24},
	text          = {0xED, 0xED, 0xF0, 255},
	text_muted    = {0xA4, 0xA5, 0xAE, 255},
	text_faint    = {0x6E, 0x6F, 0x7A, 255},
	on_accent     = {255, 255, 255, 255},
	accent        = {0x6A, 0x6C, 0xE6, 255},
	success       = {0x3D, 0xC2, 0x7E, 255},
	warning       = {0xF0, 0xB0, 0x3C, 255},
	danger        = {0xEC, 0x5D, 0x5E, 255},
	info          = {0x4A, 0xA3, 0xFF, 255},
	shadow        = {0, 0, 0, 150},
	dim           = {0, 0, 0, 120},
	tooltip       = {0x2C, 0x2C, 0x31, 255},
	tooltip_text  = {0xF4, 0xF4, 0xF6, 255},
	scrollbar     = {255, 255, 255, 56},
	series        = {{0x7B, 0x7D, 0xF2, 255}, {0x3D, 0xC2, 0x7E, 255}, {0xF0, 0xB0, 0x3C, 255}, {0xE0, 0x6C, 0xC0, 255}, {0x4C, 0xC4, 0xDC, 255}, {0xF0, 0x7E, 0x58, 255}},
	font_size     = 13,
	small_size    = 11.5,
	radius        = 6,
	radius_lg     = 10,
	control_h     = 28,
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
	hover         = {0x10, 0x10, 0x18, 12},
	pressed       = {0x10, 0x10, 0x18, 22},
	border        = {0x10, 0x10, 0x18, 26},
	border_strong = {0x10, 0x10, 0x18, 42},
	divider       = {0x10, 0x10, 0x18, 18},
	track         = {0x10, 0x10, 0x18, 22},
	text          = {0x1A, 0x1A, 0x1E, 255},
	text_muted    = {0x62, 0x63, 0x6C, 255},
	text_faint    = {0x98, 0x99, 0xA3, 255},
	on_accent     = {255, 255, 255, 255},
	accent        = {0x56, 0x58, 0xD6, 255},
	success       = {0x21, 0xA1, 0x66, 255},
	warning       = {0xD6, 0x8A, 0x0C, 255},
	danger        = {0xDC, 0x3F, 0x45, 255},
	info          = {0x1B, 0x82, 0xE0, 255},
	shadow        = {0x10, 0x14, 0x28, 34},
	dim           = {0x10, 0x12, 0x1A, 80},
	tooltip       = {0x22, 0x22, 0x27, 255},
	tooltip_text  = {0xF6, 0xF6, 0xF8, 255},
	scrollbar     = {0, 0, 0, 64},
	series        = {{0x56, 0x58, 0xD6, 255}, {0x21, 0xA9, 0x6A, 255}, {0xE8, 0x9C, 0x1C, 255}, {0xCF, 0x4F, 0xAC, 255}, {0x1F, 0xA6, 0xC2, 255}, {0xE6, 0x66, 0x40, 255}},
	font_size     = 13,
	small_size    = 11.5,
	radius        = 6,
	radius_lg     = 10,
	control_h     = 28,
	pad           = 12,
	gap           = 8,
}
