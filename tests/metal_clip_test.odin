#+build darwin

package tests

import "core:c"
import "core:log"
import "core:math"
import "core:testing"

import "../backends/headless"
import "../backends/metal"
import rml "../rmlui"

CLIP_WIDTH :: 64
CLIP_HEIGHT :: 48

CLIP_CLEAR :: [4]u8{16, 32, 48, 255}
CLIP_FILL :: [4]u8{255, 0, 0, 255}

Rect :: struct {
	x0, y0, x1, y1: int,
}

in_rect :: proc(rect: Rect, x, y: int) -> bool {
	return x >= rect.x0 && x < rect.x1 && y >= rect.y0 && y < rect.y1
}

CLEAR_COLOUR :: [4]f64{16.0 / 255, 32.0 / 255, 48.0 / 255, 1}

// Closes the frame and reads the target back. All colours in these tests are opaque,
// so results are exact.
finish_clip_frame :: proc(t: ^testing.T, target: ^metal.Target, r: ^metal.Renderer, pixels: [][4]u8) -> bool {
	if !testing.expect_value(t, metal.renderer_end_frame(r), metal.Error.None) {
		return false
	}
	return testing.expect_value(t, metal.target_read_pixels(target, pixels), metal.Error.None)
}

// Reports the first pixel for which want disagrees with the frame.
expect_pixels :: proc(t: ^testing.T, pixels: [][4]u8, label: string, want: proc(x, y: int) -> bool) -> bool {
	for y in 0 ..< CLIP_HEIGHT {
		for x in 0 ..< CLIP_WIDTH {
			expected := CLIP_FILL if want(x, y) else CLIP_CLEAR
			if !testing.expectf(t, pixels[y * CLIP_WIDTH + x] == expected, "%s: pixel (%d, %d): got %v, want %v", label, x, y, pixels[y * CLIP_WIDTH + x], expected) {
				return false
			}
		}
	}
	return true
}

// A rounded rectangle as a triangle fan around its centre.
compile_rounded_rect :: proc(r: ^metal.Renderer, rect: Rect, radius: f32, colour: [4]u8) -> rml.Compiled_Geometry_Handle {
	SEGMENTS :: 24
	vertices: [dynamic]rml.Vertex
	defer delete(vertices)
	centre := [2]f32{f32(rect.x0 + rect.x1) / 2, f32(rect.y0 + rect.y1) / 2}
	append(&vertices, rml.Vertex{position = centre, colour = colour})
	corners := [4][2]f32{{f32(rect.x1) - radius, f32(rect.y0) + radius}, {f32(rect.x1) - radius, f32(rect.y1) - radius}, {f32(rect.x0) + radius, f32(rect.y1) - radius}, {f32(rect.x0) + radius, f32(rect.y0) + radius}}
	for corner, i in corners {
		for step in 0 ..= SEGMENTS {
			angle := (f32(i) - 1 + f32(step) / SEGMENTS) * math.PI / 2
			append(&vertices, rml.Vertex{position = corner + radius * [2]f32{math.cos(angle), math.sin(angle)}, colour = colour})
		}
	}
	indices: [dynamic]c.int
	defer delete(indices)
	count := len(vertices) - 1
	for i in 0 ..< count {
		append(&indices, 0, c.int(1 + i), c.int(1 + (i + 1) % count))
	}
	return r.compile_geometry(r.user_data, vertices[:], indices[:])
}

fill_target :: proc(r: ^metal.Renderer) -> rml.Compiled_Geometry_Handle {
	return compile_rect(r, 0, 0, CLIP_WIDTH, CLIP_HEIGHT, CLIP_FILL)
}

Scissor_Case :: struct {
	name:    string,
	enabled: bool,
	region:  rml.Rectanglei,
	want:    Rect,
}

