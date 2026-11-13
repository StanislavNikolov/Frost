package viewport

/*
A drawjoy 3D scene inside a frost UI. drawjoy draws into a render target,
frost shows its texture with draw_image, so the view is clipped, rounded and
covered by menus like any other part of the UI. Drag the view to orbit.
*/

import ui "../../frost"
import dj "../../../042-drawjoy/drawjoy"
import "core:math"
import "core:math/linalg"

view:   dj.Render_Target
rect:   ui.Rect // where the view is on screen, from the frame proc
scene:  dj.Scene
sphere: dj.GPUMesh
floor:  dj.GPUMesh
box:    dj.GPUMesh // drawjoy's own cube has debug colors on its corners
drag:   [2]f32

yaw:      f32 = 0.6
pitch:    f32 = 0.45
distance: f32 = 9
count  := 5
shape:    int

main :: proc() {
	ui.run("frost + drawjoy", frame, 1100, 720, init, render_view)
}

init :: proc() {
	dj.init()
	view = dj.make_render_target({1, 1})
	sphere = dj.make_sphere_mesh(32, 16)
	floor = dj.upload_mesh({
		positions = {{-1, 0, -1}, {-1, 0, 1}, {1, 0, 1}, {1, 0, -1}},
		normals   = {{0, 1, 0}, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}},
		faces     = {{0, 1, 2}, {0, 2, 3}},
	})

	// A unit cube with flat normals, one quad per face. Each side is its
	// normal and two axes in the face whose cross product is the normal.
	positions, normals: [dynamic][3]f32
	faces: [dynamic][3]u16
	SIDES :: [6][3][3]f32{
		{{ 1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {{-1, 0, 0}, {0, 0, 1}, {0, 1, 0}},
		{{ 0, 1, 0}, {0, 0, 1}, {1, 0, 0}}, {{ 0,-1, 0}, {1, 0, 0}, {0, 0, 1}},
		{{ 0, 0, 1}, {1, 0, 0}, {0, 1, 0}}, {{ 0, 0,-1}, {0, 1, 0}, {1, 0, 0}},
	}
	for side in SIDES {
		n, u, v := side[0], side[1], side[2]
		i := u16(len(positions))
		for c in ([4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) {
			append(&positions, (n + u * c.x + v * c.y) * 0.5)
			append(&normals, n)
		}
		append(&faces, [3]u16{i, i + 1, i + 2}, [3]u16{i, i + 2, i + 3})
	}
	box = dj.upload_mesh({positions = positions[:], normals = normals[:], faces = faces[:]})
	delete(positions); delete(normals); delete(faces)
}

frame :: proc() {
	@(static) spin := true
	if ui.panel(.Left, 240) {
		ui.label("Scene", .Heading)
		ui.segmented(&shape, {"Spheres", "Cubes"}, w = ui.FILL)
		ui.slider_int("Objects", &count, 1, 12)
		ui.slider("Distance", &distance, 4, 20, format = "%.1f")
		ui.toggle("Spin", &spin)
		ui.spacer()
		ui.paragraph("The view is a texture drawn by drawjoy. Open the menu over it, or drag it to orbit.", .Muted)
	}
	if ui.column(w = ui.FILL, h = ui.FILL, pad = 16) {
		if ui.row() {
			ui.label("Viewport", .Title)
			ui.spacer()
			if ui.menu("View", .Eye, .Default) {
				if ui.menu_item("Front") do yaw, pitch = 0, 0.2
				if ui.menu_item("Top") do yaw, pitch = 0, 1.5
				if ui.menu_item("Reset") do yaw, pitch, distance = 0.6, 0.45, 9
			}
		}
		if ui.card(pad = 0, h = ui.FILL) {
			rect = ui.place({0, 0}, ui.FILL, ui.FILL)
			res := ui.interact(ui.make_id(#location()), rect)
			if res.down && !res.pressed {
				d := ui.ctx.mouse - drag
				yaw -= d.x * 0.01
				pitch = clamp(pitch + d.y * 0.01, 0.05, 1.5)
			}
			drag = ui.ctx.mouse
			ui.draw_image(view.color, rect, uv = {0, 1, 1, 0}, radius = ui.ctx.theme.radius_lg, srgb = true)
		}
	}
	if spin {
		yaw += ui.ctx.dt * 0.4
		ui.request_redraw()
	}
}

// Once per frame drawn, after the frame proc has settled on where the view is.
render_view :: proc() {
	s := ui.ctx.scale
	size := [2]i32{i32(rect.w * s), i32(rect.h * s)}
	dj.resize_render_target(&view, size)

	t := ui.ctx.theme
	scene.light_pos = {-8, 14, 6}
	scene.shadow_extent = 8
	scene.sky_color = {0.75, 0.8, 0.95}
	scene.ground_color = {0.35, 0.32, 0.3}
	scene.material.spec_exponent = 48
	dj.scene_add(&scene, floor, linalg.matrix4_scale([3]f32{6, 1, 6}), dj.GRAY_300)
	for i in 0..<count {
		a := f32(i) / f32(count) * 2 * math.PI
		p := [3]f32{math.cos(a) * 3, 0.6, math.sin(a) * 3}
		color := t.series[i % len(t.series)]
		mesh := sphere if shape == 0 else box
		k: f32 = 0.6 if shape == 0 else 1.1
		p.y = k if shape == 0 else k / 2
		dj.scene_add(&scene, mesh, linalg.matrix4_from_trs(p, linalg.quaternion_angle_axis_f32(a, {0, 1, 0}), [3]f32{k, k, k}), color)
	}

	cam := dj.Camera3D{
		position = distance * [3]f32{math.cos(pitch) * math.sin(yaw), math.sin(pitch), math.cos(pitch) * math.cos(yaw)},
		target   = {0, 0.5, 0},
		fovy     = 0.8,
		up       = {0, 1, 0},
	}
	bg := t.surface
	dj.begin_render_target(&view)
	dj.begin_draw_3d({f32(bg.r), f32(bg.g), f32(bg.b), 255} / 255)
	dj.draw_scene(cam, {f32(size.x), f32(size.y)}, &scene)
	dj.end_render_target(&view)
}
