#+private
package rmlui

// The C function tables of shim/rmlui_c.h and the trampolines that forward them to the
// Odin procedures of the public interface structs.

import "base:runtime"
import "core:c"
import "core:strings"

// ---- String and element sinks ----------------------------------------------

String_Sink :: #type proc "c" (user: rawptr, str: string)
Element_Sink :: #type proc "c" (user: rawptr, elements: [^]^Element, count: int)

String_Sink_State :: struct {
	ctx:       runtime.Context,
	allocator: runtime.Allocator,
	result:    string,
	err:       runtime.Allocator_Error,
}

string_sink :: proc "c" (user: rawptr, str: string) {
	state := (^String_Sink_State)(user)
	context = state.ctx
	state.result, state.err = strings.clone(str, state.allocator)
}

Element_Sink_State :: struct {
	ctx:       runtime.Context,
	allocator: runtime.Allocator,
	result:    []^Element,
	err:       runtime.Allocator_Error,
}

element_sink :: proc "c" (user: rawptr, elements: [^]^Element, count: int) {
	state := (^Element_Sink_State)(user)
	context = state.ctx
	state.result, state.err = make([]^Element, count, state.allocator)
	if state.err == nil {
		copy(state.result, elements[:count])
	}
}

// ---- System interface ---------------------------------------------------------

C_System_Interface :: struct {
	user:                rawptr,
	get_elapsed_time:    proc "c" (user: rawptr) -> f64,
	translate_string:    proc "c" (user: rawptr, input: string, translated: ^string) -> c.int,
	join_path:           proc "c" (user: rawptr, document_path, path: string, result: ^string),
	log_message:         proc "c" (user: rawptr, type: Log_Type, message: string) -> bool,
	set_mouse_cursor:    proc "c" (user: rawptr, cursor_name: string),
	set_clipboard_text:  proc "c" (user: rawptr, text: string),
	get_clipboard_text:  proc "c" (user: rawptr, text: ^string),
	activate_keyboard:   proc "c" (user: rawptr, caret_position: Vector2f, line_height: f32),
	deactivate_keyboard: proc "c" (user: rawptr),
}

c_system_interface :: proc(iface: ^System_Interface) -> (t: C_System_Interface) {
	iface.callback_context = context
	t.user = iface
	if iface.get_elapsed_time != nil {
		t.get_elapsed_time = proc "c" (user: rawptr) -> f64 {
			i := (^System_Interface)(user)
			context = i.callback_context
			return i.get_elapsed_time(i.user_data)
		}
	}
	if iface.translate_string != nil {
		t.translate_string = proc "c" (user: rawptr, input: string, translated: ^string) -> c.int {
			i := (^System_Interface)(user)
			context = i.callback_context
			result, count := i.translate_string(i.user_data, input)
			translated^ = result
			return c.int(count)
		}
	}
	if iface.join_path != nil {
		t.join_path = proc "c" (user: rawptr, document_path, path: string, result: ^string) {
			i := (^System_Interface)(user)
			context = i.callback_context
			result^ = i.join_path(i.user_data, document_path, path)
		}
	}
	if iface.log_message != nil {
		t.log_message = proc "c" (user: rawptr, type: Log_Type, message: string) -> bool {
			i := (^System_Interface)(user)
			context = i.callback_context
			return i.log_message(i.user_data, type, message)
		}
	}
	if iface.set_mouse_cursor != nil {
		t.set_mouse_cursor = proc "c" (user: rawptr, cursor_name: string) {
			i := (^System_Interface)(user)
			context = i.callback_context
			i.set_mouse_cursor(i.user_data, cursor_name)
		}
	}
	if iface.set_clipboard_text != nil {
		t.set_clipboard_text = proc "c" (user: rawptr, text: string) {
			i := (^System_Interface)(user)
			context = i.callback_context
			i.set_clipboard_text(i.user_data, text)
		}
	}
	if iface.get_clipboard_text != nil {
		t.get_clipboard_text = proc "c" (user: rawptr, text: ^string) {
			i := (^System_Interface)(user)
			context = i.callback_context
			text^ = i.get_clipboard_text(i.user_data)
		}
	}
	if iface.activate_keyboard != nil {
		t.activate_keyboard = proc "c" (user: rawptr, caret_position: Vector2f, line_height: f32) {
			i := (^System_Interface)(user)
			context = i.callback_context
			i.activate_keyboard(i.user_data, caret_position, line_height)
		}
	}
	if iface.deactivate_keyboard != nil {
		t.deactivate_keyboard = proc "c" (user: rawptr) {
			i := (^System_Interface)(user)
			context = i.callback_context
			i.deactivate_keyboard(i.user_data)
		}
	}
	return
}