@(test)
test_metal_scissor_clips_fill_exactly :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	fill := fill_target(&r)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	// Regions are in pixels, origin top left, the second corner exclusive.
	cases := [?]Scissor_Case {
		{"inside", true, {{10, 5}, {30, 20}}, {10, 5, 30, 20}},
		{"one pixel", true, {{63, 47}, {64, 48}}, {63, 47, 64, 48}},
		{"disabled", false, {{10, 5}, {30, 20}}, {0, 0, CLIP_WIDTH, CLIP_HEIGHT}},
		{"partly out of range", true, {{-10, -5}, {20, 15}}, {0, 0, 20, 15}},
		{"far out of range", true, {{-1000000, -1000000}, {1000000, 1000000}}, {0, 0, CLIP_WIDTH, CLIP_HEIGHT}},
		{"right of target", true, {{100, 5}, {200, 20}}, {}},
		{"below target", true, {{5, 48}, {20, 100}}, {}},
		{"left of target", true, {{-50, 5}, {-1, 20}}, {}},
		{"empty", true, {{20, 20}, {20, 20}}, {}},
		{"inverted", true, {{30, 30}, {10, 10}}, {}},
		{"unset", true, {}, {}},
	}
	for c in cases {
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		r.enable_scissor_region(r.user_data, c.enabled)
		r.set_scissor_region(r.user_data, c.region)
		r.render_geometry(r.user_data, fill, {}, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		for y in 0 ..< CLIP_HEIGHT {
			for x in 0 ..< CLIP_WIDTH {
				expected := CLIP_FILL if in_rect(c.want, x, y) else CLIP_CLEAR
				if !testing.expectf(t, pixels[y * CLIP_WIDTH + x] == expected, "scissor %s: pixel (%d, %d): got %v, want %v", c.name, x, y, pixels[y * CLIP_WIDTH + x], expected) {
					return
				}
			}
		}
	}
}

@(test)
test_metal_rounded_clip_mask :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	ROUNDED :: Rect{8, 8, 56, 40}
	RADIUS :: 12
	mask := compile_rounded_rect(&r, ROUNDED, RADIUS, {0, 0, 0, 255})
	fill := fill_target(&r)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	r.enable_clip_mask(r.user_data, true)
	r.render_to_clip_mask(r.user_data, .Set, mask, {})
	r.render_geometry(r.user_data, fill, {}, 0)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}

	// The rectangle, drawn through the mask, loses its corners and nothing else.
	at :: proc(pixels: []([4]u8), x, y: int) -> [4]u8 {
		return pixels[y * CLIP_WIDTH + x]
	}
	for corner in ([?][2]int{{8, 8}, {9, 9}, {55, 8}, {54, 9}, {8, 39}, {9, 38}, {55, 39}, {54, 38}, {10, 10}}) {
		testing.expectf(t, at(pixels[:], corner.x, corner.y) == CLIP_CLEAR, "corner pixel %v is %v, want the clear colour", corner, at(pixels[:], corner.x, corner.y))
	}
	for filled in ([?][2]int{{32, 24}, {32, 8}, {8, 24}, {55, 24}, {32, 39}, {20, 8}, {8, 20}, {20, 20}, {43, 20}, {20, 27}, {43, 27}, {14, 14}}) {
		testing.expectf(t, at(pixels[:], filled.x, filled.y) == CLIP_FILL, "pixel %v is %v, want filled", filled, at(pixels[:], filled.x, filled.y))
	}
	for outside in ([?][2]int{{32, 7}, {7, 24}, {56, 24}, {32, 40}, {0, 0}, {63, 47}}) {
		testing.expectf(t, at(pixels[:], outside.x, outside.y) == CLIP_CLEAR, "pixel %v outside the rectangle is %v, want the clear colour", outside, at(pixels[:], outside.x, outside.y))
	}
	// Everywhere else follows the signed distance to the rounded rectangle, except in
	// the one-pixel band along the edge, where coverage is a rasterisation detail.
	half := [2]f32{f32(ROUNDED.x1 - ROUNDED.x0) / 2, f32(ROUNDED.y1 - ROUNDED.y0) / 2}
	centre := [2]f32{f32(ROUNDED.x0) + half.x, f32(ROUNDED.y0) + half.y}
	for y in 0 ..< CLIP_HEIGHT {
		for x in 0 ..< CLIP_WIDTH {
			p := [2]f32{f32(x) + 0.5, f32(y) + 0.5} - centre
			q := [2]f32{abs(p.x), abs(p.y)} - (half - RADIUS)
			distance := math.sqrt(sqr(max(q.x, 0)) + sqr(max(q.y, 0))) + min(max(q.x, q.y), 0) - RADIUS
			if abs(distance) <= 1 {
				continue
			}
			want := CLIP_FILL if distance < 0 else CLIP_CLEAR
			if !testing.expectf(t, at(pixels[:], x, y) == want, "pixel (%d, %d), distance %v: got %v, want %v", x, y, distance, at(pixels[:], x, y), want) {
				return
			}
		}
	}
}

