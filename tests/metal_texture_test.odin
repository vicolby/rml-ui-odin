#+build darwin

package tests

import "core:c"
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:mem"
import "core:os"
import "core:testing"

import "../backends/headless"
import "../backends/metal"
import rml "../rmlui"

// A tiny 8x8 RGBA PNG: red grows with x, green with y, blue alternates, a 2x2 block at
// (2, 2) is half transparent and the pixel at (7, 7) is fully transparent.
TEXTURE_FIXTURE :: #directory + "texture_fixture.png"

TEX_WIDTH :: 32
TEX_HEIGHT :: 24
TEX_CLEAR :: [4]u8{16, 32, 48, 255}

// A quad over [x0, x1) x [y0, y1) whose tex coords span the whole texture, so that the
// texture's top left texel lands at the quad's top left corner.
compile_textured_quad :: proc(r: ^metal.Renderer, x0, y0, x1, y1: f32, colour: [4]u8) -> rml.Compiled_Geometry_Handle {
	vertices := [4]rml.Vertex {
		{position = {x0, y0}, colour = colour, tex_coord = {0, 0}},
		{position = {x1, y0}, colour = colour, tex_coord = {1, 0}},
		{position = {x1, y1}, colour = colour, tex_coord = {1, 1}},
		{position = {x0, y1}, colour = colour, tex_coord = {0, 1}},
	}
	indices := [6]c.int{0, 1, 2, 0, 2, 3}
	return r.compile_geometry(r.user_data, vertices[:], indices[:])
}

generate :: proc(r: ^metal.Renderer, texels: [][4]u8, width, height: i32) -> rml.Texture_Handle {
	return r.generate_texture(r.user_data, mem.slice_data_cast([]u8, texels), {width, height})
}

// A 4x4 opaque texture whose texels are all different.
distinct_texels :: proc() -> (texels: [16][4]u8) {
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			texels[y * 4 + x] = {u8(10 + 60 * x), u8(10 + 60 * y), u8(200 - 10 * (x + y)), 255}
		}
	}
	return
}

@(test)
test_metal_texture_orientation_exact :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels := distinct_texels()
	texture := generate(&r, texels[:], 4, 4)
	testing.expect(t, texture != 0)
	quad := compile_textured_quad(&r, 0, 0, 4, 4, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	// One texel per pixel at integer positions samples every texel centre: exact.
	r.render_geometry(r.user_data, quad, {10, 6}, texture)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	testing.expect_value(t, r.draw_calls, 1)
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	for y in 0 ..< TEX_HEIGHT {
		for x in 0 ..< TEX_WIDTH {
			want := TEX_CLEAR
			if x >= 10 && x < 14 && y >= 6 && y < 10 {
				// The top left texel is at the top left, the texel to its right at its right.
				want = texels[(y - 6) * 4 + (x - 10)]
			}
			if !testing.expectf(t, pixels[y * TEX_WIDTH + x] == want, "pixel (%d, %d): got %v, want %v", x, y, pixels[y * TEX_WIDTH + x], want) {
				return
			}
		}
	}
}

// Bilinear sample of an opaque texture at normalised (u, v) with clamp-to-edge.
sample_linear :: proc(texels: [][4]u8, size: int, u, v: f32) -> (out: [4]f32) {
	fx, fy := u * f32(size) - 0.5, v * f32(size) - 0.5
	x0, y0 := int(floor_f32(fx)), int(floor_f32(fy))
	wx, wy := fx - f32(x0), fy - f32(y0)
	for k in 0 ..< 4 {
		at :: proc(texels: [][4]u8, size, x, y, k: int) -> f32 {
			return f32(texels[clamp(y, 0, size - 1) * size + clamp(x, 0, size - 1)][k])
		}
		top := at(texels, size, x0, y0, k) * (1 - wx) + at(texels, size, x0 + 1, y0, k) * wx
		bottom := at(texels, size, x0, y0 + 1, k) * (1 - wx) + at(texels, size, x0 + 1, y0 + 1, k) * wx
		out[k] = top * (1 - wy) + bottom * wy
	}
	return
}

floor_f32 :: proc(x: f32) -> f32 {
	i := f32(int(x))
	return i - 1 if i > x else i
}

// Metal interpolates linear filtering weights in 8 bits, so allow a few levels.
LINEAR_TOLERANCE :: 3

