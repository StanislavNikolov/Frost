#+build !darwin
package frost

@(private) platform_window_shot :: proc(path: string) {}
@(private) platform_window_number :: proc() -> int { return 0 }