sqr :: proc(x: f32) -> f32 {
	return x * x
}

Mask_Op_Kind :: enum {
	Set,
	Set_Inverse,
	Intersect,
	Disable,
	Enable,
}

Mask_Op :: struct {
	kind: Mask_Op_Kind,
	rect: Rect,
}

MASK_A :: Rect{8, 8, 40, 32}
MASK_B :: Rect{24, 16, 56, 44}

Mask_Case :: struct {
	name: string,
	ops:  []Mask_Op,
	want: proc(x, y: int) -> bool,
}

@(test)
test_metal_clip_mask_operations :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	fill := fill_target(&r)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	cases := [?]Mask_Case {
		{"Set", {{.Set, MASK_A}}, proc(x, y: int) -> bool {return in_rect(MASK_A, x, y)}},
		{"SetInverse", {{.Set_Inverse, MASK_A}}, proc(x, y: int) -> bool {return !in_rect(MASK_A, x, y)}},
		// Set replaces the mask instead of adding to it.
		{"Set after Set", {{.Set, MASK_A}, {.Set, MASK_B}}, proc(x, y: int) -> bool {return in_rect(MASK_B, x, y)}},
		{"SetInverse after Set", {{.Set, MASK_A}, {.Set_Inverse, MASK_B}}, proc(x, y: int) -> bool {return !in_rect(MASK_B, x, y)}},
		{"Set after SetInverse", {{.Set_Inverse, MASK_A}, {.Set, MASK_B}}, proc(x, y: int) -> bool {return in_rect(MASK_B, x, y)}},
		{"Intersect", {{.Set, MASK_A}, {.Intersect, MASK_B}}, proc(x, y: int) -> bool {return in_rect(MASK_A, x, y) && in_rect(MASK_B, x, y)}},
		{"Intersect after SetInverse", {{.Set_Inverse, MASK_A}, {.Intersect, MASK_B}}, proc(x, y: int) -> bool {return !in_rect(MASK_A, x, y) && in_rect(MASK_B, x, y)}},
		{"Intersect twice", {{.Set, MASK_A}, {.Intersect, MASK_B}, {.Intersect, {0, 0, 32, 20}}}, proc(x, y: int) -> bool {return in_rect(MASK_A, x, y) && in_rect(MASK_B, x, y) && in_rect({0, 0, 32, 20}, x, y)}},
		// The same geometry twice must not be mistaken for a deeper intersection.
		{"Intersect itself", {{.Set, MASK_A}, {.Intersect, MASK_A}, {.Intersect, MASK_A}}, proc(x, y: int) -> bool {return in_rect(MASK_A, x, y)}},
		// A disabled mask lets everything through but keeps its contents.
		{"disabled", {{.Set, MASK_A}, {.Disable, {}}}, proc(x, y: int) -> bool {return true}},
		{"re-enabled", {{.Set, MASK_A}, {.Intersect, MASK_B}, {.Disable, {}}, {.Enable, {}}}, proc(x, y: int) -> bool {return in_rect(MASK_A, x, y) && in_rect(MASK_B, x, y)}},
	}
	for c in cases {
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		r.enable_clip_mask(r.user_data, true)
		geometries: [dynamic]rml.Compiled_Geometry_Handle
		defer delete(geometries)
		for op in c.ops {
			switch op.kind {
			case .Disable:
				r.enable_clip_mask(r.user_data, false)
			case .Enable:
				r.enable_clip_mask(r.user_data, true)
			case .Set, .Set_Inverse, .Intersect:
				mask := compile_rect(&r, f32(op.rect.x0), f32(op.rect.y0), f32(op.rect.x1), f32(op.rect.y1), {0, 0, 0, 255})
				append(&geometries, mask)
				operation := rml.Clip_Mask_Operation(int(op.kind))
				r.render_to_clip_mask(r.user_data, operation, mask, {})
			}
		}
		r.render_geometry(r.user_data, fill, {}, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		for mask in geometries {
			r.release_geometry(r.user_data, mask)
		}
		if !expect_pixels(t, pixels[:], c.name, c.want) {
			return
		}
	}
}

