package frost

/*
The renderer: every shape is one instance of a 4-vertex strip, evaluated as a
signed distance field in the fragment shader. One shader, one buffer upload,
and one draw call per frame, plus one for each texture images bring in. Rects
with per-corner radii, borders and vertical gradients, Gaussian box shadows,
round-capped line segments, glyphs, images and plain triangles all go through
the same Prim struct.

Nothing in here knows about widgets, and it needs nothing but OpenGL.
*/

import gl "vendor:OpenGL"

when ODIN_OS == .JS {
	@(private) SHADER_PREAMBLE :: "#version 300 es\nprecision highp float;\n"
} else {
	@(private) SHADER_PREAMBLE :: "#version 410 core\n"
}

Color :: [4]u8

Prim_Kind :: enum u32 {
	Rect     = 0, // a: x0,y0,x1,y1  b: radii tl,tr,br,bl
	Glyph    = 1, // a: x0,y0,x1,y1  uv: atlas rect
	Image    = 2, // a: x0,y0,x1,y1  b: radii  uv: texture rect  border: 1 if the texture is sRGB
	Segment  = 3, // a: p0,p1        b.x: width
	Triangle = 4, // a: p0,p1        b.xy: p2   color: p0,p1  color2: p2
	Shadow   = 5, // a: x0,y0,x1,y1  b.x: radius b.y: sigma
}

Prim :: struct {
	a, b, uv, clip:        [4]f32,
	color, color2, bcolor: Color, // fill (top), fill (bottom), border
	border:                f32,
	kind:                  Prim_Kind,
}

Layer :: enum u8 { Base, Overlay, Tooltip, Debug }

// From primitive `start` of its layer on, images sample `texture`.
@(private) Image_Run :: struct { start: int, texture: u32 }

@(private) Renderer :: struct {
	prog:     u32,
	vao, vbo: u32,
	blank:    u32, // bound for images until one brings its own, so the sampler always has a texture
	layers:   [Layer][dynamic]Prim,
	runs:     [Layer][dynamic]Image_Run,
	layer:    Layer,
	clip:     [4]f32, // px, x0,y0,x1,y1
	count:    int,    // primitives in the last frame
}

@(private) R: Renderer

@(private)
VS :: `
layout(location=0) in vec4 i_a;
layout(location=1) in vec4 i_b;
layout(location=2) in vec4 i_uv;
layout(location=3) in vec4 i_clip;
layout(location=4) in vec4 i_color;
layout(location=5) in vec4 i_color2;
layout(location=6) in vec4 i_bcolor;
layout(location=7) in float i_border;
layout(location=8) in uint i_kind;

uniform vec2 u_screen;

out vec2 v_p;
out vec2 v_uv;
out vec4 v_color;
flat out vec4 v_bcolor;
flat out vec4 v_rect;
flat out vec4 v_radii;
flat out vec4 v_clip;
flat out vec4 v_uvr;
flat out float v_border;
flat out uint v_kind;

void main() {
	int vid = gl_VertexID;
	vec2 corner = vec2(float(vid & 1), float(vid >> 1));
	vec2 p;
	v_kind = i_kind;
	v_clip = i_clip;
	v_bcolor = i_bcolor;
	v_border = i_border;
	v_radii = i_b;
	v_color = i_color;
	v_uv = vec2(0.0);
	v_uvr = i_uv;
	// Quads are trimmed to their clip rect: what is clipped away costs
	// nothing, not even a discarded fragment. min/max rather than clamp,
	// which is undefined for an empty clip; that quad just has no area.
	vec2 clo = i_clip.xy, chi = i_clip.zw;
	if (i_kind == 0u || i_kind == 2u) {
		vec2 lo = i_a.xy, hi = i_a.zw;
		v_rect = vec4((lo + hi) * 0.5, (hi - lo) * 0.5);
		p = min(max(mix(lo - 1.0, hi + 1.0, corner), clo), chi);
		vec2 t = (p - lo) / max(hi - lo, vec2(1e-3));
		v_uv = mix(i_uv.xy, i_uv.zw, t);
		v_color = mix(i_color, i_color2, clamp(t.y, 0.0, 1.0));
	} else if (i_kind == 1u) {
		p = min(max(mix(i_a.xy, i_a.zw, corner), clo), chi);
		v_uv = mix(i_uv.xy, i_uv.zw, (p - i_a.xy) / max(i_a.zw - i_a.xy, vec2(1e-3)));
	} else if (i_kind == 5u) {
		vec2 lo = i_a.xy, hi = i_a.zw;
		float pad = i_b.y * 3.0 + 1.0;
		v_rect = vec4((lo + hi) * 0.5, (hi - lo) * 0.5);
		p = min(max(mix(lo - pad, hi + pad, corner), clo), chi);
	} else if (i_kind == 3u) {
		vec2 a = i_a.xy, b = i_a.zw;
		float w = max(i_b.x, 1.0) * 0.5 + 1.0;
		vec2 d = b - a;
		float len = length(d);
		vec2 dir = len > 1e-4 ? d / len : vec2(1.0, 0.0);
		vec2 n = vec2(-dir.y, dir.x);
		p = a + dir * mix(-w, len + w, corner.x) + n * mix(-w, w, corner.y);
		if (dir.x == 0.0 || dir.y == 0.0) p = min(max(p, clo), chi); // a slanted one would bend
		v_rect = vec4(a, b);
	} else {
		p = vid == 0 ? i_a.xy : vid == 1 ? i_a.zw : i_b.xy;
		v_color = vid >= 2 ? i_color2 : i_color;
	}
	v_p = p;
	gl_Position = vec4(p / u_screen * vec2(2.0, -2.0) + vec2(-1.0, 1.0), 0.0, 1.0);
}
`

