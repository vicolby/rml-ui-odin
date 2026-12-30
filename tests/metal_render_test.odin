#+build darwin

package tests

import "core:c"
import "core:fmt"
import "core:testing"

import "../backends/headless"
import "../backends/metal"
import rml "../rmlui"

// Blending is done in 8-bit fixed point on the GPU and in float with rounding in the
// headless renderer and in expected_over, so results may differ by rounding.
BLEND_TOLERANCE :: 2

// Initialises an offscreen target and renderer, or reports a skip and returns false.
metal_setup :: proc(t: ^testing.T, target: ^metal.Target, renderer: ^metal.Renderer, width, height: int) -> bool {
	err := metal.target_init_offscreen(target, width, height)
	if err == .No_Device {
		fmt.println("SKIP: Metal rendering requires an available Metal device")
		return false
	}
	if !testing.expect_value(t, err, metal.Error.None) {
		return false
	}
	if !testing.expect_value(t, metal.renderer_init(renderer, target), metal.Error.None) {
		metal.target_destroy(target)
		return false
	}
	return true
}

metal_teardown :: proc(target: ^metal.Target, renderer: ^metal.Renderer) {
	metal.renderer_destroy(renderer)
	metal.target_destroy(target)
}

// Compiles an axis-aligned rectangle [x0, x1) x [y0, y1) of one premultiplied colour.
compile_rect :: proc(r: ^metal.Renderer, x0, y0, x1, y1: f32, colour: [4]u8) -> rml.Compiled_Geometry_Handle {
	vertices := [4]rml.Vertex{{position = {x0, y0}, colour = colour}, {position = {x1, y0}, colour = colour}, {position = {x1, y1}, colour = colour}, {position = {x0, y1}, colour = colour}}
	indices := [6]c.int{0, 1, 2, 0, 2, 3}
	return r.compile_geometry(r.user_data, vertices[:], indices[:])
}

// Premultiplied "source over" in the same arithmetic as the headless renderer.
expected_over :: proc(dst, src: [4]u8) -> (out: [4]u8) {
	inv := 1 - f32(src.a) / 255
	for k in 0 ..< 4 {
		out[k] = u8(clamp(f32(src[k]) + f32(dst[k]) * inv + 0.5, 0, 255))
	}
	return
}

pixels_close :: proc(a, b: [4]u8, tolerance: int) -> bool {
	for k in 0 ..< 4 {
		if abs(int(a[k]) - int(b[k])) > tolerance {
			return false
		}
	}
	return true
}

@(test)
test_metal_render_opaque_rect :: proc(t: ^testing.T) {
	WIDTH, HEIGHT :: 64, 48
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, WIDTH, HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	// Channel values k/255 survive the float clear colour exactly.
	clear := [4]u8{16, 32, 48, 255}
	red := [4]u8{255, 0, 0, 255}
	// The rectangle sits at the top left, so a flipped y axis puts it at the bottom.
	// Its geometry is at the origin and the translation moves it to [10, 30) x [5, 20).
	rect := compile_rect(&r, 0, 0, 20, 15, red)
	testing.expect(t, rect != 0)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, rect, {10, 5}, 0)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	testing.expect_value(t, r.draw_calls, 1)

	pixels: [WIDTH * HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	for y in 0 ..< HEIGHT {
		for x in 0 ..< WIDTH {
			want := red if x >= 10 && x < 30 && y >= 5 && y < 20 else clear
			if !testing.expectf(t, pixels[y * WIDTH + x] == want, "pixel (%d, %d): got %v, want %v", x, y, pixels[y * WIDTH + x], want) {
				return
			}
		}
	}

	// Releasing twice, or an unknown handle, and drawing a released handle are ignored.
	r.release_geometry(r.user_data, rect)
	r.release_geometry(r.user_data, rect)
	r.release_geometry(r.user_data, 12345)
	r.render_geometry(r.user_data, rect, {}, 0)
	testing.expect_value(t, len(r.geometries), 0)
}