@(test)
test_metal_texture_linear_filter_and_clamp :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels := distinct_texels()
	texture := generate(&r, texels[:], 4, 4)
	// Each texel covers 4x4 pixels, which blends neighbours except at the very edges,
	// where clamping keeps the border texel's colour.
	quad := compile_textured_quad(&r, 0, 0, 16, 16, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, quad, {8, 4}, texture)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	blended := false
	for y in 4 ..< 20 {
		for x in 8 ..< 24 {
			want := sample_linear(texels[:], 4, (f32(x - 8) + 0.5) / 16, (f32(y - 4) + 0.5) / 16)
			got := pixels[y * TEX_WIDTH + x]
			for k in 0 ..< 4 {
				if !testing.expectf(t, abs(f32(got[k]) - want[k]) <= LINEAR_TOLERANCE, "pixel (%d, %d): got %v, want %v +-%d", x, y, got, want, LINEAR_TOLERANCE) {
					return
				}
			}
			// A pixel that is not at a texel centre must differ from every texel.
			blended ||= x == 11 && got != texels[0] && got != texels[1]
		}
	}
	testing.expect(t, blended, "filtering did not blend texels")
	// Outside the quad nothing is drawn.
	testing.expect_value(t, pixels[2 * TEX_WIDTH + 7], TEX_CLEAR)
	testing.expect_value(t, pixels[4 * TEX_WIDTH + 24], TEX_CLEAR)
}

@(test)
test_metal_texture_alpha_blends_premultiplied :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	// Premultiplied: half transparent red, clear, half transparent green, opaque blue.
	texels := [4][4]u8{{128, 0, 0, 128}, {0, 0, 0, 0}, {0, 64, 0, 64}, {0, 0, 255, 255}}
	texture := generate(&r, texels[:], 2, 2)
	quad := compile_textured_quad(&r, 0, 0, 2, 2, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, quad, {5, 5}, texture)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	for texel, i in texels {
		got := pixels[(5 + i / 2) * TEX_WIDTH + 5 + i % 2]
		want := expected_over(TEX_CLEAR, texel)
		testing.expectf(t, pixels_close(got, want, BLEND_TOLERANCE), "texel %d: got %v, want %v +-%d", i, got, want, BLEND_TOLERANCE)
	}
	testing.expect_value(t, pixels[5 * TEX_WIDTH + 6], TEX_CLEAR)
	testing.expect_value(t, pixels[6 * TEX_WIDTH + 6], [4]u8{0, 0, 255, 255})
}

@(test)
test_metal_texture_modulated_by_vertex_colour :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels := [2][4]u8{{255, 255, 255, 255}, {128, 128, 128, 255}}
	texture := generate(&r, texels[:], 2, 1)
	colour := [4]u8{200, 100, 50, 255}
	quad := compile_textured_quad(&r, 0, 0, 2, 1, colour)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, quad, {3, 3}, texture)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	// A white texel leaves the vertex colour as it is, a grey one scales it.
	testing.expect_value(t, pixels[3 * TEX_WIDTH + 3], colour)
	want := [4]u8{0, 0, 0, 255}
	for k in 0 ..< 3 {
		want[k] = u8(f32(colour[k]) * 128 / 255 + 0.5)
	}
	got := pixels[3 * TEX_WIDTH + 4]
	testing.expectf(t, pixels_close(got, want, BLEND_TOLERANCE), "grey texel: got %v, want %v +-%d", got, want, BLEND_TOLERANCE)
}

// An 8x8 opaque texture of one colour, drawn 1:1 at (4, 4) in the clip tests, which use
// the 64x48 clip target and CLIP_CLEAR.
@(test)
test_metal_texture_respects_scissor :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels: [64][4]u8
	for &texel in texels {
		texel = CLIP_FILL
	}
	texture := generate(&r, texels[:], 8, 8)
	quad := compile_textured_quad(&r, 4, 4, 12, 12, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	r.enable_scissor_region(r.user_data, true)
	r.set_scissor_region(r.user_data, {{6, 5}, {10, 20}})
	r.render_geometry(r.user_data, quad, {}, texture)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}
	expect_pixels(t, pixels[:], "scissor", proc(x, y: int) -> bool {return in_rect({6, 5, 10, 12}, x, y)})
}

