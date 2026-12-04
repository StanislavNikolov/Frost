package frost

/*
Text: stb_truetype rasterizes glyphs on demand into one R8 atlas. Glyphs are
cached per (face, size in physical pixels, synthetic weight, subpixel offset),
so text is pixel-exact at any DPI scale and positioned to 1/3 pixel.

The system UI fonts are variable fonts (SF Pro on macOS), which stb_truetype
renders at their default instance only. Heavier weights are made by
horizontally dilating the coverage, the same trick FreeType's
FT_Bitmap_Embolden uses. If a real bold file exists it is used instead.
*/

import "core:os"
import "core:math"
import "core:unicode/utf8"
import ttf "vendor:stb/truetype"
import gl "vendor:OpenGL"

Font   :: enum u8 { Sans, Mono }
Weight :: enum u8 { Regular, Medium, Semibold, Bold }

Text_Style :: struct {
	size:   f32,
	weight: Weight,
	font:   Font,
	cell:   f32, // when set, every character advances this much: a grid, as a terminal draws
	// When set, the text is laid out and drawn zoom times bigger, from its
	// glyphs at size scaled. For text whose size is animating: at each
	// frame's own size every glyph would be rasterized again, every frame.
	// Scaled glyphs are a little soft, so set it only while it moves.
	zoom:   f32,
}

@(private)
zoom_of :: #force_inline proc(st: Text_Style) -> f32 { return st.zoom if st.zoom > 0 else 1 }

@(private) Face :: struct {
	info:        ttf.fontinfo,
	data:        []u8,
	em:          f32, // 1 / units_per_em
	ascent:      f32, // in em
	descent:     f32,
	cap_height:  f32,
	ascii_glyph: [128]i32,
	ascii_adv:   [128]f32, // in em
	kern:        []i16,    // lazily filled 96x96 ASCII kerning, KERN_UNKNOWN until asked
	native:      bool,     // drawn by the OS text engine (see font_darwin.odin), no stb data
	fallback:    bool,     // native, and the font the OS picked for runes the others lack
	font:        Font,
	weight:      Weight,
}

// A native face at one size. The OS picks the optical size and tracking for
// the point size, so advances are per size rather than per em.
@(private) Sized :: struct {
	handle: rawptr,       // OS font object at the logical size
	attrs:  rawptr,
	scale:  f32,          // physical pixels per point
	adv:    [128]f32,     // px, -1 until asked
	kern:   []i16,        // 96x96 pair adjustment in 1/64 px, KERN_UNKNOWN until asked
	wide:   map[rune]f32, // advances of non-ASCII runes
}

@(private) KERN_UNKNOWN :: max(i16)

@(private) Glyph :: struct {
	x, y, w, h: u16, // atlas rect
	xoff, yoff: i16, // offset of the bitmap from the pen at the baseline
}

@(private) ATLAS_SIZE :: 2048
@(private) SUBPIXEL   :: 3

@(private) Fonts :: struct {
	faces:      [dynamic]^Face,
	family:     [Font][Weight]int, // face index
	embolden:   [Font][Weight]f32, // in em
	fallbacks:  [dynamic]int, // face index per FALLBACK_PATHS entry loaded so far, -1 if missing
	glyphs:     map[u64]Glyph,
	runes:      map[u64]u64,       // (face, rune) -> (face, glyph) after fallback
	sized:      map[u64]^Sized,
	atlas:      u32,
	shelf:      [3]i32,            // x, y, height of the current row
	scratch:    [dynamic]u8,
	overflowed: bool,
}

@(private) F: Fonts