@(test)
test_metal_render_translucent_overlap :: proc(t: ^testing.T) {
	WIDTH, HEIGHT :: 40, 30
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, WIDTH, HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	clear := [4]u8{16, 32, 48, 255}
	// Straight red and blue at alpha 128, premultiplied as RmlUi supplies them.
	red := [4]u8{128, 0, 0, 128}
	blue := [4]u8{0, 0, 128, 128}
	// red covers [4, 24) x [4, 20) and blue [14, 34) x [10, 26).
	a := compile_rect(&r, 4, 4, 24, 20, red)
	b := compile_rect(&r, 14, 10, 34, 26, blue)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, a, {}, 0)
	r.render_geometry(r.user_data, b, {}, 0)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}

	pixels: [WIDTH * HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	only_red := expected_over(clear, red)
	only_blue := expected_over(clear, blue)
	both := expected_over(only_red, blue)
	// The overlap must differ from both single layers, or the test proves nothing.
	testing.expect(t, !pixels_close(both, only_red, BLEND_TOLERANCE) && !pixels_close(both, only_blue, BLEND_TOLERANCE))

	check :: proc(t: ^testing.T, pixels: []([4]u8), x, y, width: int, want: [4]u8) {
		got := pixels[y * width + x]
		testing.expectf(t, pixels_close(got, want, BLEND_TOLERANCE), "pixel (%d, %d): got %v, want %v +-%d", x, y, got, want, BLEND_TOLERANCE)
	}
	check(t, pixels[:], 0, 0, WIDTH, clear)
	check(t, pixels[:], 8, 8, WIDTH, only_red)
	check(t, pixels[:], 30, 22, WIDTH, only_blue)
	// The overlap [14, 24) x [10, 20), including its first and last pixels.
	check(t, pixels[:], 14, 10, WIDTH, both)
	check(t, pixels[:], 19, 15, WIDTH, both)
	check(t, pixels[:], 23, 19, WIDTH, both)
	// Just outside each rectangle.
	check(t, pixels[:], 3, 4, WIDTH, clear)
	check(t, pixels[:], 24, 4, WIDTH, clear)
	check(t, pixels[:], 34, 26, WIDTH, clear)
	check(t, pixels[:], 33, 26, WIDTH, clear)
	check(t, pixels[:], 14, 9, WIDTH, only_red)
	check(t, pixels[:], 24, 10, WIDTH, only_blue)
}

@(test)
test_metal_render_unsupported_paths_do_not_crash :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, 8, 8) {
		return
	}
	defer metal_teardown(&target, &r)

	// Drawing outside a frame, empty and invalid meshes, textures, scissoring, clip masks
	// and transforms outside a frame.
	rect := compile_rect(&r, 0, 0, 4, 4, {255, 255, 255, 255})
	r.render_geometry(r.user_data, rect, {}, 0)
	testing.expect_value(t, r.draw_calls, 0)
	testing.expect_value(t, r.compile_geometry(r.user_data, nil, nil) != 0, true)
	bad_indices := [3]c.int{0, 1, 7}
	vertices := [3]rml.Vertex{}
	testing.expect_value(t, r.compile_geometry(r.user_data, vertices[:], bad_indices[:]), 0)
	texture, dimensions := r.load_texture(r.user_data, "missing.png")
	testing.expect_value(t, texture, 0)
	testing.expect_value(t, dimensions, rml.Vector2i{})
	pixel := [4]u8{1, 2, 3, 4}
	generated := r.generate_texture(r.user_data, pixel[:], {1, 1})
	testing.expect(t, generated != 0)
	r.release_texture(r.user_data, generated)
	r.release_texture(r.user_data, 99)
	r.enable_scissor_region(r.user_data, true)
	r.set_scissor_region(r.user_data, {})
	r.enable_scissor_region(r.user_data, false)
	r.enable_clip_mask(r.user_data, true)
	r.render_to_clip_mask(r.user_data, .Set, rect, {})
	r.render_to_clip_mask(r.user_data, .Intersect, 12345, {})
	r.set_transform(r.user_data, nil)
	// Layers, filters and shaders are not supported: the procedures stay nil.
	testing.expect(t, r.push_layer == nil && r.compile_filter == nil && r.compile_shader == nil)

	// Frame calls out of order are rejected.
	testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.Invalid_Argument)
	testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.None)
	testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.Invalid_Argument)
	r.render_geometry(r.user_data, rect, {}, 0)
	testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None)
	// A frame left open is abandoned by destroy, with the geometry still alive.
	testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.None)
}