@(test)
test_metal_clip_mask_with_scissor :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	mask := compile_rect(&r, f32(MASK_A.x0), f32(MASK_A.y0), f32(MASK_A.x1), f32(MASK_A.y1), {0, 0, 0, 255})
	fill := fill_target(&r)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	r.enable_clip_mask(r.user_data, true)
	r.render_to_clip_mask(r.user_data, .Set, mask, {})
	r.enable_scissor_region(r.user_data, true)
	r.set_scissor_region(r.user_data, {{0, 0}, {24, 20}})
	r.render_geometry(r.user_data, fill, {}, 0)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}
	expect_pixels(t, pixels[:], "mask and scissor", proc(x, y: int) -> bool {return in_rect(MASK_A, x, y) && in_rect({0, 0, 24, 20}, x, y)})
}

@(test)
test_metal_clip_mask_survives_scissor_changes :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	mask := compile_rect(&r, f32(MASK_A.x0), f32(MASK_A.y0), f32(MASK_A.x1), f32(MASK_A.y1), {0, 0, 0, 255})
	fill := fill_target(&r)
	background := compile_rect(&r, 0, 0, CLIP_WIDTH, CLIP_HEIGHT, CLIP_CLEAR)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	for operation in rml.Clip_Mask_Operation {
		for region in ([?]rml.Rectanglei{{{0, 0}, {24, CLIP_HEIGHT}}, {{0, 0}, {CLIP_WIDTH, 20}}, {{0, 0}, {0, 0}}, {{-10, -10}, {-2, -2}}, {{70, 50}, {80, 60}}}) {
			for disable in ([?]bool{false, true}) {
				if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
					return
				}
				r.enable_clip_mask(r.user_data, true)
				r.render_to_clip_mask(r.user_data, .Set, fill, {})
				r.enable_scissor_region(r.user_data, true)
				r.set_scissor_region(r.user_data, region)
				r.render_geometry(r.user_data, background, {}, 0)
				r.render_to_clip_mask(r.user_data, operation, mask, {})
				r.render_geometry(r.user_data, fill, {}, 0)
				if disable {
					r.enable_scissor_region(r.user_data, false)
				} else {
					r.set_scissor_region(r.user_data, {{0, 0}, {CLIP_WIDTH, CLIP_HEIGHT}})
				}
				r.render_geometry(r.user_data, fill, {}, 0)
				if !finish_clip_frame(t, &target, &r, pixels[:]) {
					return
				}
				for y in 0 ..< CLIP_HEIGHT {
					for x in 0 ..< CLIP_WIDTH {
						inside := in_rect(MASK_A, x, y)
						want := CLIP_FILL if inside != (operation == .Set_Inverse) else CLIP_CLEAR
						if !testing.expectf(t, pixels[y * CLIP_WIDTH + x] == want, "%v, scissor %v, disabled %v: pixel (%d, %d): got %v, want %v", operation, region, disable, x, y, pixels[y * CLIP_WIDTH + x], want) {
							return
						}
					}
				}
			}
		}
	}
}