@(private)
FS :: `
in vec2 v_p;
in vec2 v_uv;
in vec4 v_color;
flat in vec4 v_bcolor;
flat in vec4 v_rect;
flat in vec4 v_radii;
flat in vec4 v_clip;
flat in vec4 v_uvr;
flat in float v_border;
flat in uint v_kind;

uniform sampler2D u_atlas;
uniform sampler2D u_image;

out vec4 frag;

float sd_rrect(vec2 p, vec2 h, vec4 r) {
	float rr = p.x > 0.0 ? (p.y > 0.0 ? r.z : r.y) : (p.y > 0.0 ? r.w : r.x);
	vec2 q = abs(p) - h + rr;
	return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rr;
}

// Evan Wallace's closed-form Gaussian blur of a rounded box.
vec2 erf2(vec2 x) {
	vec2 s = sign(x), a = abs(x);
	x = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
	x *= x;
	return s - s / (x * x);
}
float gauss(float x, float sigma) {
	return exp(-(x * x) / (2.0 * sigma * sigma)) / (2.5066283 * sigma);
}
float shadow_x(float x, float y, float sigma, float corner, vec2 half_size) {
	float delta = min(half_size.y - corner - abs(y), 0.0);
	float curved = half_size.x - corner + sqrt(max(0.0, corner * corner - delta * delta));
	vec2 integral = 0.5 + 0.5 * erf2((x + vec2(-curved, curved)) * (0.70710678 / sigma));
	return integral.y - integral.x;
}
float rounded_box_shadow(vec2 half_size, vec2 p, float sigma, float corner) {
	float low = p.y - half_size.y;
	float high = p.y + half_size.y;
	float start = clamp(-3.0 * sigma, low, high);
	float end = clamp(3.0 * sigma, low, high);
	float step = (end - start) / 4.0;
	float y = start + step * 0.5;
	float value = 0.0;
	for (int i = 0; i < 4; i++) {
		value += shadow_x(p.x, p.y - y, sigma, corner, half_size) * gauss(y, sigma) * step;
		y += step;
	}
	return value;
}

void main() {
	if (v_p.x < v_clip.x || v_p.y < v_clip.y || v_p.x > v_clip.z || v_p.y > v_clip.w) discard;
	vec4 c = v_color;
	vec4 o;
	if (v_kind == 0u) {
		float d = sd_rrect(v_p - v_rect.xy, v_rect.zw, v_radii);
		float cov = clamp(0.5 - d, 0.0, 1.0);
		vec4 fill = vec4(c.rgb * c.a, c.a);
		if (v_border > 0.0) {
			float inner = clamp(0.5 - (d + v_border), 0.0, 1.0);
			// The border is composited over the fill, so a translucent
			// border tints whatever the box is filled with.
			vec4 bc = vec4(v_bcolor.rgb * v_bcolor.a, v_bcolor.a);
			fill = mix(bc + fill * (1.0 - bc.a), fill, inner);
		}
		o = fill * cov;
	} else if (v_kind == 1u) {
		float a = texture(u_atlas, v_uv).r;
		// Blending happens in sRGB space, which makes dark-on-light text
		// heavy and light-on-dark text thin. Pull the coverage curve the
		// other way depending on how bright the text is.
		float lum = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
		a = pow(a, mix(1.25, 0.82, lum));
		o = vec4(c.rgb, 1.0) * (c.a * a);
	} else if (v_kind == 2u) {
		float d = sd_rrect(v_p - v_rect.xy, v_rect.zw, v_radii);
		float cov = clamp(0.5 - d, 0.0, 1.0);
		vec4 t = texture(u_image, clamp(v_uv, min(v_uvr.xy, v_uvr.zw), max(v_uvr.xy, v_uvr.zw)));
		// An sRGB texture samples as linear light, but frost blends in
		// sRGB space: encode it back.
		if (v_border > 0.0) t.rgb = mix(t.rgb * 12.92, 1.055 * pow(t.rgb, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, t.rgb));
		t *= c;
		o = vec4(t.rgb * t.a, t.a) * cov;
	} else if (v_kind == 3u) {
		vec2 a = v_rect.xy, b = v_rect.zw;
		vec2 pa = v_p - a, ba = b - a;
		float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
		float w = max(v_radii.x, 1.0);
		float d = length(pa - ba * h) - w * 0.5;
		float cov = clamp(0.5 - d, 0.0, 1.0) * min(v_radii.x, 1.0);
		o = vec4(c.rgb, 1.0) * (c.a * cov);
	} else if (v_kind == 5u) {
		float s = rounded_box_shadow(v_rect.zw, v_p - v_rect.xy, max(v_radii.y, 0.5), v_radii.x);
		o = vec4(c.rgb, 1.0) * (c.a * s);
	} else {
		o = vec4(c.rgb * c.a, c.a);
	}
	if (o.a <= 0.0) discard;
	frag = o;
}
`