METAL_DOCUMENT :: `
<rml>
<head>
	<style>
		body { display: block; width: 100%; height: 100%; background-color: #102030; }
		div { display: block; position: absolute; }
		#red { left: 10px; top: 20px; width: 40px; height: 30px; background-color: #ff0000; }
		#green { left: 30px; top: 35px; width: 60px; height: 25px; background-color: #00ff0080; }
		#blue { left: 70px; top: 10px; width: 50px; height: 70px; background-color: #3060ffc0; }
		#nested { left: 150px; top: 100px; width: 100px; height: 60px; background-color: #ffff00; }
		#inner { left: 20px; top: 10px; width: 30px; height: 20px; background-color: #ff00ff60; }
		#sliver { left: 5px; top: 190px; width: 300px; height: 1px; background-color: #ffffff; }
	</style>
</head>
<body>
	<div id="red"/>
	<div id="green"/>
	<div id="blue"/>
	<div id="nested"><div id="inner"/></div>
	<div id="sliver"/>
</body>
</rml>
`

// A second context drawing the same document through Metal must match the software
// renderer's output, which is the reference for the Render_Interface contract.
@(test)
test_metal_render_document_matches_headless :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, WIDTH, HEIGHT) {
		return
	}
	// Runs after fixture_destroy, which shuts RmlUi down and releases its geometry.
	defer metal_teardown(&target, &r)

	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	metal_ctx := rml.create_context("metal", {WIDTH, HEIGHT}, &r.interface)
	if !testing.expect(t, metal_ctx != nil, "create_context failed") {
		return
	}
	if fixture_load(&f, METAL_DOCUMENT) == nil {
		return
	}
	document := rml.context_load_document_from_memory(metal_ctx, METAL_DOCUMENT)
	if !testing.expect(t, document != nil, "document failed to load in the Metal context") {
		return
	}
	rml.document_show(document)

	fixture_render(&f)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.None) {
		return
	}
	rml.context_update(metal_ctx)
	rml.context_render(metal_ctx)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	testing.expect_value(t, r.draw_calls, f.renderer.draw_calls)

	pixels: [WIDTH * HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	mismatches := 0
	for y in 0 ..< HEIGHT {
		for x in 0 ..< WIDTH {
			want := headless.software_renderer_pixel(&f.renderer, x, y)
			got := pixels[y * WIDTH + x]
			if !pixels_close(got, want, BLEND_TOLERANCE) {
				if mismatches < 5 {
					testing.expectf(t, false, "pixel (%d, %d): metal %v, headless %v", x, y, got, want)
				}
				mismatches += 1
			}
		}
	}
	testing.expect_value(t, mismatches, 0)

	// Guard against both renderers agreeing on a blank frame.
	testing.expect_value(t, pixels[30 * WIDTH + 20], [4]u8{255, 0, 0, 255})
	testing.expect_value(t, pixels[0], [4]u8{0x10, 0x20, 0x30, 0xff})
	testing.expect(t, pixels[40 * WIDTH + 60] != pixels[0] && pixels[40 * WIDTH + 60] != [4]u8{0, 255, 0, 128})
}