@(test)
test_metal_clip_mask_deep_intersect :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	mask := compile_rounded_rect(&r, {8, 8, 56, 40}, 2, {0, 0, 0, 255})
	outer := compile_rounded_rect(&r, {8, 8, 56, 40}, 12, {0, 0, 0, 255})
	fill := fill_target(&r)
	warnings := 0
	previous_logger := context.logger
	defer context.logger = previous_logger
	context.logger = log.Logger {
		data = &warnings,
		procedure = proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
			if level == .Warning {
				(^int)(data)^ += 1
			}
		},
	}
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	for depth in ([?]int{2, 254, 255, 256, 300, 256}) {
		warnings = 0
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		r.enable_clip_mask(r.user_data, true)
		r.render_to_clip_mask(r.user_data, .Set, mask, {})
		for _ in 1 ..< depth - 1 {
			r.render_to_clip_mask(r.user_data, .Intersect, mask, {})
		}
		r.render_to_clip_mask(r.user_data, .Intersect, outer, {})
		r.render_geometry(r.user_data, fill, {}, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		for p in ([?][2]int{{10, 10}, {53, 10}, {10, 37}, {53, 37}}) {
			want := CLIP_CLEAR if depth <= 255 else CLIP_FILL
			testing.expectf(t, pixels[p.y * CLIP_WIDTH + p.x] == want, "depth %d: corner %v: got %v, want %v", depth, p, pixels[p.y * CLIP_WIDTH + p.x], want)
		}
		testing.expect_value(t, pixels[24 * CLIP_WIDTH + 32], CLIP_FILL)
		testing.expect_value(t, pixels[24 * CLIP_WIDTH + 7], CLIP_CLEAR)
		testing.expect_value(t, warnings, 0 if depth <= 255 else 1)
	}
	for operation in ([?]rml.Clip_Mask_Operation{.Set, .Set_Inverse}) {
		warnings = 0
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		r.enable_clip_mask(r.user_data, true)
		r.render_to_clip_mask(r.user_data, .Set, mask, {})
		for _ in 0 ..< 300 {
			r.render_to_clip_mask(r.user_data, .Intersect, mask, {})
		}
		r.render_to_clip_mask(r.user_data, operation, outer, {})
		for _ in 0 ..< 300 {
			r.render_to_clip_mask(r.user_data, .Intersect, fill, {})
		}
		r.render_geometry(r.user_data, fill, {}, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		testing.expect_value(t, pixels[10 * CLIP_WIDTH + 10], CLIP_CLEAR if operation == .Set else CLIP_FILL)
		testing.expect_value(t, pixels[24 * CLIP_WIDTH + 32], CLIP_FILL if operation == .Set else CLIP_CLEAR)
		testing.expect_value(t, warnings, 1)
	}
}

// Scissor, clip mask and transform start every frame disabled and at the identity.
@(test)
test_metal_clip_state_resets_each_frame :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	mask := compile_rect(&r, f32(MASK_A.x0), f32(MASK_A.y0), f32(MASK_A.x1), f32(MASK_A.y1), {0, 0, 0, 255})
	fill := fill_target(&r)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	for frame in 0 ..< 2 {
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		if frame == 0 {
			scale := rml.Matrix4f(1)
			scale[0, 0], scale[1, 1] = 0.5, 0.5
			r.set_transform(r.user_data, &scale)
			r.enable_clip_mask(r.user_data, true)
			r.render_to_clip_mask(r.user_data, .Set, mask, {})
			r.enable_scissor_region(r.user_data, true)
			r.set_scissor_region(r.user_data, {{0, 0}, {5, 5}})
		}
		r.render_geometry(r.user_data, fill, {}, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		if frame == 1 {
			expect_pixels(t, pixels[:], "second frame", proc(x, y: int) -> bool {return true})
		}
	}
}

Transform_Case :: struct {
	name:        string,
	matrix_:     rml.Matrix4f,
	translation: rml.Vector2f,
	// The geometry is the rectangle [0, 10) x [0, 6) before the translation.
	want:        Rect,
}

@(test)
test_metal_transform_moves_geometry :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	// RmlUi's matrices are column-major and apply to column vectors: the translation
	// lives in the last column, so it is m[row, 3] in Odin's [row, column] indexing.
	translate := rml.Matrix4f(1)
	translate[0, 3], translate[1, 3] = 20, 10
	scale := rml.Matrix4f(1)
	scale[0, 0], scale[1, 1] = 2, 3
	// (x, y) becomes (40 - y, x): a quarter turn, clockwise on a y-down screen.
	rotate := rml.Matrix4f(1)
	rotate[0, 0], rotate[0, 1], rotate[0, 3] = 0, -1, 40
	rotate[1, 0], rotate[1, 1] = 1, 0

	rect := compile_rect(&r, 0, 0, 10, 6, CLIP_FILL)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	cases := [?]Transform_Case {
		{"identity", rml.Matrix4f(1), {4, 3}, {4, 3, 14, 9}},
		{"translate", translate, {}, {20, 10, 30, 16}},
		{"scale", scale, {}, {0, 0, 20, 18}},
		// The translation is applied before the transform.
		{"translation then scale", scale, {3, 2}, {6, 6, 26, 24}},
		{"rotate 90 degrees", rotate, {}, {34, 0, 40, 10}},
		{"rotate 90 degrees with translation", rotate, {10, 6}, {28, 10, 34, 20}},
	}
	for c in cases {
		if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
			return
		}
		m := c.matrix_
		r.set_transform(r.user_data, &m)
		r.render_geometry(r.user_data, rect, c.translation, 0)
		if !finish_clip_frame(t, &target, &r, pixels[:]) {
			return
		}
		for y in 0 ..< CLIP_HEIGHT {
			for x in 0 ..< CLIP_WIDTH {
				expected := CLIP_FILL if in_rect(c.want, x, y) else CLIP_CLEAR
				if !testing.expectf(t, pixels[y * CLIP_WIDTH + x] == expected, "transform %s: pixel (%d, %d): got %v, want %v", c.name, x, y, pixels[y * CLIP_WIDTH + x], expected) {
					return
				}
			}
		}
	}

	// nil restores the identity.
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	r.set_transform(r.user_data, &scale)
	r.set_transform(r.user_data, nil)
	r.render_geometry(r.user_data, rect, {4, 3}, 0)
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}
	expect_pixels(t, pixels[:], "nil transform", proc(x, y: int) -> bool {return in_rect({4, 3, 14, 9}, x, y)})
}

