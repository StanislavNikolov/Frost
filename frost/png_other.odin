#+build !darwin
package frost

import stbi "vendor:stb/image"

// Writes top-down RGBA pixels as a PNG file.
@(private)
save_png :: proc(path: cstring, w, h: i32, rgba: []u8) {
	stbi.write_png(path, w, h, 4, raw_data(rgba), w * 4)
}