when ODIN_OS == .Darwin {
	@(private) SANS_PATHS     :: []string{"/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/HelveticaNeue.ttc"}
	@(private) SANS_BOLD      :: []string{}
	@(private) MONO_PATHS     :: []string{"/System/Library/Fonts/Menlo.ttc", "/System/Library/Fonts/SFNSMono.ttf"}
	@(private) FALLBACK_PATHS :: []string{"/System/Library/Fonts/Apple Symbols.ttf", "/Library/Fonts/Arial Unicode.ttf", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf"}
} else when ODIN_OS == .Windows {
	@(private) SANS_PATHS     :: []string{`C:\Windows\Fonts\segoeui.ttf`, `C:\Windows\Fonts\arial.ttf`}
	@(private) SANS_BOLD      :: []string{`C:\Windows\Fonts\seguisb.ttf`}
	@(private) MONO_PATHS     :: []string{`C:\Windows\Fonts\CascadiaMono.ttf`, `C:\Windows\Fonts\consola.ttf`}
	@(private) FALLBACK_PATHS :: []string{`C:\Windows\Fonts\seguisym.ttf`, `C:\Windows\Fonts\msyh.ttc`}
} else {
	@(private) SANS_PATHS     :: []string{"/usr/share/fonts/truetype/inter/Inter-Regular.ttf", "/usr/share/fonts/opentype/inter/Inter-Regular.otf", "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/TTF/DejaVuSans.ttf"}
	@(private) SANS_BOLD      :: []string{"/usr/share/fonts/truetype/noto/NotoSans-SemiBold.ttf"}
	@(private) MONO_PATHS     :: []string{"/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", "/usr/share/fonts/TTF/DejaVuSansMono.ttf"}
	@(private) FALLBACK_PATHS :: []string{"/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"}
}

@(private)
load_face :: proc(paths: []string, index: i32 = 0) -> int {
	for path in paths {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil do continue
		f := new(Face)
		f.data = data
		off := ttf.GetFontOffsetForIndex(raw_data(data), index)
		if off < 0 || !ttf.InitFont(&f.info, raw_data(data), off) {
			delete(data); free(f); continue
		}
		f.em = ttf.ScaleForMappingEmToPixels(&f.info, 1)
		asc, desc, gap: i32
		ttf.GetFontVMetrics(&f.info, &asc, &desc, &gap)
		f.ascent, f.descent = f32(asc) * f.em, f32(desc) * f.em
		x0, y0, x1, y1: i32
		if ttf.GetCodepointBox(&f.info, 'H', &x0, &y0, &x1, &y1) != 0 {
			f.cap_height = f32(y1) * f.em
		} else {
			f.cap_height = f.ascent * 0.7
		}
		for r in 0..<128 {
			g := ttf.FindGlyphIndex(&f.info, rune(r))
			adv, lsb: i32
			ttf.GetGlyphHMetrics(&f.info, g, &adv, &lsb)
			f.ascii_glyph[r] = g
			f.ascii_adv[r] = f32(adv) * f.em
		}
		f.kern = make([]i16, 96*96)
		for &k in f.kern do k = KERN_UNKNOWN
		append(&F.faces, f)
		return len(F.faces) - 1
	}
	return -1
}

@(private)
fonts_init :: proc() {
	gl.GenTextures(1, &F.atlas)
	atlas_reset()
	when NATIVE_TEXT {
		for font in Font do for weight in Weight {
			f := new(Face)
			f.native, f.font, f.weight = true, font, weight
			native_face_init(f)
			append(&F.faces, f)
			F.family[font][weight] = len(F.faces) - 1
		}
		return
	}
	sans := load_face(SANS_PATHS)
	assert(sans >= 0, "frost: no UI font found")
	mono := load_face(MONO_PATHS)
	if mono < 0 do mono = sans
	bold := load_face(SANS_BOLD)

	F.family[.Sans] = {.Regular = sans, .Medium = sans, .Semibold = sans, .Bold = sans}
	F.family[.Mono] = {.Regular = mono, .Medium = mono, .Semibold = mono, .Bold = mono}
	F.embolden[.Sans] = {.Regular = 0, .Medium = 0.022, .Semibold = 0.042, .Bold = 0.062}
	F.embolden[.Mono] = {.Regular = 0.018, .Medium = 0.03, .Semibold = 0.045, .Bold = 0.06} // SF Mono's default instance is Light
	if bold >= 0 {
		F.family[.Sans][.Semibold] = bold
		F.family[.Sans][.Bold] = bold
		F.embolden[.Sans][.Semibold] = 0
		F.embolden[.Sans][.Bold] = 0.02
	}
}

@(private)
sized_for :: proc(face: int, size_px: f32) -> ^Sized {
	key := u64(face) | u64(size_px * 4) << 8 | u64(transmute(u32)ctx.scale) << 32
	if sz, ok := F.sized[key]; ok do return sz
	f := F.faces[face]
	sz := new(Sized)
	sz.scale = ctx.scale
	native_sized_init(sz, f, size_px / ctx.scale)
	for &a in sz.adv do a = -1
	sz.kern = make([]i16, 96*96)
	// A monospace face has no pairs to ask about, and code is full of them.
	for &k in sz.kern do k = KERN_UNKNOWN if f.font != .Mono else 0
	F.sized[key] = sz
	return sz
}

@(private)
native_adv :: proc(sz: ^Sized, r: rune) -> f32 {
	if r < 128 {
		a := &sz.adv[r]
		if a^ < 0 do a^ = native_width(sz, {r})
		return a^
	}
	if a, ok := sz.wide[r]; ok do return a
	a := native_width(sz, {r})
	sz.wide[r] = a
	return a
}

// What the OS adds between a and b on top of their own advances: kerning.
@(private)
native_kern :: #force_inline proc(sz: ^Sized, a, b: rune) -> f32 {
	if a < 32 || a >= 128 || b < 32 || b >= 128 do return 0
	k := &sz.kern[(a-32)*96 + (b-32)]
	if k^ == KERN_UNKNOWN {
		k^ = i16(math.round((native_width(sz, {a, b}) - native_adv(sz, a) - native_adv(sz, b)) * 64))
	}
	return f32(k^) / 64
}