// ---- File interface -------------------------------------------------------------

C_File_Interface :: struct {
	user:   rawptr,
	open:   proc "c" (user: rawptr, path: string) -> File_Handle,
	close:  proc "c" (user: rawptr, file: File_Handle),
	read:   proc "c" (user: rawptr, buffer: rawptr, size: c.size_t, file: File_Handle) -> c.size_t,
	seek:   proc "c" (user: rawptr, file: File_Handle, offset: c.long, origin: Seek_Origin) -> bool,
	tell:   proc "c" (user: rawptr, file: File_Handle) -> c.size_t,
	length: proc "c" (user: rawptr, file: File_Handle) -> c.size_t,
}

c_file_interface :: proc(iface: ^File_Interface) -> (t: C_File_Interface) {
	iface.callback_context = context
	t.user = iface
	if iface.open != nil {
		t.open = proc "c" (user: rawptr, path: string) -> File_Handle {
			i := (^File_Interface)(user)
			context = i.callback_context
			return i.open(i.user_data, path)
		}
	}
	if iface.close != nil {
		t.close = proc "c" (user: rawptr, file: File_Handle) {
			i := (^File_Interface)(user)
			context = i.callback_context
			i.close(i.user_data, file)
		}
	}
	if iface.read != nil {
		t.read = proc "c" (user: rawptr, buffer: rawptr, size: c.size_t, file: File_Handle) -> c.size_t {
			i := (^File_Interface)(user)
			context = i.callback_context
			return c.size_t(i.read(i.user_data, ([^]byte)(buffer)[:size], file))
		}
	}
	if iface.seek != nil {
		t.seek = proc "c" (user: rawptr, file: File_Handle, offset: c.long, origin: Seek_Origin) -> bool {
			i := (^File_Interface)(user)
			context = i.callback_context
			return i.seek(i.user_data, file, int(offset), origin)
		}
	}
	if iface.tell != nil {
		t.tell = proc "c" (user: rawptr, file: File_Handle) -> c.size_t {
			i := (^File_Interface)(user)
			context = i.callback_context
			return c.size_t(i.tell(i.user_data, file))
		}
	}
	if iface.length != nil {
		t.length = proc "c" (user: rawptr, file: File_Handle) -> c.size_t {
			i := (^File_Interface)(user)
			context = i.callback_context
			return c.size_t(i.length(i.user_data, file))
		}
	}
	return
}

// ---- Render interface -------------------------------------------------------------

