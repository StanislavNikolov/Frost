#+build darwin
package frost

import "base:intrinsics"
import "core:fmt"
import "core:c/libc"
import NS "vendor:darwin/AppKit"

// For FROST_SCRIPT's winshot: the real window, title bar and all, through
// screencapture (needs the screen recording permission).
@(private)
platform_window_shot :: proc(path: string) {
	n := intrinsics.objc_send(NS.Integer, ctx.window.os_window, "windowNumber")
	libc.system(fmt.ctprintf("screencapture -o -x -l %d '%s'", n, path))
}

@(private)
platform_window_number :: proc() -> int {
	return int(intrinsics.objc_send(NS.Integer, ctx.window.os_window, "windowNumber"))
}