// Clip mask geometry goes through the transform that is current when it is drawn, and
// later transform changes do not move the stored mask.
@(test)
test_metal_transform_applies_to_clip_mask :: proc(t: ^testing.T) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, CLIP_WIDTH, CLIP_HEIGHT) {
		return
	}
	defer metal_teardown(&target, &r)

	mask := compile_rect(&r, 4, 4, 10, 10, {0, 0, 0, 255})
	fill := fill_target(&r)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, CLEAR_COLOUR), metal.Error.None) {
		return
	}
	scale := rml.Matrix4f(1)
	scale[0, 0], scale[1, 1] = 2, 2
	r.enable_clip_mask(r.user_data, true)
	r.set_transform(r.user_data, &scale)
	r.render_to_clip_mask(r.user_data, .Set, mask, {})
	r.set_transform(r.user_data, nil)
	r.render_geometry(r.user_data, fill, {}, 0)
	pixels: [CLIP_WIDTH * CLIP_HEIGHT][4]u8
	if !finish_clip_frame(t, &target, &r, pixels[:]) {
		return
	}
	expect_pixels(t, pixels[:], "scaled mask", proc(x, y: int) -> bool {return in_rect({8, 8, 20, 20}, x, y)})
}

DOC_WIDTH :: WIDTH
DOC_HEIGHT :: HEIGHT

// Renders document in the headless fixture and in a Metal context, returning the Metal
// pixels. The fixture's software renderer holds the reference output.
render_document_both :: proc(t: ^testing.T, f: ^Fixture, target: ^metal.Target, r: ^metal.Renderer, document: string, pixels: [][4]u8) -> bool {
	metal_ctx := rml.create_context("metal", {DOC_WIDTH, DOC_HEIGHT}, &r.interface)
	if !testing.expect(t, metal_ctx != nil, "create_context failed") {
		return false
	}
	if fixture_load(f, document) == nil {
		return false
	}
	loaded := rml.context_load_document_from_memory(metal_ctx, document)
	if !testing.expect(t, loaded != nil, "document failed to load in the Metal context") {
		return false
	}
	rml.document_show(loaded)
	fixture_render(f)
	if !testing.expect_value(t, metal.renderer_begin_frame(r, {}), metal.Error.None) {
		return false
	}
	rml.context_update(metal_ctx)
	rml.context_render(metal_ctx)
	if !testing.expect_value(t, metal.renderer_end_frame(r), metal.Error.None) {
		return false
	}
	return testing.expect_value(t, metal.target_read_pixels(target, pixels), metal.Error.None)
}