@(test)
test_metal_texture_respects_clip_mask_and_transform :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels: [64][4]u8
	for &texel in texels {
		texel = CLIP_FILL
	}
	texture := generate(&r, texels[:], 8, 8)
	quad := compile_textured_quad(&r, 0, 0, 8, 8, {255, 255, 255, 255})
	mask := compile_rect(&r, 12, 10, 20, 30, {0, 0, 0, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	// The transform moves the quad to [10, 18) x [8, 16); the mask keeps x in [12, 20).
	shift := rml.Matrix4f(1)
	shift[0, 3], shift[1, 3] = 10, 8
	r.enable_clip_mask(r.user_data, true)
	r.render_to_clip_mask(r.user_data, .Set, mask, {})
	r.set_transform(r.user_data, &shift)
	r.render_geometry(r.user_data, quad, {}, texture)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}
	expect_pixels(t, pixels[:], "mask and transform", proc(x, y: int) -> bool {return in_rect({12, 10, 18, 16}, x, y)})
}

@(test)
test_metal_texture_lifecycle :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	texels := distinct_texels()
	testing.expect_value(t, metal.renderer_live_textures(&r), 0)
	// Invalid dimensions and data sizes create nothing.
	testing.expect_value(t, generate(&r, texels[:], 0, 4), 0)
	testing.expect_value(t, generate(&r, texels[:], 4, -4), 0)
	testing.expect_value(t, generate(&r, texels[:], 5, 4), 0)
	testing.expect_value(t, generate(&r, texels[:], 100000, 1), 0)
	testing.expect_value(t, metal.renderer_live_textures(&r), 0)

	a := generate(&r, texels[:], 4, 4)
	b := generate(&r, texels[:], 2, 8)
	testing.expect(t, a != 0 && b != 0 && a != b)
	testing.expect_value(t, metal.renderer_live_textures(&r), 2)
	r.release_texture(r.user_data, a)
	testing.expect_value(t, metal.renderer_live_textures(&r), 1)
	// Releasing twice, handle 0 or an unknown handle changes nothing.
	r.release_texture(r.user_data, a)
	r.release_texture(r.user_data, 0)
	r.release_texture(r.user_data, 9999)
	testing.expect_value(t, metal.renderer_live_textures(&r), 1)

	// Drawing a released handle draws nothing, not even an untextured box.
	quad := compile_textured_quad(&r, 0, 0, 4, 4, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, quad, {}, a)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	testing.expect_value(t, r.draw_calls, 0)
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	testing.expect_value(t, pixels[0], TEX_CLEAR)

	r.release_texture(r.user_data, b)
	testing.expect_value(t, metal.renderer_live_textures(&r), 0)

	// A texture the caller forgot to release is released by renderer_destroy, which
	// also frees its bookkeeping; the test allocator checks that.
	c := generate(&r, texels[:], 4, 4)
	testing.expect(t, c != 0)
	testing.expect_value(t, metal.renderer_live_textures(&r), 1)
}

