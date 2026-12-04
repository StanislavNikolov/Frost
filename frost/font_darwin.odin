#+build darwin
package frost

/*
On macOS the UI fonts are drawn by Core Text, so text is the real system
font: true weights, the optical size and tracking Apple designed for each
point size, and Menlo for monospace. frost still does its own
layout and caching; Core Text is asked three things, each once per glyph or
pair: which glyph a rune maps to, how wide a short run is, and the coverage
bitmap of a glyph.
*/

import "base:intrinsics"
import "core:math"
import NS "vendor:darwin/AppKit"

foreign import CT "system:CoreText.framework"
foreign import CG "system:CoreGraphics.framework"
foreign import CF "system:CoreFoundation.framework"

@(private) NATIVE_TEXT :: true

@(private) CGRect :: struct { x, y, w, h: f64 }
@(private) CFRange :: struct { location, length: int }

@(private, default_calling_convention="c")
foreign CT {
	kCTFontAttributeName: rawptr
	CTFontGetGlyphsForCharacters    :: proc(font: rawptr, chars: [^]u16, glyphs: [^]u16, count: int) -> bool ---
	CTFontGetBoundingRectsForGlyphs :: proc(font: rawptr, orientation: u32, glyphs: [^]u16, rects: [^]CGRect, count: int) -> CGRect ---
	CTFontGetAdvancesForGlyphs      :: proc(font: rawptr, orientation: u32, glyphs: [^]u16, advances: [^][2]f64, count: int) -> f64 ---
	CTFontDrawGlyphs                :: proc(font: rawptr, glyphs: [^]u16, positions: [^][2]f64, count: uint, ctx: rawptr) ---
	CTFontGetCapHeight              :: proc(font: rawptr) -> f64 ---
	CTFontGetAscent                 :: proc(font: rawptr) -> f64 ---
	CTFontGetDescent                :: proc(font: rawptr) -> f64 ---
	CTLineCreateWithAttributedString :: proc(s: rawptr) -> rawptr ---
	CTFontCreateForString           :: proc(font: rawptr, s: rawptr, range: CFRange) -> rawptr ---
	CTFontCreateCopyWithAttributes  :: proc(font: rawptr, size: f64, matrix_: rawptr, attrs: rawptr) -> rawptr ---
	CTLineGetTypographicBounds      :: proc(line: rawptr, ascent, descent, leading: ^f64) -> f64 ---
}

@(private, default_calling_convention="c")
foreign CG {
	CGColorSpaceCreateDeviceGray :: proc() -> rawptr ---
	CGBitmapContextCreate :: proc(data: rawptr, w, h, bits, row_bytes: uint, space: rawptr, info: u32) -> rawptr ---
	CGContextRelease      :: proc(c: rawptr) ---
	CGContextTranslateCTM :: proc(c: rawptr, x, y: f64) ---
	CGContextScaleCTM     :: proc(c: rawptr, x, y: f64) ---
	CGContextSetGrayFillColor :: proc(c: rawptr, gray, alpha: f64) ---
	CGContextSetShouldSmoothFonts :: proc(c: rawptr, on: bool) ---
	CGContextSetShouldSubpixelPositionFonts :: proc(c: rawptr, on: bool) ---
	CGContextSetShouldSubpixelQuantizeFonts :: proc(c: rawptr, on: bool) ---
}

@(private, default_calling_convention="c")
foreign CF {
	CFRelease :: proc(obj: rawptr) ---
	CFEqual   :: proc(a, b: rawptr) -> b8 ---
	CFStringCreateWithCharacters :: proc(alloc: rawptr, chars: [^]u16, n: int) -> rawptr ---
	CFRetain  :: proc(obj: rawptr) -> rawptr ---
}

@(private) gray_space: rawptr

@(private)
native_font :: proc(font: Font, weight: Weight, points: f32) -> rawptr {
	W := [Weight]f64{.Regular = 0, .Medium = 0.23, .Semibold = 0.3, .Bold = 0.4} // NSFontWeight
	cls := cast(^NS.Object)intrinsics.objc_find_class("NSFont")
	f: rawptr
	if font == .Mono { // Menlo has two weights: Medium is its Regular, Semibold its Bold
		name := intrinsics.objc_send(rawptr, cast(^NS.Object)intrinsics.objc_find_class("NSString"), "stringWithUTF8String:", cstring("Menlo-Bold" if weight >= .Semibold else "Menlo-Regular"))
		f = intrinsics.objc_send(rawptr, cls, "fontWithName:size:", name, f64(points))
		if f == nil do f = intrinsics.objc_send(rawptr, cls, "monospacedSystemFontOfSize:weight:", f64(points), W[weight])
	} else {
		f = intrinsics.objc_send(rawptr, cls, "systemFontOfSize:weight:", f64(points), W[weight])
	}
	return CFRetain(f) // NSFont is toll-free bridged to CTFont
}

@(private)
native_face_init :: proc(f: ^Face) {
	if gray_space == nil do gray_space = CGColorSpaceCreateDeviceGray()
	font := f.info.userdata if f.fallback else native_font(f.font, f.weight, REF)
	f.info.userdata = font // kept for glyph lookups
	f.em = 1
	f.ascent     = f32(CTFontGetAscent(font)) / REF
	f.descent    = -f32(CTFontGetDescent(font)) / REF
	f.cap_height = f32(CTFontGetCapHeight(font)) / REF
	sz := Sized{handle = font, scale = 1}
	native_attrs(&sz)
	for r in 0..<128 {
		f.ascii_glyph[r] = native_glyph(f, rune(r))
		if r >= 32 do f.ascii_adv[r] = native_width(&sz, {rune(r)}) / REF
	}
	CFRelease(sz.attrs)
}

