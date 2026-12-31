/*
Headless backends for RmlUi: a software rasterizer render interface and a fixed-metric
font engine. They need no window, GPU or font files, so documents can be laid out,
rendered and checked pixel by pixel in tests and CI.

They are deliberately small: the renderer fills triangles with nearest-neighbour texture
sampling, scissoring, binary clip masks and transforms, and ignores layers, filters and shaders.
*/
package headless

import "base:runtime"
import "core:math"
import "core:os"
import "core:strings"

import rml "../../rmlui"

// An RGBA8 framebuffer with premultiplied alpha, rows top to bottom.
Software_Renderer :: struct {
	using interface: rml.Render_Interface,
	width, height:   int,
	pixels:          [][4]u8,
	// Count of render_geometry calls since the last clear.
	draw_calls:      int,
	allocator:       runtime.Allocator,
	geometries:      map[rml.Compiled_Geometry_Handle]Geometry,
	textures:        map[rml.Texture_Handle]Texture,
	next_handle:     uintptr,
	scissor_enabled: bool,
	scissor:         rml.Rectanglei,
	mask_enabled:    bool,
	clip_mask:       []bool,
	// The matrix from set_transform, applied to translated vertex positions.
	transform:       rml.Matrix4f,
	has_transform:   bool,
}

Geometry :: struct {
	vertices: []rml.Vertex,
	indices:  []i32,
}

Texture :: struct {
	width, height: int,
	pixels:        [][4]u8,
}

// Prepares a renderer with a cleared framebuffer. Pass &renderer.interface to rml.create_context.
software_renderer_init :: proc(r: ^Software_Renderer, width, height: int, allocator := context.allocator) -> runtime.Allocator_Error {
	r^ = {}
	r.allocator = allocator
	r.width, r.height = width, height
	r.pixels = make([][4]u8, width * height, allocator) or_return
	err: runtime.Allocator_Error
	if r.clip_mask, err = make([]bool, width * height, allocator); err != nil {
		delete(r.pixels, allocator)
		r.pixels = nil
		return err
	}
	r.geometries = make(map[rml.Compiled_Geometry_Handle]Geometry, allocator)
	r.textures = make(map[rml.Texture_Handle]Texture, allocator)
	r.user_data = r
	r.compile_geometry = compile_geometry
	r.render_geometry = render_geometry
	r.release_geometry = release_geometry
	r.load_texture = load_texture
	r.generate_texture = generate_texture
	r.release_texture = release_texture
	r.enable_scissor_region = enable_scissor_region
	r.set_scissor_region = set_scissor_region
	r.enable_clip_mask = enable_clip_mask
	r.render_to_clip_mask = render_to_clip_mask
	r.set_transform = set_transform
	return nil
}

// Frees the framebuffer and every resource RmlUi did not release. Call after rml.shutdown.
software_renderer_destroy :: proc(r: ^Software_Renderer) {
	for _, g in r.geometries {
		delete(g.vertices, r.allocator)
		delete(g.indices, r.allocator)
	}
	for _, t in r.textures {
		delete(t.pixels, r.allocator)
	}
	delete(r.geometries)
	delete(r.textures)
	delete(r.pixels, r.allocator)
	delete(r.clip_mask, r.allocator)
	r^ = {}
}

// Fills the framebuffer with one colour and resets draw_calls.
software_renderer_clear :: proc(r: ^Software_Renderer, colour := [4]u8{0, 0, 0, 0}) {
	for &p in r.pixels {
		p = colour
	}
	r.draw_calls = 0
}

// Returns the pixel at (x, y), or zero outside the framebuffer.
software_renderer_pixel :: proc(r: ^Software_Renderer, x, y: int) -> [4]u8 {
	if x < 0 || y < 0 || x >= r.width || y >= r.height {
		return {}
	}
	return r.pixels[y * r.width + x]
}

// Writes the framebuffer as a binary PPM image, composited over black.
software_renderer_write_ppm :: proc(r: ^Software_Renderer, path: string) -> os.Error {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "P6\n")
	strings.write_int(&b, r.width)
	strings.write_byte(&b, ' ')
	strings.write_int(&b, r.height)
	strings.write_string(&b, "\n255\n")
	for p in r.pixels {
		strings.write_byte(&b, p.r)
		strings.write_byte(&b, p.g)
		strings.write_byte(&b, p.b)
	}
	return os.write_entire_file(path, strings.to_string(b))
}