@(test)
test_metal_load_texture_failures_return_zero :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	good, read_err := os.read_entire_file(TEXTURE_FIXTURE, context.allocator)
	if !testing.expect_value(t, read_err, nil) {
		return
	}
	defer delete(good)
	dir, dir_err := os.temp_directory(context.temp_allocator)
	if !testing.expect_value(t, dir_err, nil) {
		return
	}
	cases := [?]struct {
		name:  string,
		bytes: []u8,
	} {
		{"empty file", {}},
		{"garbage", transmute([]u8)string("this is definitely not an image, just some text")},
		{"png signature only", good[:8]},
		{"truncated png", good[:len(good) / 2]},
		{"corrupt png", corrupt_copy(good)},
		{"invalid compressed data", transmute([]u8)string(#load("texture_invalid_idat_fixture.png"))},
		{"IDAT before IHDR", transmute([]u8)string(#load("texture_invalid_order_fixture.png"))},
	}
	for c, i in cases {
		path := join_temp(dir, i)
		defer delete(path)
		if !testing.expect_value(t, os.write_entire_file(path, c.bytes), nil) {
			continue
		}
		defer os.remove(path)
		handle, size := r.load_texture(r.user_data, path)
		testing.expectf(t, handle == 0 && size == {}, "%s: got handle %v size %v", c.name, handle, size)
	}
	handle, size := r.load_texture(r.user_data, "/nonexistent/dir/missing.png")
	testing.expect(t, handle == 0 && size == {}, "missing file")
	handle, size = r.load_texture(r.user_data, "/")
	testing.expect(t, handle == 0 && size == {}, "a directory")
	handle, size = r.load_texture(r.user_data, "")
	testing.expect(t, handle == 0 && size == {}, "empty path")
	testing.expect_value(t, metal.renderer_live_textures(&r), 0)
}

@(test)
test_metal_load_texture_png16_alpha :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, 3, 1) {
		return
	}
	defer metal_teardown(&target, &r)
	cases := [?]struct {
		path: string,
		want: [3][4]u8,
	} {
		{#directory + "texture_gray16_fixture.png", {{0, 0, 0, 0}, {52, 52, 52, 255}, {18, 18, 18, 255}}},
		{#directory + "texture_rgb16_fixture.png", {{0, 0, 0, 0}, {52, 120, 188, 255}, {18, 86, 154, 255}}},
		{#directory + "texture_gray_alpha16_fixture.png", {{64, 64, 64, 128}, {0, 0, 0, 0}, {18, 18, 18, 255}}},
		{#directory + "texture_rgba16_fixture.png", {{128, 64, 32, 128}, {0, 0, 0, 0}, {18, 86, 154, 255}}},
	}
	quad := compile_textured_quad(&r, 0, 0, 3, 1, {255, 255, 255, 255})
	for c in cases {
		texture, size := r.load_texture(r.user_data, c.path)
		if !testing.expect(t, texture != 0) {
			return
		}
		testing.expect_value(t, size, rml.Vector2i{3, 1})
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.None) {
			return
		}
		r.render_geometry(r.user_data, quad, {}, texture)
		if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
			return
		}
		pixels: [3][4]u8
		if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
			return
		}
		testing.expectf(t, pixels == c.want, "%s: got %v, want %v", c.path, pixels, c.want)
		r.release_texture(r.user_data, texture)
	}
}

corrupt_copy :: proc(bytes: []u8) -> []u8 {
	copied := make([]u8, len(bytes), context.temp_allocator)
	copy(copied, bytes)
	// Damage the compressed pixel data, leaving the signature and header valid.
	for i in 40 ..< 60 {
		copied[i] ~= 0xff
	}
	return copied
}

join_temp :: proc(dir: string, i: int) -> string {
	return fmt.aprintf("%s/rml_odin_bad_texture_%d.png", dir, i)
}

// The straight-alpha pixels of the fixture, premultiplied with rounding.
decode_fixture :: proc(t: ^testing.T) -> (texels: [][4]u8, ok: bool) {
	file, read_err := os.read_entire_file(TEXTURE_FIXTURE, context.allocator)
	if !testing.expect_value(t, read_err, nil) {
		return nil, false
	}
	defer delete(file)
	img, err := png.load_from_bytes(file, {.alpha_add_if_missing})
	defer image.destroy(img)
	if !testing.expect_value(t, err, nil) || !testing.expect_value(t, img.width, 8) || !testing.expect_value(t, img.height, 8) || !testing.expect_value(t, img.channels, 4) {
		return nil, false
	}
	texels = make([][4]u8, 64)
	for &texel, i in texels {
		a := int(img.pixels[i * 4 + 3])
		for k in 0 ..< 3 {
			texel[k] = u8((int(img.pixels[i * 4 + k]) * a + 127) / 255)
		}
		texel[3] = u8(a)
	}
	return texels, true
}

@(test)
test_metal_load_texture_png :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, TEX_WIDTH, TEX_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	want, ok := decode_fixture(t)
	if !ok {
		return
	}
	defer delete(want)
	texture, size := r.load_texture(r.user_data, TEXTURE_FIXTURE)
	testing.expect(t, texture != 0)
	testing.expect_value(t, size, rml.Vector2i{8, 8})
	testing.expect_value(t, metal.renderer_live_textures(&r), 1)
	quad := compile_textured_quad(&r, 0, 0, 8, 8, {255, 255, 255, 255})
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {16.0 / 255, 32.0 / 255, 48.0 / 255, 1}), metal.Error.None) {
		return
	}
	r.render_geometry(r.user_data, quad, {4, 3}, texture)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return
	}
	pixels: [TEX_WIDTH * TEX_HEIGHT][4]u8
	if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
		return
	}
	for y in 0 ..< 8 {
		for x in 0 ..< 8 {
			// One level of slack for the loader's premultiplication rounding.
			got, expected := pixels[(3 + y) * TEX_WIDTH + 4 + x], expected_over(TEX_CLEAR, want[y * 8 + x])
			if !testing.expectf(t, pixels_close(got, expected, BLEND_TOLERANCE), "texel (%d, %d): got %v, want %v", x, y, got, expected) {
				return
			}
		}
	}
	r.release_texture(r.user_data, texture)
	testing.expect_value(t, metal.renderer_live_textures(&r), 0)
}