@(private)
atlas_reset :: proc() {
	gl.BindTexture(gl.TEXTURE_2D, F.atlas)
	gl.PixelStorei(gl.UNPACK_ALIGNMENT, 1)
	zero := make([]u8, ATLAS_SIZE * ATLAS_SIZE)
	defer delete(zero)
	gl.TexImage2D(gl.TEXTURE_2D, 0, i32(gl.R8), ATLAS_SIZE, ATLAS_SIZE, 0, gl.RED, gl.UNSIGNED_BYTE, raw_data(zero))
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	clear(&F.glyphs)
	F.shelf = {1, 1, 0}
}

// Resolves a rune to (face, glyph), walking the fallback fonts if the
// primary face does not have it.
@(private)
resolve_rune :: #force_inline proc(face: int, r: rune) -> (int, i32) {
	if r < 128 {
		g := F.faces[face].ascii_glyph[r]
		if g != 0 || r < 32 do return face, g
	}
	key := u64(face) << 32 | u64(u32(r))
	if v, ok := F.runes[key]; ok do return int(v >> 32), i32(u32(v))
	rf, rg := face, native_glyph(F.faces[face], r) if F.faces[face].native else ttf.FindGlyphIndex(&F.faces[face].info, r)
	if rg == 0 && F.faces[face].native { // the OS knows which of its fonts has it
		if fb := native_fallback(face, r); fb >= 0 do rf, rg = fb, native_glyph(F.faces[fb], r)
	}
	// Fallback fonts are big (Arial Unicode is 23 MB) and most text never
	// needs them, so each one loads only when the ones before it lack a glyph.
	paths := FALLBACK_PATHS
	for k := 0; rg == 0 && k < len(paths); k += 1 {
		if k == len(F.fallbacks) {
			i := load_face(paths[k:k+1])
			append(&F.fallbacks, i)
		}
		fb := F.fallbacks[k]
		if fb < 0 do continue
		if g := ttf.FindGlyphIndex(&F.faces[fb].info, r); g != 0 do rf, rg = fb, g
	}
	F.runes[key] = u64(rf) << 32 | u64(u32(rg))
	return rf, rg
}

@(private)
glyph_advance :: #force_inline proc(face: int, r: rune, g: i32) -> f32 {
	f := F.faces[face]
	if r < 128 && f.ascii_glyph[r] == g do return f.ascii_adv[r]
	adv, lsb: i32
	ttf.GetGlyphHMetrics(&f.info, g, &adv, &lsb)
	return f32(adv) * f.em
}

@(private)
kerning :: #force_inline proc(face: int, a, b: rune, ga, gb: i32) -> f32 {
	f := F.faces[face]
	if a >= 32 && a < 128 && b >= 32 && b < 128 {
		k := &f.kern[(a-32)*96 + (b-32)]
		if k^ == KERN_UNKNOWN do k^ = i16(ttf.GetGlyphKernAdvance(&f.info, ga, gb))
		return f32(k^) * f.em
	}
	return f32(ttf.GetGlyphKernAdvance(&f.info, ga, gb)) * f.em
}