@(private)
native_attrs :: proc(sz: ^Sized) {
	cls := cast(^NS.Object)intrinsics.objc_find_class("NSDictionary")
	d := intrinsics.objc_send(rawptr, cls, "dictionaryWithObject:forKey:", sz.handle, kCTFontAttributeName)
	sz.attrs = CFRetain(d)
}

@(private) REF :: 13 // the point size faces are measured at

@(private)
native_sized_init :: proc(sz: ^Sized, f: ^Face, points: f32) {
	sz.handle = CTFontCreateCopyWithAttributes(f.info.userdata, f64(points), nil, nil) if f.fallback else native_font(f.font, f.weight, points)
	native_attrs(sz)
}

// The face for the font the OS would draw r in when face lacks it, made
// the first time that font is needed. -1 when no font has r.
@(private)
native_fallback :: proc(face: int, r: rune) -> int {
	if r >= 0x10000 do return -1
	ch := u16(r)
	str := CFStringCreateWithCharacters(nil, &ch, 1)
	font := CTFontCreateForString(F.faces[face].info.userdata, str, {0, 1})
	CFRelease(str)
	g: u16
	if font == nil || !CTFontGetGlyphsForCharacters(font, &ch, &g, 1) {
		if font != nil do CFRelease(font)
		return -1
	}
	for f, i in F.faces do if f.fallback && CFEqual(f.info.userdata, font) {
		CFRelease(font)
		return i
	}
	f := new(Face)
	f.native, f.fallback, f.font, f.weight = true, true, F.faces[face].font, F.faces[face].weight
	f.info.userdata = font
	native_face_init(f)
	append(&F.faces, f)
	return len(F.faces) - 1
}

@(private)
native_glyph :: proc(f: ^Face, r: rune) -> i32 {
	if r >= 0x10000 do return 0 // outside the BMP: left to the fallback fonts
	ch, g := u16(r), u16(0)
	CTFontGetGlyphsForCharacters(f.info.userdata, &ch, &g, 1)
	return i32(g)
}

// Width in physical pixels of a short run as Core Text lays it out, with
// its tracking and kerning.
@(private)
native_width :: proc(sz: ^Sized, runes: []rune) -> f32 {
	// A lone non-ASCII rune: the advance of the glyph we draw for it. A line
	// may lay out a localized form instead (Bulgarian т is as wide as m),
	// which would leave gaps around the plain glyph.
	if len(runes) == 1 && runes[0] >= 128 && runes[0] < 0x10000 {
		ch, g := u16(runes[0]), u16(0)
		if CTFontGetGlyphsForCharacters(sz.handle, &ch, &g, 1) {
			adv: [2]f64
			CTFontGetAdvancesForGlyphs(sz.handle, 0, &g, &adv, 1)
			return f32(adv.x) * sz.scale
		}
	}
	buf: [8]u16
	n := 0
	for r in runes do if r < 0x10000 && n < len(buf) { buf[n] = u16(r); n += 1 }
	str := intrinsics.objc_send(^NS.Object, cast(^NS.Object)intrinsics.objc_find_class("NSString"), "alloc")
	str = intrinsics.objc_send(^NS.Object, str, "initWithCharacters:length:", cast([^]u16)&buf[0], uint(n))
	as := intrinsics.objc_send(^NS.Object, cast(^NS.Object)intrinsics.objc_find_class("NSAttributedString"), "alloc")
	as = intrinsics.objc_send(^NS.Object, as, "initWithString:attributes:", str, sz.attrs)
	line := CTLineCreateWithAttributedString(as)
	w := CTLineGetTypographicBounds(line, nil, nil, nil)
	CFRelease(line); CFRelease(as); CFRelease(str)
	return f32(w) * sz.scale
}

// Coverage bitmap of one glyph into buf, at a horizontal subpixel shift.
// xoff/yoff place its top-left relative to the pen on the baseline (y down).
@(private)
native_raster :: proc(sz: ^Sized, g: i32, shift: f32, buf: ^[dynamic]u8) -> (w, h, xoff, yoff: i32) {
	glyph := u16(g)
	box: CGRect
	CTFontGetBoundingRectsForGlyphs(sz.handle, 0, &glyph, &box, 1)
	if box.w <= 0 || box.h <= 0 do return
	s := f64(sz.scale)
	x0 := math.floor(box.x * s + f64(shift)) - 1
	x1 := math.ceil((box.x + box.w) * s + f64(shift)) + 1
	y0 := math.floor(box.y * s) - 1
	y1 := math.ceil((box.y + box.h) * s) + 1
	w, h = i32(x1 - x0), i32(y1 - y0)
	resize(buf, int(w * h))
	for &b in buf do b = 0
	c := CGBitmapContextCreate(raw_data(buf^), uint(w), uint(h), 8, uint(w), gray_space, 0)
	if c == nil do return 0, 0, 0, 0
	// Plain grayscale coverage at exact subpixel positions: no LCD-era
	// stem darkening, no snapping to whole pixels.
	CGContextSetShouldSmoothFonts(c, false)
	CGContextSetShouldSubpixelPositionFonts(c, true)
	CGContextSetShouldSubpixelQuantizeFonts(c, false)
	CGContextSetGrayFillColor(c, 1, 1)
	CGContextTranslateCTM(c, -x0 + f64(shift), -y0)
	CGContextScaleCTM(c, s, s)
	pos := [2]f64{0, 0}
	CTFontDrawGlyphs(sz.handle, &glyph, &pos, 1, c)
	CGContextRelease(c)
	return w, h, i32(x0), i32(-y1)
}