// The software renderer has no image decoder, so give it one for the comparison: decode
// the fixture independently of the Metal backend and upload it with generate_texture.
headless_load_texture :: proc(user_data: rawptr, source: string) -> (rml.Texture_Handle, rml.Vector2i) {
	r := (^headless.Software_Renderer)(user_data)
	file, read_err := os.read_entire_file(source, context.allocator)
	defer delete(file)
	if read_err != nil {
		return 0, {}
	}
	img, err := png.load_from_bytes(file, {.alpha_add_if_missing})
	defer image.destroy(img)
	if err != nil || img.channels != 4 || img.depth != 8 {
		return 0, {}
	}
	pixels := make([]u8, len(img.pixels), context.temp_allocator)
	for i := 0; i < len(pixels); i += 4 {
		a := int(img.pixels[i + 3])
		for k in 0 ..< 3 {
			pixels[i + k] = u8((int(img.pixels[i + k]) * a + 127) / 255)
		}
		pixels[i + 3] = u8(a)
	}
	size := rml.Vector2i{i32(img.width), i32(img.height)}
	return r.generate_texture(user_data, pixels, size), size
}

// RmlUi strips the leading slash from the source of an image in a document loaded from
// memory, so the document names the fixture relative to the working directory, which is
// the repository root under make test.
IMAGE_SOURCE :: "tests/texture_fixture.png"

IMAGE_DOCUMENT :: `<rml>
<head>
	<style>
		body { display: block; width: 100%; height: 100%; background-color: #102030; }
		div { display: block; position: absolute; }
		#base { left: 100px; top: 10px; width: 80px; height: 40px; background-color: #ffcc00; }
		#img { position: absolute; left: 20px; top: 20px; }
		#over { position: absolute; left: 104px; top: 14px; }
		#deco { left: 60px; top: 20px; width: 8px; height: 8px; decorator: image(` + IMAGE_SOURCE + `); }
		#tint { left: 20px; top: 60px; width: 8px; height: 8px; decorator: image(` + IMAGE_SOURCE + `); image-color: #ff8040; }
		#clip { left: 20px; top: 100px; width: 5px; height: 5px; overflow: hidden; }
		#clip img { position: absolute; left: 0px; top: 0px; }
	</style>
</head>
<body>
	<div id="base"/>
	<img id="img" src="` + IMAGE_SOURCE + `"/>
	<img id="over" src="` + IMAGE_SOURCE + `"/>
	<div id="deco"/>
	<div id="tint"/>
	<div id="clip"><img src="` + IMAGE_SOURCE + `"/></div>
</body>
</rml>
`

@(test)
test_metal_document_with_images_matches_headless :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, DOC_WIDTH, DOC_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	f.renderer.load_texture = headless_load_texture
	pixels: [DOC_WIDTH * DOC_HEIGHT][4]u8
	if !render_document_both(t, &f, &target, &r, IMAGE_DOCUMENT, pixels[:]) {
		return
	}
	// Images sit at integer positions at their natural size, so every texel is sampled
	// at its centre and linear filtering agrees with the software renderer's nearest
	// sampling, up to the blend tolerance.
	testing.expect_value(t, compare_with_headless(t, &f, pixels[:], nil), 0)
	// Guard against two blank frames: texel (7, 0) is opaque with red 252.
	testing.expect(t, pixels[20 * DOC_WIDTH + 27] != pixels[0])
	testing.expect(t, pixels[20 * DOC_WIDTH + 27] == headless.software_renderer_pixel(&f.renderer, 27, 20))
	testing.expect(t, metal.renderer_live_textures(&r) > 0)
}