C_Render_Interface :: struct {
	user:                     rawptr,
	compile_geometry:         proc "c" (user: rawptr, vertices: []Vertex, indices: []c.int) -> Compiled_Geometry_Handle,
	render_geometry:          proc "c" (user: rawptr, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle),
	release_geometry:         proc "c" (user: rawptr, geometry: Compiled_Geometry_Handle),
	load_texture:             proc "c" (user: rawptr, dimensions: ^Vector2i, source: string) -> Texture_Handle,
	generate_texture:         proc "c" (user: rawptr, source: []u8, dimensions: Vector2i) -> Texture_Handle,
	release_texture:          proc "c" (user: rawptr, texture: Texture_Handle),
	enable_scissor_region:    proc "c" (user: rawptr, enable: bool),
	set_scissor_region:       proc "c" (user: rawptr, region: Rectanglei),
	enable_clip_mask:         proc "c" (user: rawptr, enable: bool),
	render_to_clip_mask:      proc "c" (user: rawptr, operation: Clip_Mask_Operation, geometry: Compiled_Geometry_Handle, translation: Vector2f),
	set_transform:            proc "c" (user: rawptr, transform: ^Matrix4f),
	push_layer:               proc "c" (user: rawptr) -> Layer_Handle,
	composite_layers:         proc "c" (user: rawptr, source, destination: Layer_Handle, blend_mode: Blend_Mode, filters: []Compiled_Filter_Handle),
	pop_layer:                proc "c" (user: rawptr),
	save_layer_as_texture:    proc "c" (user: rawptr) -> Texture_Handle,
	save_layer_as_mask_image: proc "c" (user: rawptr) -> Compiled_Filter_Handle,
	compile_filter:           proc "c" (user: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Filter_Handle,
	release_filter:           proc "c" (user: rawptr, filter: Compiled_Filter_Handle),
	compile_shader:           proc "c" (user: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Shader_Handle,
	render_shader:            proc "c" (user: rawptr, shader: Compiled_Shader_Handle, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle),
	release_shader:           proc "c" (user: rawptr, shader: Compiled_Shader_Handle),
}

c_render_interface :: proc(iface: ^Render_Interface) -> (t: C_Render_Interface) {
	iface.callback_context = context
	t.user = iface
	if iface.compile_geometry != nil {
		t.compile_geometry = proc "c" (user: rawptr, vertices: []Vertex, indices: []c.int) -> Compiled_Geometry_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.compile_geometry(i.user_data, vertices, indices)
		}
	}
	if iface.render_geometry != nil {
		t.render_geometry = proc "c" (user: rawptr, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.render_geometry(i.user_data, geometry, translation, texture)
		}
	}
	if iface.release_geometry != nil {
		t.release_geometry = proc "c" (user: rawptr, geometry: Compiled_Geometry_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.release_geometry(i.user_data, geometry)
		}
	}
	if iface.load_texture != nil {
		t.load_texture = proc "c" (user: rawptr, dimensions: ^Vector2i, source: string) -> Texture_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			texture: Texture_Handle
			texture, dimensions^ = i.load_texture(i.user_data, source)
			return texture
		}
	}
	if iface.generate_texture != nil {
		t.generate_texture = proc "c" (user: rawptr, source: []u8, dimensions: Vector2i) -> Texture_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.generate_texture(i.user_data, source, dimensions)
		}
	}
	if iface.release_texture != nil {
		t.release_texture = proc "c" (user: rawptr, texture: Texture_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.release_texture(i.user_data, texture)
		}
	}
	if iface.enable_scissor_region != nil {
		t.enable_scissor_region = proc "c" (user: rawptr, enable: bool) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.enable_scissor_region(i.user_data, enable)
		}
	}
	if iface.set_scissor_region != nil {
		t.set_scissor_region = proc "c" (user: rawptr, region: Rectanglei) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.set_scissor_region(i.user_data, region)
		}
	}
	if iface.enable_clip_mask != nil {
		t.enable_clip_mask = proc "c" (user: rawptr, enable: bool) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.enable_clip_mask(i.user_data, enable)
		}
	}
	if iface.render_to_clip_mask != nil {
		t.render_to_clip_mask = proc "c" (user: rawptr, operation: Clip_Mask_Operation, geometry: Compiled_Geometry_Handle, translation: Vector2f) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.render_to_clip_mask(i.user_data, operation, geometry, translation)
		}
	}
	if iface.set_transform != nil {
		t.set_transform = proc "c" (user: rawptr, transform: ^Matrix4f) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.set_transform(i.user_data, transform)
		}
	}
	if iface.push_layer != nil {
		t.push_layer = proc "c" (user: rawptr) -> Layer_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.push_layer(i.user_data)
		}
	}
	if iface.composite_layers != nil {
		t.composite_layers = proc "c" (user: rawptr, source, destination: Layer_Handle, blend_mode: Blend_Mode, filters: []Compiled_Filter_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.composite_layers(i.user_data, source, destination, blend_mode, filters)
		}
	}
	if iface.pop_layer != nil {
		t.pop_layer = proc "c" (user: rawptr) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.pop_layer(i.user_data)
		}
	}
	if iface.save_layer_as_texture != nil {
		t.save_layer_as_texture = proc "c" (user: rawptr) -> Texture_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.save_layer_as_texture(i.user_data)
		}
	}
	if iface.save_layer_as_mask_image != nil {
		t.save_layer_as_mask_image = proc "c" (user: rawptr) -> Compiled_Filter_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.save_layer_as_mask_image(i.user_data)
		}
	}
	if iface.compile_filter != nil {
		t.compile_filter = proc "c" (user: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Filter_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.compile_filter(i.user_data, name, parameters)
		}
	}
	if iface.release_filter != nil {
		t.release_filter = proc "c" (user: rawptr, filter: Compiled_Filter_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.release_filter(i.user_data, filter)
		}
	}
	if iface.compile_shader != nil {
		t.compile_shader = proc "c" (user: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Shader_Handle {
			i := (^Render_Interface)(user)
			context = i.callback_context
			return i.compile_shader(i.user_data, name, parameters)
		}
	}
	if iface.render_shader != nil {
		t.render_shader = proc "c" (user: rawptr, shader: Compiled_Shader_Handle, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.render_shader(i.user_data, shader, geometry, translation, texture)
		}
	}
	if iface.release_shader != nil {
		t.release_shader = proc "c" (user: rawptr, shader: Compiled_Shader_Handle) {
			i := (^Render_Interface)(user)
			context = i.callback_context
			i.release_shader(i.user_data, shader)
		}
	}
	return
}

// ---- Font engine interface ----------------------------------------------------------