@(private)
renderer_init :: proc() {
	prog, ok := gl.load_shaders_source(SHADER_PREAMBLE + VS, SHADER_PREAMBLE + FS)
	assert(ok, "frost: shader failed to compile")
	R.prog = prog
	gl.UseProgram(prog)
	gl.Uniform1i(gl.GetUniformLocation(prog, "u_image"), 1) // the atlas is on unit 0
	white := [4]u8{255, 255, 255, 255}
	gl.GenTextures(1, &R.blank)
	gl.BindTexture(gl.TEXTURE_2D, R.blank)
	gl.TexImage2D(gl.TEXTURE_2D, 0, i32(gl.RGBA8), 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, &white)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	gl.GenVertexArrays(1, &R.vao)
	gl.BindVertexArray(R.vao)
	gl.GenBuffers(1, &R.vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, R.vbo)
	for i in u32(0)..=8 {
		gl.EnableVertexAttribArray(i)
		gl.VertexAttribDivisor(i, 1)
	}
}

// Points the instance attributes at the primitives from `first` on. GL 4.1
// has no base instance, so this is how a draw starts mid-buffer.
@(private)
attribs_from :: proc(first: int) {
	S :: i32(size_of(Prim))
	base := uintptr(first * size_of(Prim))
	for i in 0..<4 { // a, b, uv, clip
		gl.VertexAttribPointer(u32(i), 4, gl.FLOAT, false, S, base + uintptr(i) * size_of([4]f32))
	}
	gl.VertexAttribPointer(4, 4, gl.UNSIGNED_BYTE, true, S, base + offset_of(Prim, color))
	gl.VertexAttribPointer(5, 4, gl.UNSIGNED_BYTE, true, S, base + offset_of(Prim, color2))
	gl.VertexAttribPointer(6, 4, gl.UNSIGNED_BYTE, true, S, base + offset_of(Prim, bcolor))
	gl.VertexAttribPointer(7, 1, gl.FLOAT, false, S, base + offset_of(Prim, border))
	gl.VertexAttribIPointer(8, 1, gl.UNSIGNED_INT, S, base + offset_of(Prim, kind))
}

@(private)
renderer_begin :: proc(screen_px: [2]f32) {
	for &l in R.layers do clear(&l)
	for &r in R.runs do clear(&r)
	R.layer = .Base
	R.clip = {0, 0, screen_px.x, screen_px.y}
}

// Emits one primitive into the current layer, clipped by the current clip
// rect. Fully clipped primitives are dropped here, before they cost anything.
@(private)
push_prim :: #force_inline proc(p: Prim, bounds: [4]f32) {
	c := R.clip
	if bounds[2] < c[0] || bounds[3] < c[1] || bounds[0] > c[2] || bounds[1] > c[3] do return
	p := p
	p.clip = c
	append(&R.layers[R.layer], p)
}