@(private)
get_glyph :: proc(face: int, g: i32, size_px: f32, embolden_px: f32, sub: int, sz: ^Sized = nil) -> (Glyph, bool) {
	weight_q := u64(math.round(embolden_px * 8))
	key := u64(g) | u64(face) << 24 | u64(sub) << 32 | weight_q << 36 | u64(size_px * 4) << 44
	if gl, ok := F.glyphs[key]; ok do return gl, gl.w > 0

	f := F.faces[face]
	scale := size_px * f.em
	shift := f32(sub) / SUBPIXEL
	x0, y0, x1, y1: i32
	w, h: i32
	glyph: Glyph
	buf: []u8
	if f.native {
		w, h, x0, y0 = native_raster(sz, g, shift, &F.scratch)
		glyph = Glyph{xoff = i16(x0), yoff = i16(y0)}
		if w <= 0 || h <= 0 {
			F.glyphs[key] = glyph
			return glyph, false
		}
		buf = F.scratch[:]
	} else {
		ttf.GetGlyphBitmapBoxSubpixel(&f.info, g, scale, scale, shift, 0, &x0, &y0, &x1, &y1)
		extra := i32(math.ceil(embolden_px))
		w, h = x1 - x0 + extra, y1 - y0
		glyph = Glyph{xoff = i16(x0), yoff = i16(y0)}
		if w <= 0 || h <= 0 || ttf.IsGlyphEmpty(&f.info, g) {
			F.glyphs[key] = glyph
			return glyph, false
		}
		resize(&F.scratch, int(w * h))
		buf = F.scratch[:]
		for &b in buf do b = 0
		ttf.MakeGlyphBitmapSubpixel(&f.info, raw_data(buf), w - extra, h, w, scale, scale, shift, 0, g)
	}
	if embolden_px > 0 && !f.native {
		whole := int(embolden_px)
		frac := embolden_px - f32(whole)
		for y in 0..<int(h) {
			row := buf[y*int(w):][:w]
			for x := int(w) - 1; x >= 0; x -= 1 {
				v := f32(row[x])
				for k in 1..=whole do if x-k >= 0 do v = max(v, f32(row[x-k]))
				if frac > 0 && x-whole-1 >= 0 do v = max(v, f32(row[x-whole-1]) * frac)
				row[x] = u8(min(v, 255))
			}
		}
	}

	// Shelf packing with a pixel of padding so linear filtering never bleeds.
	if F.shelf[0] + w + 1 > ATLAS_SIZE {
		F.shelf = {1, F.shelf[1] + F.shelf[2] + 1, 0}
	}
	if F.shelf[1] + h + 1 > ATLAS_SIZE {
		F.overflowed = true
		return glyph, false
	}
	glyph.x, glyph.y, glyph.w, glyph.h = u16(F.shelf[0]), u16(F.shelf[1]), u16(w), u16(h)
	F.shelf[0] += w + 1
	F.shelf[2] = max(F.shelf[2], h)

	gl.BindTexture(gl.TEXTURE_2D, F.atlas)
	gl.PixelStorei(gl.UNPACK_ALIGNMENT, 1)
	gl.TexSubImage2D(gl.TEXTURE_2D, 0, i32(glyph.x), i32(glyph.y), w, h, gl.RED, gl.UNSIGNED_BYTE, raw_data(buf))
	F.glyphs[key] = glyph
	return glyph, true
}

// Physical pixel size a style renders at.
@(private)
style_px :: #force_inline proc(st: Text_Style) -> f32 {
	return math.round(st.size * ctx.scale * 2) / 2
}

// Iterates the runes of a string with their pen positions, in physical
// pixels relative to the start of the string. This is the one place that
// knows how text is laid out on a line; measuring, drawing and hit testing
// all go through it so they always agree.
@(private)
Text_Iter :: struct {
	text:     string,
	i:        int,
	face0:    int,
	size_px:  f32,
	emb_px:   f32,
	x:        f32,
	prev:     rune,
	prev_g:   i32,
	prev_f:   int,
	sz:       ^Sized, // set when face0 is native
	cell:     f32,    // fixed advance in physical pixels, or 0
	zoom:     f32,    // x and advances are zoom times those of the glyphs at size_px
}