// Counts pixels outside every skip rectangle where Metal and the software renderer
// differ by more than BLEND_TOLERANCE, reporting the first few.
compare_with_headless :: proc(t: ^testing.T, f: ^Fixture, pixels: [][4]u8, skip: []Rect) -> int {
	mismatches := 0
	for y in 0 ..< DOC_HEIGHT {
		for x in 0 ..< DOC_WIDTH {
			skipped := false
			for rect in skip {
				skipped ||= in_rect(rect, x, y)
			}
			if skipped {
				continue
			}
			want := headless.software_renderer_pixel(&f.renderer, x, y)
			got := pixels[y * DOC_WIDTH + x]
			if !pixels_close(got, want, BLEND_TOLERANCE) {
				if mismatches < 5 {
					testing.expectf(t, false, "pixel (%d, %d): metal %v, headless %v", x, y, got, want)
				}
				mismatches += 1
			}
		}
	}
	return mismatches
}

// overflow: hidden without a radius is a plain scissor rectangle, which the software
// renderer supports, so the whole frame must match it.
SCISSOR_DOCUMENT :: `
<rml>
<head>
	<style>
		body { display: block; width: 100%; height: 100%; background-color: #102030; }
		div { display: block; }
		#clip { position: absolute; left: 20px; top: 20px; width: 100px; height: 60px; overflow: hidden; background-color: #00ff00; }
		#big { margin-left: 50px; margin-top: 30px; width: 200px; height: 200px; background-color: #3060ffc0; }
		#plain { position: absolute; left: 150px; top: 120px; width: 60px; height: 40px; background-color: #ffff00; }
	</style>
</head>
<body>
	<div id="clip"><div id="big"/></div>
	<div id="plain"/>
</body>
</rml>
`

@(test)
test_metal_document_overflow_scissor_matches_headless :: proc(t: ^testing.T) {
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
	pixels: [DOC_WIDTH * DOC_HEIGHT][4]u8
	if !render_document_both(t, &f, &target, &r, SCISSOR_DOCUMENT, pixels[:]) {
		return
	}
	testing.expect_value(t, compare_with_headless(t, &f, pixels[:], nil), 0)
	// Guard against two blank frames: #big covers the clip box from (70, 50) and stops
	// at the box's right and bottom edge.
	testing.expect(t, pixels[40 * DOC_WIDTH + 100] != pixels[0])
	testing.expect_value(t, pixels[100 * DOC_WIDTH + 140], pixels[0])
	testing.expect_value(t, pixels[90 * DOC_WIDTH + 90], pixels[0])
}

@(test)
test_metal_document_cached_mask_survives_scissor_change :: proc(t: ^testing.T) {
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
	document := `
<rml>
<head><style>
	body { display: block; width: 100%; height: 100%; background-color: #102030; }
	div { display: block; position: absolute; }
	#a { left: 20px; top: 20px; width: 200px; height: 140px; overflow: hidden; border-radius: 20px; }
	#c { left: 0px; top: 0px; width: 100px; height: 80px; overflow: hidden; }
	#b { left: 0px; top: 0px; width: 60px; height: 50px; overflow: hidden; border-radius: 12px; }
	#content { left: 0px; top: 0px; width: 160px; height: 100px; background-color: #ff0000; }
	#g { left: 0px; top: 50px; width: 140px; height: 60px; background-color: #00ff00; }
	#d { left: 120px; top: 0px; width: 160px; height: 180px; background-color: #0000ff; }
</style></head>
<body><div id="a"><div id="c"><div id="b"><div id="content"/></div><div id="g"/></div><div id="d"/></div></body>
</rml>
`
	pixels: [DOC_WIDTH * DOC_HEIGHT][4]u8
	if !render_document_both(t, &f, &target, &r, document, pixels[:]) {
		return
	}
	testing.expect_value(t, pixels[45 * DOC_WIDTH + 50], [4]u8{255, 0, 0, 255})
	testing.expect_value(t, pixels[80 * DOC_WIDTH + 40], [4]u8{0, 255, 0, 255})
	for p in ([?][2]int{{180, 50}, {180, 140}, {215, 80}}) {
		testing.expectf(t, pixels[p.y * DOC_WIDTH + p.x] == [4]u8{0, 0, 255, 255}, "sibling pixel %v: got %v, want blue", p, pixels[p.y * DOC_WIDTH + p.x])
	}
	for p in ([?][2]int{{21, 21}, {219, 21}, {125, 85}, {40, 105}, {225, 80}, {180, 165}}) {
		testing.expectf(t, pixels[p.y * DOC_WIDTH + p.x] == [4]u8{16, 32, 48, 255}, "clipped pixel %v: got %v, want background", p, pixels[p.y * DOC_WIDTH + p.x])
	}
}