@(private)
new_handle :: proc(r: ^Software_Renderer) -> uintptr {
	r.next_handle += 1
	return r.next_handle
}

@(private)
compile_geometry :: proc(user_data: rawptr, vertices: []rml.Vertex, indices: []i32) -> rml.Compiled_Geometry_Handle {
	r := (^Software_Renderer)(user_data)
	g: Geometry
	err: runtime.Allocator_Error
	if g.vertices, err = make([]rml.Vertex, len(vertices), r.allocator); err != nil {
		return 0
	}
	if g.indices, err = make([]i32, len(indices), r.allocator); err != nil {
		delete(g.vertices, r.allocator)
		return 0
	}
	copy(g.vertices, vertices)
	copy(g.indices, indices)
	handle := rml.Compiled_Geometry_Handle(new_handle(r))
	r.geometries[handle] = g
	return handle
}

@(private)
release_geometry :: proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle) {
	r := (^Software_Renderer)(user_data)
	if g, ok := r.geometries[geometry]; ok {
		delete(g.vertices, r.allocator)
		delete(g.indices, r.allocator)
		delete_key(&r.geometries, geometry)
	}
}

@(private)
load_texture :: proc(user_data: rawptr, source: string) -> (rml.Texture_Handle, rml.Vector2i) {
	// No image decoder: image elements render as untextured boxes.
	return 0, {}
}

@(private)
generate_texture :: proc(user_data: rawptr, source: []u8, dimensions: rml.Vector2i) -> rml.Texture_Handle {
	r := (^Software_Renderer)(user_data)
	t := Texture{width = int(dimensions.x), height = int(dimensions.y)}
	err: runtime.Allocator_Error
	if t.pixels, err = make([][4]u8, t.width * t.height, r.allocator); err != nil {
		return 0
	}
	copy(t.pixels, transmute([][4]u8)runtime.Raw_Slice{raw_data(source), len(source) / 4})
	handle := rml.Texture_Handle(new_handle(r))
	r.textures[handle] = t
	return handle
}

@(private)
release_texture :: proc(user_data: rawptr, texture: rml.Texture_Handle) {
	r := (^Software_Renderer)(user_data)
	if t, ok := r.textures[texture]; ok {
		delete(t.pixels, r.allocator)
		delete_key(&r.textures, texture)
	}
}

@(private)
enable_scissor_region :: proc(user_data: rawptr, enable: bool) {
	r := (^Software_Renderer)(user_data)
	r.scissor_enabled = enable
}

@(private)
set_scissor_region :: proc(user_data: rawptr, region: rml.Rectanglei) {
	r := (^Software_Renderer)(user_data)
	r.scissor = region
}

@(private)
enable_clip_mask :: proc(user_data: rawptr, enable: bool) {
	(^Software_Renderer)(user_data).mask_enabled = enable
}

@(private)
render_to_clip_mask :: proc(user_data: rawptr, operation: rml.Clip_Mask_Operation, geometry: rml.Compiled_Geometry_Handle, translation: rml.Vector2f) {
	r := (^Software_Renderer)(user_data)
	g, ok := r.geometries[geometry]
	if !ok {
		return
	}
	coverage := make([]bool, len(r.pixels), r.allocator)
	defer delete(coverage, r.allocator)
	rasterize_geometry(r, g, translation, {}, false, coverage)
	for &inside, i in r.clip_mask {
		switch operation {
		case .Set:
			inside = coverage[i]
		case .Set_Inverse:
			inside = !coverage[i]
		case .Intersect:
			inside = inside && coverage[i]
		}
	}
}

@(private)
set_transform :: proc(user_data: rawptr, transform: ^rml.Matrix4f) {
	r := (^Software_Renderer)(user_data)
	r.has_transform = transform != nil
	r.transform = transform^ if transform != nil else {}
}

@(private)
render_geometry :: proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle, translation: rml.Vector2f, texture: rml.Texture_Handle) {
	r := (^Software_Renderer)(user_data)
	g, ok := r.geometries[geometry]
	if !ok {
		return
	}
	r.draw_calls += 1
	tex, has_texture := r.textures[texture]
	rasterize_geometry(r, g, translation, tex, has_texture, nil)
}