@(private)
text_iter :: proc(text: string, st: Text_Style) -> Text_Iter {
	size_px := style_px(st)
	face0 := F.family[st.font][st.weight]
	return Text_Iter{
		text = text, face0 = face0, size_px = size_px,
		emb_px = F.embolden[st.font][st.weight] * size_px, prev = -1, prev_f = -1,
		sz = sized_for(face0, size_px) if F.faces[face0].native else nil,
		cell = st.cell * ctx.scale,
		zoom = zoom_of(st),
	}
}

// Returns the next rune, the byte index it starts at, its pen x and its advance.
@(private)
text_next :: #force_inline proc(it: ^Text_Iter) -> (r: rune, idx: int, x: f32, adv: f32, face: int, g: i32, ok: bool) {
	if it.i >= len(it.text) do return
	idx = it.i
	size: int
	b := it.text[it.i]
	if b < 0x80 {
		r, size = rune(b), 1
	} else {
		r, size = utf8.decode_rune_in_string(it.text[it.i:])
	}
	it.i += size
	if r == '\t' {
		face = it.face0
		adv = F.faces[face].ascii_adv[' '] * it.size_px * 4 * it.zoom
		x = it.x
		it.x += adv
		it.prev = -1
		return r, idx, x, adv, face, 0, true
	}
	face, g = resolve_rune(it.face0, r)
	if it.cell > 0 {
		adv = it.cell
	} else if F.faces[face].native {
		if face == it.face0 && it.prev >= 0 && it.prev_f == face do it.x += native_kern(it.sz, it.prev, r) * it.zoom
		adv = native_adv(it.sz if face == it.face0 else sized_for(face, it.size_px), r) * it.zoom
	} else {
		if it.prev >= 0 && it.prev_f == face {
			it.x += kerning(face, it.prev, r, it.prev_g, g) * it.size_px * it.zoom
		}
		adv = (glyph_advance(face, r, g) * it.size_px + (it.emb_px if it.sz == nil else 0)) * it.zoom
	}
	x = it.x
	it.x += adv
	it.prev, it.prev_g, it.prev_f = r, g, face
	return r, idx, x, adv, face, g, true
}

// Width of a single line of text in logical units.
measure_text :: proc(text: string, st: Text_Style) -> f32 {
	it := text_iter(text, st)
	for {
		_, _, _, _, _, _, ok := text_next(&it)
		if !ok do break
	}
	return it.x / ctx.scale
}

// Height of one line of text for a style, in logical units.
line_height :: proc(st: Text_Style) -> f32 {
	return math.ceil(st.size * zoom_of(st) * 1.4)
}

// The font's own line height for a style, ascent to descent, in logical
// units: what a terminal uses for its rows.
font_line_height :: proc(st: Text_Style) -> f32 {
	f := F.faces[F.family[st.font][st.weight]]
	return (f.ascent - f.descent) * style_px(st) * zoom_of(st) / ctx.scale
}

// Draws one line of text. pos is the top-left of a line box of height h; the
// text is optically centred in it on its cap height. Returns the width drawn.
@(private)
draw_text_raw :: proc(pos: [2]f32, h: f32, text: string, st: Text_Style, color: Color) -> f32 {
	s := ctx.scale
	it := text_iter(text, st)
	face0 := F.faces[it.face0]
	x0 := pos.x * s
	k := it.zoom
	baseline := (pos.y + h * 0.5) * s + face0.cap_height * it.size_px * k * 0.5
	if k == 1 do baseline = math.round(baseline)
	clip := R.clip
	for {
		r, _, x, _, face, g, ok := text_next(&it)
		if !ok do break
		if r <= ' ' do continue
		px := x0 + x
		if px > clip[2] do break
		// Zoomed, glyphs land between pixels anyway: one subpixel offset will do.
		ix := math.floor(px) if k == 1 else px
		sub := int((px - ix) * SUBPIXEL)
		sz := it.sz if face == it.face0 else sized_for(face, it.size_px) if F.faces[face].native else nil
		gl, has := get_glyph(face, g, it.size_px, 0 if it.sz != nil else it.emb_px, sub, sz)
		if !has do continue
		gx := ix + f32(gl.xoff) * k
		gy := baseline + f32(gl.yoff) * k
		gw, gh := f32(gl.w), f32(gl.h)
		INV :: 1.0 / f32(ATLAS_SIZE)
		push_prim(Prim{
			kind = .Glyph,
			a = {gx, gy, gx + gw * k, gy + gh * k},
			uv = {f32(gl.x) * INV, f32(gl.y) * INV, (f32(gl.x) + gw) * INV, (f32(gl.y) + gh) * INV},
			color = color,
		}, {gx, gy, gx + gw * k, gy + gh * k})
	}
	return it.x / s
}

