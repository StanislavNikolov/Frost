#+build darwin
package frost

// Screenshots are encoded by ImageIO, about 8x faster than stb_image_write
// (27 vs 210 ms for a 2240x1480 window).

import CF "core:sys/darwin/CoreFoundation"
import CG "core:sys/darwin/CoreGraphics"

foreign import IIO "system:ImageIO.framework"

@(private, default_calling_convention="c")
foreign IIO {
	CGImageDestinationCreateWithURL :: proc(url: CF.URLRef, type: CF.StringRef, count: uint, options: rawptr) -> rawptr ---
	CGImageDestinationAddImage      :: proc(dst: rawptr, image: CG.ImageRef, properties: rawptr) ---
	CGImageDestinationFinalize      :: proc(dst: rawptr) -> bool ---
}

// Writes top-down RGBA pixels as a PNG file.
@(private)
save_png :: proc(path: cstring, w, h: i32, rgba: []u8) {
	space    := CG.ColorSpaceCreateWithName(CG.ColorSpaceSRGB)
	provider := CG.DataProviderCreateWithData(nil, raw_data(rgba), len(rgba), nil)
	// Straight (not premultiplied) RGBA, as stb wrote it.
	image := CG.ImageCreate(uint(w), uint(h), 8, 32, uint(w) * 4, space, CG.BitmapInfo(CG.ImageAlphaInfo.Last),
	                        provider, nil, false, .Default)
	url := CF.URLCreateFromFileSystemRepresentation(nil, (^u8)(path), CF.Index(len(path)), false)
	if dst := CGImageDestinationCreateWithURL(url, CF.STR("public.png"), 1, nil); dst != nil {
		CGImageDestinationAddImage(dst, image, nil)
		CGImageDestinationFinalize(dst)
		CF.Release(dst)
	}
	CF.Release(url)
	CG.ImageRelease(image)
	CG.DataProviderRelease(provider)
	CG.ColorSpaceRelease(space)
}