// border-radius with overflow: hidden is a stencil clip mask and transform is a matrix.
// The software renderer ignores both (it would draw square, unrotated boxes), so these
// are asserted at explicit pixel positions. Everything away from those two elements is
// still compared with the software renderer.
CLIP_TRANSFORM_DOCUMENT :: `
<rml>
<head>
	<style>
		body { display: block; width: 100%; height: 100%; background-color: #102030; }
		div { display: block; }
		#round { position: absolute; left: 20px; top: 20px; width: 100px; height: 60px; overflow: hidden; border-radius: 20px; background-color: #00ff00; }
		#big { width: 140px; height: 100px; background-color: #0000ff; }
		#turned { position: absolute; left: 200px; top: 100px; width: 40px; height: 20px; background-color: #ff0000; transform: rotate(90deg); }
		#plain { position: absolute; left: 20px; top: 120px; width: 60px; height: 40px; background-color: #ffff00; }
	</style>
</head>
<body>
	<div id="round"><div id="big"/></div>
	<div id="turned"/>
	<div id="plain"/>
</body>
</rml>
`

@(test)
test_metal_document_rounded_clip_and_transform :: proc(t: ^testing.T) {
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
	pixels: [DOC_WIDTH * DOC_HEIGHT][4]u8
	if !render_document_both(t, &f, &target, &r, CLIP_TRANSFORM_DOCUMENT, pixels[:]) {
		return
	}
	// The rounded box covers [20, 120) x [20, 80) and its child [20, 160) x [20, 120),
	// which the software renderer draws unclipped. The red box, turned about its centre
	// (220, 110), covers [210, 230) x [90, 130) instead of [200, 240) x [100, 120).
	testing.expect_value(t, compare_with_headless(t, &f, pixels[:], {{15, 15, 165, 125}, {195, 85, 245, 135}}), 0)

	background := [4]u8{0x10, 0x20, 0x30, 0xff}
	blue := [4]u8{0, 0, 255, 255}
	red := [4]u8{255, 0, 0, 255}
	at :: proc(pixels: []([4]u8), x, y: int) -> [4]u8 {
		return pixels[y * DOC_WIDTH + x]
	}
	// Rounded clip: the child fills the box centre and its straight edges, loses the
	// corners (the arc of radius 20 around (40, 40) misses (21, 21)), and cannot
	// spill past the box.
	for p in ([?][2]int{{70, 50}, {70, 21}, {21, 50}, {118, 50}, {70, 78}, {45, 25}, {40, 21}}) {
		testing.expectf(t, at(pixels[:], p.x, p.y) == blue, "pixel %v inside the rounded clip is %v, want blue", p, at(pixels[:], p.x, p.y))
	}
	for p in ([?][2]int{{21, 21}, {22, 22}, {118, 21}, {21, 78}, {118, 78}, {125, 50}, {70, 85}, {70, 18}, {150, 100}}) {
		testing.expectf(t, at(pixels[:], p.x, p.y) == background, "pixel %v outside the rounded clip is %v, want the background", p, at(pixels[:], p.x, p.y))
	}
	// Transform: inside the turned box, and outside it where the unturned box was.
	for p in ([?][2]int{{220, 110}, {220, 92}, {220, 127}, {211, 110}, {228, 110}}) {
		testing.expectf(t, at(pixels[:], p.x, p.y) == red, "pixel %v inside the turned box is %v, want red", p, at(pixels[:], p.x, p.y))
	}
	for p in ([?][2]int{{202, 110}, {238, 110}, {220, 88}, {220, 132}, {205, 105}}) {
		testing.expectf(t, at(pixels[:], p.x, p.y) == background, "pixel %v outside the turned box is %v, want the background", p, at(pixels[:], p.x, p.y))
	}
	testing.expect_value(t, at(pixels[:], 50, 140), [4]u8{255, 255, 0, 255})
}
