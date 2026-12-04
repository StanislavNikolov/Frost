#+build !darwin
package frost

// No OS text engine here: stb_truetype draws everything (see font.odin).
@(private) NATIVE_TEXT :: false

@(private) native_face_init  :: proc(f: ^Face) {}
@(private) native_sized_init :: proc(sz: ^Sized, f: ^Face, points: f32) {}
@(private) native_fallback   :: proc(face: int, r: rune) -> int { return -1 }
@(private) native_glyph      :: proc(f: ^Face, r: rune) -> i32 { return 0 }
@(private) native_width      :: proc(sz: ^Sized, runes: []rune) -> f32 { return 0 }
@(private) native_raster     :: proc(sz: ^Sized, g: i32, shift: f32, buf: ^[dynamic]u8) -> (w, h, xoff, yoff: i32) { return }