C_Font_Engine_Interface :: struct {
	user:                       rawptr,
	initialize:                 proc "c" (user: rawptr),
	shutdown:                   proc "c" (user: rawptr),
	load_font_face_file:        proc "c" (user: rawptr, file_name: string, face_index: c.int, fallback_face: bool, weight: Font_Weight) -> bool,
	load_font_face_file_family: proc "c" (user: rawptr, file_name: string, face_index: c.int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool,
	load_font_face_memory:      proc "c" (user: rawptr, data: []u8, face_index: c.int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool,
	get_font_face_handle:       proc "c" (user: rawptr, family: string, style: Font_Style, weight: Font_Weight, size: c.int) -> Font_Face_Handle,
	get_font_metrics:           proc "c" (user: rawptr, face: Font_Face_Handle, metrics: ^Font_Metrics),
	get_string_width:           proc "c" (user: rawptr, face: Font_Face_Handle, text: string, shaping: ^Text_Shaping_Context, prior_character: u32) -> c.int,
	generate_string:            proc "c" (user: rawptr, render_manager: ^Render_Manager, face: Font_Face_Handle, effects: Font_Effects_Handle, text: string, position: Vector2f, colour: Colourb, opacity: f32, shaping: ^Text_Shaping_Context, mesh_list: ^Mesh_List) -> c.int,
	get_version:                proc "c" (user: rawptr, face: Font_Face_Handle) -> c.int,
	release_font_resources:     proc "c" (user: rawptr),
}

c_font_engine_interface :: proc(iface: ^Font_Engine_Interface) -> (t: C_Font_Engine_Interface) {
	iface.callback_context = context
	t.user = iface
	if iface.initialize != nil {
		t.initialize = proc "c" (user: rawptr) {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			i.initialize(i.user_data)
		}
	}
	if iface.shutdown != nil {
		t.shutdown = proc "c" (user: rawptr) {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			i.shutdown(i.user_data)
		}
	}
	if iface.load_font_face_file != nil {
		t.load_font_face_file = proc "c" (user: rawptr, file_name: string, face_index: c.int, fallback_face: bool, weight: Font_Weight) -> bool {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return i.load_font_face_file(i.user_data, file_name, int(face_index), fallback_face, weight)
		}
	}
	if iface.load_font_face_file_family != nil {
		t.load_font_face_file_family = proc "c" (user: rawptr, file_name: string, face_index: c.int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return i.load_font_face_file_family(i.user_data, file_name, int(face_index), family, style, weight, fallback_face)
		}
	}
	if iface.load_font_face_memory != nil {
		t.load_font_face_memory = proc "c" (user: rawptr, data: []u8, face_index: c.int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return i.load_font_face_memory(i.user_data, data, int(face_index), family, style, weight, fallback_face)
		}
	}
	if iface.get_font_face_handle != nil {
		t.get_font_face_handle = proc "c" (user: rawptr, family: string, style: Font_Style, weight: Font_Weight, size: c.int) -> Font_Face_Handle {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return i.get_font_face_handle(i.user_data, family, style, weight, int(size))
		}
	}
	if iface.get_font_metrics != nil {
		t.get_font_metrics = proc "c" (user: rawptr, face: Font_Face_Handle, metrics: ^Font_Metrics) {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			metrics^ = i.get_font_metrics(i.user_data, face)
		}
	}
	if iface.get_string_width != nil {
		t.get_string_width = proc "c" (user: rawptr, face: Font_Face_Handle, text: string, shaping: ^Text_Shaping_Context, prior_character: u32) -> c.int {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return c.int(i.get_string_width(i.user_data, face, text, shaping^, rune(prior_character)))
		}
	}
	if iface.generate_string != nil {
		t.generate_string = proc "c" (user: rawptr, render_manager: ^Render_Manager, face: Font_Face_Handle, effects: Font_Effects_Handle, text: string, position: Vector2f, colour: Colourb, opacity: f32, shaping: ^Text_Shaping_Context, mesh_list: ^Mesh_List) -> c.int {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return c.int(i.generate_string(i.user_data, render_manager, face, effects, text, position, colour, opacity, shaping^, mesh_list))
		}
	}
	if iface.get_version != nil {
		t.get_version = proc "c" (user: rawptr, face: Font_Face_Handle) -> c.int {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			return c.int(i.get_version(i.user_data, face))
		}
	}
	if iface.release_font_resources != nil {
		t.release_font_resources = proc "c" (user: rawptr) {
			i := (^Font_Engine_Interface)(user)
			context = i.callback_context
			i.release_font_resources(i.user_data)
		}
	}
	return
}