// Byte index of the caret position closest to x (logical, relative to the
// start of the text).
text_index_at :: proc(text: string, st: Text_Style, x: f32) -> int {
	it := text_iter(text, st)
	px := x * ctx.scale
	for {
		_, idx, gx, adv, _, _, ok := text_next(&it)
		if !ok do break
		if px < gx + adv * 0.5 do return idx
	}
	return len(text)
}

// Logical x offset of the caret before byte index idx.
text_x_of :: proc(text: string, st: Text_Style, idx: int) -> f32 {
	it := text_iter(text[:min(idx, len(text))], st)
	for {
		_, _, _, _, _, _, ok := text_next(&it)
		if !ok do break
	}
	return it.x / ctx.scale
}

Text_Line :: struct {
	start, end: int, // byte range, end excludes the newline/space it broke at
	width:      f32,
}

// Greedy word wrap. Lines are allocated with the temp allocator.
wrap_text :: proc(text: string, st: Text_Style, max_w: f32, allocator := context.temp_allocator) -> []Text_Line {
	lines := make([dynamic]Text_Line, 0, 8, allocator)
	maxpx := max_w * ctx.scale
	start := 0
	for start <= len(text) {
		it := text_iter(text[start:], st)
		last_space := -1
		space_x: f32
		end := len(text)
		width: f32
		next := len(text) + 1
		for {
			r, idx, x, adv, _, _, ok := text_next(&it)
			if !ok { width = it.x; break }
			if r == '\n' {
				end, width, next = start + idx, x, start + idx + 1
				break
			}
			if r == ' ' { last_space, space_x = idx, x }
			if x + adv > maxpx && idx > 0 {
				if last_space > 0 {
					end, width, next = start + last_space, space_x, start + last_space + 1
				} else {
					end, width, next = start + idx, x, start + idx
				}
				break
			}
		}
		append(&lines, Text_Line{start, end, width / ctx.scale})
		if next > len(text) do break
		start = next
	}
	return lines[:]
}

// Wrapping the same text at the same width gives the same lines, so long
// documents and chat logs wrap each paragraph once, not once per frame.
@(private) Wrap_Entry :: struct { lines: []Text_Line, used: u64 }
@(private) wrap_cache: map[u64]Wrap_Entry

wrap_text_cached :: proc(text: string, st: Text_Style, max_w: f32) -> []Text_Line {
	h := u64(uintptr(raw_data(text))) * 0x9E3779B97F4A7C15
	h = (h ~ u64(len(text))) * 0xC2B2AE3D27D4EB4F
	h = (h ~ u64(transmute(u32)max_w) ~ u64(transmute(u32)st.size) << 32) * 0xFF51AFD7ED558CCD
	h ~= u64(st.weight) << 8 | u64(st.font) << 12 | u64(transmute(u32)ctx.scale) << 16
	h = (h ~ u64(transmute(u32)st.zoom)) * 0x9E3779B97F4A7C15
	if e, ok := &wrap_cache[h]; ok {
		e.used = ctx.frame
		return e.lines
	}
	lines := wrap_text(text, st, max_w, context.allocator)
	wrap_cache[h] = {lines, ctx.frame}
	if len(wrap_cache) > 8192 {
		for k, e in wrap_cache {
			if e.used + 120 < ctx.frame {
				delete(e.lines)
				delete_key(&wrap_cache, k)
			}
		}
	}
	return lines
}