// push_prim, but clipped to clip as well.
@(private)
push_prim_clipped :: proc(p: Prim, bounds, clip: [4]f32) {
	saved := R.clip
	c := saved
	R.clip = {max(c[0], clip[0]), max(c[1], clip[1]), min(c[2], clip[2]), min(c[3], clip[3])}
	if R.clip[0] < R.clip[2] && R.clip[1] < R.clip[3] do push_prim(p, bounds)
	R.clip = saved
}

// push_prim, leaving out the middle: the prim is drawn as up to four bands
// of bounds around hole. Where a prim draws nothing, or what is drawn there
// is covered anyway, the hole is pixels not shaded.
@(private)
push_hollow :: proc(p: Prim, bounds, hole: [4]f32) {
	h := [4]f32{max(hole[0], bounds[0]), max(hole[1], bounds[1]), min(hole[2], bounds[2]), min(hole[3], bounds[3])}
	if h[2] <= h[0] || h[3] <= h[1] {
		push_prim(p, bounds)
		return
	}
	push_prim_clipped(p, bounds, {bounds[0], bounds[1], bounds[2], h[1]}) // above
	push_prim_clipped(p, bounds, {bounds[0], h[3], bounds[2], bounds[3]}) // below
	push_prim_clipped(p, bounds, {bounds[0], h[1], h[0], h[3]})           // left
	push_prim_clipped(p, bounds, {h[2], h[1], bounds[2], h[3]})           // right
}

@(private)
push_image_prim :: proc(p: Prim, bounds: [4]f32, texture: u32) {
	runs := &R.runs[R.layer]
	if len(runs) == 0 || runs[len(runs)-1].texture != texture {
		append(runs, Image_Run{len(R.layers[R.layer]), texture})
	}
	push_prim(p, bounds)
}

// Draws the frame: the layers back to front, as one buffer, in one call per
// image texture.
@(private)
renderer_flush :: proc(screen_px: [2]f32, clear_color: Color, atlas: u32) {
	gl.Viewport(0, 0, i32(screen_px.x), i32(screen_px.y))
	gl.ClearColor(f32(clear_color.r)/255, f32(clear_color.g)/255, f32(clear_color.b)/255, 1)
	gl.Clear(gl.COLOR_BUFFER_BIT)

	R.count = 0
	for l in R.layers do R.count += len(l)

	// Whatever else draws with this context (drawjoy, say) may have left
	// these on; frost needs them off.
	gl.Disable(gl.DEPTH_TEST)
	gl.Disable(gl.CULL_FACE)
	gl.Disable(gl.SCISSOR_TEST)
	when ODIN_OS != .JS do gl.Disable(gl.FRAMEBUFFER_SRGB)

	gl.UseProgram(R.prog)
	gl.BindVertexArray(R.vao)
	gl.BindBuffer(gl.ARRAY_BUFFER, R.vbo)
	gl.Enable(gl.BLEND)
	gl.BlendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
	gl.Uniform2f(gl.GetUniformLocation(R.prog, "u_screen"), screen_px.x, screen_px.y)
	gl.ActiveTexture(gl.TEXTURE0)
	gl.BindTexture(gl.TEXTURE_2D, atlas)

	gl.BufferData(gl.ARRAY_BUFFER, R.count * size_of(Prim), nil, gl.STREAM_DRAW)
	offset := 0
	for l in R.layers {
		if len(l) > 0 do gl.BufferSubData(gl.ARRAY_BUFFER, offset, len(l) * size_of(Prim), raw_data(l))
		offset += len(l) * size_of(Prim)
	}

	draw :: proc(from, to: int) {
		if to <= from do return
		attribs_from(from)
		gl.DrawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, i32(to - from))
	}
	// Split the draw where the image texture changes.
	first, base := 0, 0
	gl.ActiveTexture(gl.TEXTURE1)
	gl.BindTexture(gl.TEXTURE_2D, R.blank)
	for l in Layer {
		for run in R.runs[l] {
			draw(first, base + run.start)
			first = max(first, base + run.start)
			gl.BindTexture(gl.TEXTURE_2D, run.texture)
		}
		base += len(R.layers[l])
	}
	gl.ActiveTexture(gl.TEXTURE0)
	draw(first, R.count)
}