@(private)
rasterize_geometry :: proc(r: ^Software_Renderer, g: Geometry, translation: rml.Vector2f, tex: Texture, has_texture: bool, mask: []bool) {
	clip_min := [2]int{0, 0}
	clip_max := [2]int{r.width, r.height}
	if mask == nil && r.scissor_enabled {
		clip_min = {max(clip_min.x, int(r.scissor.p0.x)), max(clip_min.y, int(r.scissor.p0.y))}
		clip_max = {min(clip_max.x, int(r.scissor.p1.x)), min(clip_max.y, int(r.scissor.p1.y))}
	}

	for i := 0; i + 2 < len(g.indices); i += 3 {
		v := [3]rml.Vertex{g.vertices[g.indices[i]], g.vertices[g.indices[i + 1]], g.vertices[g.indices[i + 2]]}
		for &vertex in v {
			vertex.position += translation
			if r.has_transform {
				q := r.transform * [4]f32{vertex.position.x, vertex.position.y, 0, 1}
				vertex.position = {q.x, q.y} / q.w
			}
		}
		rasterize_triangle(r, v, tex, has_texture, clip_min, clip_max, mask)
	}
}

@(private)
edge :: proc(a, b, p: rml.Vector2f) -> f32 {
	return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
}

@(private)
rasterize_triangle :: proc(r: ^Software_Renderer, v: [3]rml.Vertex, tex: Texture, has_texture: bool, clip_min, clip_max: [2]int, mask: []bool) {
	p0, p1, p2 := v[0].position, v[1].position, v[2].position
	area := edge(p0, p1, p2)
	if area == 0 {
		return
	}
	x0 := max(clip_min.x, int(math.floor(min(p0.x, p1.x, p2.x))))
	y0 := max(clip_min.y, int(math.floor(min(p0.y, p1.y, p2.y))))
	x1 := min(clip_max.x, int(math.ceil(max(p0.x, p1.x, p2.x))))
	y1 := min(clip_max.y, int(math.ceil(max(p0.y, p1.y, p2.y))))

	for y in y0 ..< y1 {
		for x in x0 ..< x1 {
			p := rml.Vector2f{f32(x) + 0.5, f32(y) + 0.5}
			w0 := edge(p1, p2, p) / area
			w1 := edge(p2, p0, p) / area
			w2 := edge(p0, p1, p) / area
			// Pixel centres exactly on a shared edge belong to one triangle only.
			if w0 < 0 || w1 < 0 || w2 < 0 {
				continue
			}
			if (w0 == 0 && !top_left(p1, p2, area)) || (w1 == 0 && !top_left(p2, p0, area)) || (w2 == 0 && !top_left(p0, p1, area)) {
				continue
			}
			i := y * r.width + x
			if mask != nil {
				mask[i] = true
				continue
			}
			if r.mask_enabled && !r.clip_mask[i] {
				continue
			}
			colour: [4]f32
			for k in 0 ..< 4 {
				colour[k] = w0 * f32(v[0].colour[k]) + w1 * f32(v[1].colour[k]) + w2 * f32(v[2].colour[k])
			}
			if has_texture && tex.width > 0 && tex.height > 0 {
				uv := w0 * v[0].tex_coord + w1 * v[1].tex_coord + w2 * v[2].tex_coord
				tx := clamp(int(uv.x * f32(tex.width)), 0, tex.width - 1)
				ty := clamp(int(uv.y * f32(tex.height)), 0, tex.height - 1)
				texel := tex.pixels[ty * tex.width + tx]
				for k in 0 ..< 4 {
					colour[k] = colour[k] * f32(texel[k]) / 255
				}
			}
			blend(&r.pixels[y * r.width + x], colour)
		}
	}
}

// Whether the edge a->b is a top or left edge of a triangle with the given signed area.
@(private)
top_left :: proc(a, b: rml.Vector2f, area: f32) -> bool {
	d := b - a if area > 0 else a - b
	return (d.y == 0 && d.x < 0) || d.y > 0
}

// Premultiplied "source over" blending.
@(private)
blend :: proc(dst: ^[4]u8, src: [4]f32) {
	inv := 1 - src[3] / 255
	for k in 0 ..< 4 {
		dst[k] = u8(clamp(src[k] + f32(dst[k]) * inv + 0.5, 0, 255))
	}
}
