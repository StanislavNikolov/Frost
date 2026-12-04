package frost

// Stroke icons drawn on a 24x24 grid with the SDF line/arc primitives, so
// they are crisp at any size and take the text color like a font would.

import "core:math"

Icon :: enum u8 {
	None,
	Search, Plus, Minus, Close, Check, Chevron_Down, Chevron_Up, Chevron_Left, Chevron_Right,
	Menu, More, Settings, Sliders, File, Folder, Hash, Send, Bell, User, Users, Home,
	Bar_Chart, Activity, Grid, Pencil, Trash, Copy, Sun, Moon, Info, Warning, Star, Heart,
	Calendar, Clock, Download, Upload, Filter, Smile, Code, Terminal, Message, Inbox, Logout,
	Refresh, Arrow_Up, Arrow_Down, Arrow_Left, Arrow_Right, Lock, Eye, Mail, Sidebar, Zap,
	Globe, Play, Pause, Mic, Image, Database, Trending_Up, Trending_Down, Video, Circle, Dot,
	Attach, At, Layers, Box, Split, Split_Down,
}

@(private="file") I: struct { o: [2]f32, k: f32, w: f32, c: Color }

@(private="file") P :: #force_inline proc(x, y: f32) -> [2]f32 { return I.o + {x, y} * I.k }
@(private="file") L :: proc(x0, y0, x1, y1: f32) { draw_line(P(x0, y0), P(x1, y1), I.w, I.c) }
@(private="file") C :: proc(cx, cy, r: f32) { draw_ring(P(cx, cy), r * I.k + I.w / 2, I.w, I.c) }
@(private="file") D :: proc(cx, cy, r: f32) { draw_circle(P(cx, cy), r * I.k, I.c) }
@(private="file") A :: proc(cx, cy, r, a0, a1: f32) { draw_arc(P(cx, cy), r * I.k, a0 * math.RAD_PER_DEG, a1 * math.RAD_PER_DEG, I.w, I.c) }
@(private="file") B :: proc(x, y, w, h, r: f32) {
	hw := I.w / 2
	draw_box({I.o.x + x * I.k - hw, I.o.y + y * I.k - hw, w * I.k + I.w, h * I.k + I.w}, {}, r * I.k + hw, I.w, I.c)
}
@(private="file") Poly :: proc(pts: ..[2]f32) {
	for i in 1..<len(pts) do draw_line(P(pts[i-1].x, pts[i-1].y), P(pts[i].x, pts[i].y), I.w, I.c)
}
@(private="file") Fill :: proc(a, b, c: [2]f32) { draw_triangle(P(a.x, a.y), P(b.x, b.y), P(c.x, c.y), I.c) }

