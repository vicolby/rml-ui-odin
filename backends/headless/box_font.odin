package headless

import "base:runtime"
import "core:unicode"
import "core:unicode/utf8"

import rml "../../rmlui"

/*
A font engine with fixed metrics that draws every visible character as a solid box.

Any family, style and weight resolves to a face of the requested size. Every character
advances by advance(size) pixels, so text layout is exactly predictable in tests.
Glyph boxes are drawn with a 1x1 white texture from a Texture_Source, which exercises
the callback texture path of the bindings.
*/
Box_Font :: struct {
	using interface: rml.Font_Engine_Interface,
	glyph_texture:   rml.Texture_Source,
	allocator:       runtime.Allocator,
}

// Prepares the font engine. Pass &font.interface to rml.set_font_engine_interface.
box_font_init :: proc(f: ^Box_Font, allocator := context.allocator) {
	f^ = {}
	f.allocator = allocator
	f.user_data = f
	f.load_font_face_file = proc(_: rawptr, _: string, _: int, _: bool, _: rml.Font_Weight) -> bool {
		return true
	}
	f.load_font_face_memory = proc(_: rawptr, _: []u8, _: int, _: string, _: rml.Font_Style, _: rml.Font_Weight, _: bool) -> bool {
		return true
	}
	f.get_font_face_handle = proc(_: rawptr, _: string, _: rml.Font_Style, _: rml.Font_Weight, size: int) -> rml.Font_Face_Handle {
		return rml.Font_Face_Handle(max(size, 1))
	}
	f.shutdown = proc(user_data: rawptr) {
		rml.texture_source_release_textures(&(^Box_Font)(user_data).glyph_texture)
	}
	f.release_font_resources = proc(user_data: rawptr) {
		rml.texture_source_release_textures(&(^Box_Font)(user_data).glyph_texture)
	}
	f.get_font_metrics = box_font_metrics
	f.get_string_width = box_font_string_width
	f.generate_string = box_font_generate_string

	f.glyph_texture.generate = proc(_: rawptr, texture: ^rml.Callback_Texture) -> bool {
		white := [4]u8{255, 255, 255, 255}
		return rml.callback_texture_generate(texture, white[:], {1, 1})
	}
	rml.texture_source_init(&f.glyph_texture)
}

// Frees the glyph texture source. Call after rml.shutdown.
box_font_destroy :: proc(f: ^Box_Font) {
	rml.texture_source_destroy(&f.glyph_texture)
}

// The horizontal advance of every character at a font size, in pixels.
advance :: proc(size: int) -> int {
	return max(size / 2, 1)
}

@(private)
box_font_metrics :: proc(_: rawptr, face: rml.Font_Face_Handle) -> rml.Font_Metrics {
	size := f32(face)
	return {
		size = i32(face),
		ascent = 0.8 * size,
		descent = 0.2 * size,
		line_spacing = 1.2 * size,
		x_height = 0.5 * size,
		underline_position = 0.1 * size,
		underline_thickness = 1,
		has_ellipsis = true,
	}
}

@(private)
box_font_string_width :: proc(_: rawptr, face: rml.Font_Face_Handle, text: string, shaping: rml.Text_Shaping_Context, _: rune) -> int {
	count := utf8.rune_count(text)
	return count * advance(int(face)) + int(f32(count) * shaping.letter_spacing)
}

@(private)
box_font_generate_string :: proc(
	user_data: rawptr,
	render_manager: ^rml.Render_Manager,
	face: rml.Font_Face_Handle,
	_: rml.Font_Effects_Handle,
	text: string,
	position: rml.Vector2f,
	colour: rml.Colourb,
	opacity: f32,
	shaping: rml.Text_Shaping_Context,
	mesh_list: ^rml.Mesh_List,
) -> int {
	f := (^Box_Font)(user_data)
	size := int(face)
	step := f32(advance(size)) + shaping.letter_spacing
	tint: rml.Colourb
	for k in 0 ..< 4 {
		tint[k] = u8(f32(colour[k]) * opacity)
	}

	vertices := make([dynamic]rml.Vertex, 0, 4 * len(text), f.allocator)
	indices := make([dynamic]i32, 0, 6 * len(text), f.allocator)
	defer delete(vertices)
	defer delete(indices)

	pen := position.x
	for r in text {
		if !unicode.is_space(r) {
			x0, x1 := pen + 1, pen + step - 1
			y0, y1 := position.y - 0.7 * f32(size), position.y
			base := i32(len(vertices))
			append(&vertices,
				rml.Vertex{{x0, y0}, tint, {0, 0}},
				rml.Vertex{{x1, y0}, tint, {1, 0}},
				rml.Vertex{{x1, y1}, tint, {1, 1}},
				rml.Vertex{{x0, y1}, tint, {0, 1}},
			)
			append(&indices, base, base + 1, base + 2, base, base + 2, base + 3)
		}
		pen += step
	}
	if len(indices) > 0 {
		rml.mesh_list_add(mesh_list, render_manager, &f.glyph_texture, vertices[:], indices[:])
	}
	return int(pen - position.x)
}