// Draws icon centered in r. stroke is in 24-grid units.
draw_icon :: proc(icon: Icon, r: Rect, color: Color, stroke: f32 = 2) {
	if icon == .None do return
	size := min(r.w, r.h)
	I.k = size / 24
	I.o = {r.x + (r.w - size) / 2, r.y + (r.h - size) / 2}
	I.w = max(stroke * I.k, 1 / ctx.scale)
	I.c = opacity_mul(color)
	switch icon {
	case .None:
	case .Search:        C(10.5, 10.5, 6.5); L(15.5, 15.5, 20, 20)
	case .Plus:          L(12, 5, 12, 19); L(5, 12, 19, 12)
	case .Minus:         L(5, 12, 19, 12)
	case .Close:         L(6.5, 6.5, 17.5, 17.5); L(17.5, 6.5, 6.5, 17.5)
	case .Check:         Poly({5, 12.5}, {9.5, 17}, {19, 7})
	case .Chevron_Down:  Poly({6, 9}, {12, 15}, {18, 9})
	case .Chevron_Up:    Poly({6, 15}, {12, 9}, {18, 15})
	case .Chevron_Left:  Poly({15, 6}, {9, 12}, {15, 18})
	case .Chevron_Right: Poly({9, 6}, {15, 12}, {9, 18})
	case .Menu:          L(4, 6, 20, 6); L(4, 12, 20, 12); L(4, 18, 20, 18)
	case .More:          D(5.5, 12, 1.6); D(12, 12, 1.6); D(18.5, 12, 1.6)
	case .Settings:
		C(12, 12, 3)
		C(12, 12, 7)
		for i in 0..<8 {
			a := f32(i) * math.PI / 4
			ca, sa := math.cos(a), math.sin(a)
			L(12 + ca * 7.5, 12 + sa * 7.5, 12 + ca * 9.5, 12 + sa * 9.5)
		}
	case .Sliders:
		L(4, 7, 20, 7); L(4, 17, 20, 17)
		D(15, 7, 2.6); D(9, 17, 2.6)
	case .File:
		Poly({14, 3}, {6.5, 3}, {5, 4.5}, {5, 19.5}, {6.5, 21}, {17.5, 21}, {19, 19.5}, {19, 8}, {14, 3})
		Poly({14, 3}, {14, 8}, {19, 8})
	case .Folder:
		Poly({3, 6.5}, {3, 18}, {4.5, 19.5}, {19.5, 19.5}, {21, 18}, {21, 10}, {19.5, 8.5}, {12, 8.5}, {10, 5.5}, {4.5, 5.5}, {3, 6.5})
	case .Hash:          L(9.5, 4, 7.5, 20); L(16.5, 4, 14.5, 20); L(4.5, 9, 20, 9); L(4, 15, 19.5, 15)
	case .Send:
		Poly({21, 3}, {14.5, 21}, {11, 13}, {3, 9.5}, {21, 3})
		L(21, 3, 11, 13)
	case .Bell:
		L(6, 16.5, 6, 10.5); A(12, 10.5, 6, 180, 360); L(18, 10.5, 18, 16.5)
		L(4.5, 17, 19.5, 17); A(12, 19, 2.2, 10, 170)
	case .User:
		C(12, 7.5, 4)
		Poly({5, 21}, {5, 19}); A(9, 19, 4, 180, 270); L(9, 15, 15, 15); A(15, 19, 4, 270, 360); Poly({19, 19}, {19, 21})
	case .Users:
		C(9, 7.5, 3.5)
		L(3, 20.5, 3, 18.5); A(7, 18.5, 4, 180, 270); L(7, 14.5, 11, 14.5); A(11, 18.5, 4, 270, 360); L(15, 18.5, 15, 20.5)
		A(16, 7.5, 3.5, -90, 90)
		L(21, 20.5, 21, 18.5); A(18, 18.5, 3, 270, 360)
	case .Home:
		Poly({3, 10.5}, {12, 3}, {21, 10.5})
		Poly({5.5, 9}, {5.5, 21}, {18.5, 21}, {18.5, 9})
		Poly({10, 21}, {10, 15}, {14, 15}, {14, 21})
	case .Bar_Chart:     Poly({3, 3}, {3, 21}, {21, 21}); L(8, 17, 8, 13); L(13, 17, 13, 6); L(18, 17, 18, 10)
	case .Activity:      Poly({3, 12}, {7, 12}, {10, 4.5}, {14, 19.5}, {17, 12}, {21, 12})
	case .Grid:          B(4, 4, 7, 7, 1.5); B(13, 4, 7, 7, 1.5); B(4, 13, 7, 7, 1.5); B(13, 13, 7, 7, 1.5)
	case .Pencil:
		Poly({16.5, 3.5}, {20.5, 7.5}, {8, 20}, {3.5, 20.5}, {4, 16}, {16.5, 3.5})
		L(14, 6, 18, 10)
	case .Trash:
		L(3.5, 6, 20.5, 6)
		Poly({5.5, 6}, {6.5, 20}, {7.5, 21}, {16.5, 21}, {17.5, 20}, {18.5, 6})
		Poly({9, 6}, {9, 3.5}, {15, 3.5}, {15, 6})
		L(10, 10.5, 10, 16.5); L(14, 10.5, 14, 16.5)
	case .Copy:
		B(9, 9, 12, 12, 2)
		Poly({15, 9}, {15, 4.5}, {13.5, 3}, {4.5, 3}, {3, 4.5}, {3, 13.5}, {4.5, 15}, {9, 15})
	case .Sun:
		C(12, 12, 4)
		for i in 0..<8 {
			a := f32(i) * math.PI / 4
			ca, sa := math.cos(a), math.sin(a)
			L(12 + ca * 7.5, 12 + sa * 7.5, 12 + ca * 9.5, 12 + sa * 9.5)
		}
	case .Moon:          A(16.5, 7.5, 6.36, 225, 45); A(12, 12, 9, 0, 270)
	case .Info:          C(12, 12, 9); L(12, 11, 12, 16.5); D(12, 7.8, 1.2)
	case .Warning:
		Poly({12, 3.5}, {21.5, 20}, {2.5, 20}, {12, 3.5})
		L(12, 9.5, 12, 13.5); D(12, 16.8, 1.15)
	case .Star:
		pts: [11][2]f32
		for i in 0..<10 {
			a := -math.PI / 2 + f32(i) * math.PI / 5
			rr: f32 = 9.5 if i % 2 == 0 else 4.2
			pts[i] = {12 + math.cos(a) * rr, 12.8 + math.sin(a) * rr}
		}
		pts[10] = pts[0]
		Poly(..pts[:])
	case .Heart:
		pts: [33][2]f32
		for i in 0..=32 {
			t := f32(i) / 32 * 2 * math.PI
			s := math.sin(t)
			x := 16 * s * s * s
			y := 13 * math.cos(t) - 5 * math.cos(2*t) - 2 * math.cos(3*t) - math.cos(4*t)
			pts[i] = {12 + x * 0.56, 11.5 - y * 0.56}
		}
		Poly(..pts[:])
	case .Calendar:      B(3, 5, 18, 16, 2); L(3, 10, 21, 10); L(8, 3, 8, 7); L(16, 3, 16, 7)
	case .Clock:         C(12, 12, 9); Poly({12, 7}, {12, 12}, {15.5, 14})
	case .Download:      L(12, 3, 12, 15); Poly({7, 10}, {12, 15}, {17, 10}); Poly({4, 15.5}, {4, 20}, {20, 20}, {20, 15.5})
	case .Upload:        L(12, 15, 12, 3); Poly({7, 8}, {12, 3}, {17, 8}); Poly({4, 15.5}, {4, 20}, {20, 20}, {20, 15.5})
	case .Filter:        Poly({3, 4}, {21, 4}, {14, 12.5}, {14, 19}, {10, 21}, {10, 12.5}, {3, 4})
	case .Smile:         C(12, 12, 9); A(12, 12, 5, 30, 150); D(9, 9.5, 1.2); D(15, 9.5, 1.2)
	case .Code:          Poly({8, 6.5}, {2.5, 12}, {8, 17.5}); Poly({16, 6.5}, {21.5, 12}, {16, 17.5})
	case .Terminal:      Poly({4.5, 17}, {10, 11.5}, {4.5, 6}); L(12, 18.5, 19.5, 18.5)
	case .Message:       B(3, 4, 18, 13, 3); Poly({7, 17}, {7, 21}, {12, 17})
	case .Inbox:
		Poly({21.5, 12}, {16, 12}, {14, 15}, {10, 15}, {8, 12}, {2.5, 12})
		Poly({5.5, 5}, {2.5, 12}, {2.5, 18}, {4, 19.5}, {20, 19.5}, {21.5, 18}, {21.5, 12}, {18.5, 5}, {5.5, 5})
	case .Logout:        Poly({9, 21}, {5, 21}, {3.5, 19.5}, {3.5, 4.5}, {5, 3}, {9, 3}); Poly({16, 17}, {21, 12}, {16, 7}); L(21, 12, 9, 12)
	case .Refresh:       A(12, 12, 8, -40, 270); Poly({20.5, 3.5}, {18.2, 7}, {14.5, 5.5})
	case .Arrow_Up:      L(12, 19, 12, 5); Poly({5.5, 11.5}, {12, 5}, {18.5, 11.5})
	case .Arrow_Down:    L(12, 5, 12, 19); Poly({5.5, 12.5}, {12, 19}, {18.5, 12.5})
	case .Arrow_Left:    L(19, 12, 5, 12); Poly({11.5, 5.5}, {5, 12}, {11.5, 18.5})
	case .Arrow_Right:   L(5, 12, 19, 12); Poly({12.5, 5.5}, {19, 12}, {12.5, 18.5})
	case .Lock:          B(4.5, 11, 15, 10, 2); L(8, 11, 8, 7.5); A(12, 7.5, 4, 180, 360); L(16, 7.5, 16, 11)
	case .Eye:           A(12, 15.64, 10.64, 200, 340); A(12, 8.36, 10.64, 20, 160); C(12, 12, 3)
	case .Mail:          B(3, 5, 18, 14, 2); Poly({3.5, 7}, {12, 13}, {20.5, 7})
	case .Sidebar:       B(3, 4, 18, 16, 2.5); L(9.5, 4, 9.5, 20)
	case .Zap:           Poly({13, 2.5}, {4, 14}, {12, 14}, {11, 21.5}, {20, 10}, {12, 10}, {13, 2.5})
	case .Globe:
		C(12, 12, 9); L(3, 12, 21, 12)
		pts: [25][2]f32
		for i in 0..=24 {
			t := f32(i) / 24 * 2 * math.PI
			pts[i] = {12 + 4.2 * math.cos(t), 12 + 9 * math.sin(t)}
		}
		Poly(..pts[:])
	case .Play:          Poly({7, 4.5}, {19, 12}, {7, 19.5}, {7, 4.5})
	case .Pause:         L(9, 5, 9, 19); L(15, 5, 15, 19)
	case .Mic:           B(9, 3, 6, 11, 3); A(12, 11, 7, 0, 180); L(12, 18, 12, 21.5)
	case .Image:         B(3, 4, 18, 16, 2); C(9, 9.5, 1.5); Poly({21, 15.5}, {16, 10.5}, {5, 20})
	case .Database:
		pts: [25][2]f32
		for i in 0..=24 {
			t := f32(i) / 24 * 2 * math.PI
			pts[i] = {12 + 8 * math.cos(t), 5.5 + 2.8 * math.sin(t)}
		}
		Poly(..pts[:])
		L(4, 5.5, 4, 18.5); L(20, 5.5, 20, 18.5)
		for y in ([]f32{12, 18.5}) {
			half: [13][2]f32
			for i in 0..=12 {
				t := f32(i) / 12 * math.PI
				half[i] = {12 + 8 * math.cos(t), y + 2.8 * math.sin(t)}
			}
			Poly(..half[:])
		}
	case .Trending_Up:   Poly({3, 17}, {9, 11}, {13, 15}, {21, 7}); Poly({15, 7}, {21, 7}, {21, 13})
	case .Trending_Down: Poly({3, 7}, {9, 13}, {13, 9}, {21, 17}); Poly({15, 17}, {21, 17}, {21, 11})
	case .Video:         B(2.5, 6.5, 13.5, 11, 2); Poly({16, 10.5}, {21.5, 7}, {21.5, 17}, {16, 13.5})
	case .Circle:        C(12, 12, 8.5)
	case .Dot:           D(12, 12, 4)
	case .Attach:        C(12, 12, 9); L(12, 8, 12, 16); L(8, 12, 16, 12)
	case .At:            C(12, 12, 3.8); A(12, 12, 9, -10, 330); L(15.8, 8.5, 15.8, 13.5); A(18.3, 13.5, 2.5, 0, 180)
	case .Layers:        Poly({12, 3}, {21.5, 8}, {12, 13}, {2.5, 8}, {12, 3}); Poly({2.5, 12.5}, {12, 17.5}, {21.5, 12.5}); Poly({2.5, 16.5}, {12, 21.5}, {21.5, 16.5})
	case .Box:           Poly({12, 2.5}, {20.5, 7}, {20.5, 17}, {12, 21.5}, {3.5, 17}, {3.5, 7}, {12, 2.5}); Poly({3.5, 7}, {12, 11.5}, {20.5, 7}); L(12, 11.5, 12, 21.5)
	case .Split:         B(3, 4, 18, 16, 2.5); L(12, 4, 12, 20)
	case .Split_Down:    B(3, 4, 18, 16, 2.5); L(3, 12, 21, 12)
	}
	_ = Fill
}
