package rmlui

import "base:runtime"
import "core:c"

/*
The interfaces an application implements. Each is a struct of Odin procedures plus a
user_data pointer that is passed back to every procedure. Leave a procedure nil to keep
RmlUi's default behaviour (for required render procedures, nil means "do nothing").

The struct must stay at a fixed address and outlive shutdown (or, for an event listener,
event_listener_destroy). The bindings capture the context active at installation time
into callback_context and run every callback with it.
*/

System_Interface :: struct {
	user_data:           rawptr,
	// Seconds since the application started. Default: a monotonic clock.
	get_elapsed_time:    proc(user_data: rawptr) -> f64,
	// Translates input, returning the translation and the number of substitutions made.
	// The returned string is copied before the call returns, so temp_allocator is fine.
	translate_string:    proc(user_data: rawptr, input: string) -> (translated: string, substitutions: int),
	// Resolves path relative to document_path. The result is copied before the call returns.
	join_path:           proc(user_data: rawptr, document_path, path: string) -> string,
	// Return true to continue execution after an assert. Default: write to stderr.
	log_message:         proc(user_data: rawptr, type: Log_Type, message: string) -> bool,
	set_mouse_cursor:    proc(user_data: rawptr, cursor_name: string),
	set_clipboard_text:  proc(user_data: rawptr, text: string),
	// The result is copied before the call returns.
	get_clipboard_text:  proc(user_data: rawptr) -> string,
	activate_keyboard:   proc(user_data: rawptr, caret_position: Vector2f, line_height: f32),
	deactivate_keyboard: proc(user_data: rawptr),
	callback_context:    runtime.Context,
}

File_Interface :: struct {
	user_data:        rawptr,
	// Return 0 if the file cannot be opened.
	open:             proc(user_data: rawptr, path: string) -> File_Handle,
	close:            proc(user_data: rawptr, file: File_Handle),
	// Read up to len(buffer) bytes and return how many were read.
	read:             proc(user_data: rawptr, buffer: []byte, file: File_Handle) -> int,
	seek:             proc(user_data: rawptr, file: File_Handle, offset: int, origin: Seek_Origin) -> bool,
	tell:             proc(user_data: rawptr, file: File_Handle) -> int,
	// Optional. Default: seek to the end and tell.
	length:           proc(user_data: rawptr, file: File_Handle) -> int,
	callback_context: runtime.Context,
}

Seek_Origin :: enum c.int {
	Set     = 0, // SEEK_SET
	Current = 1, // SEEK_CUR
	End     = 2, // SEEK_END
}

Render_Interface :: struct {
	user_data:                rawptr,

	// Required for anything to be drawn.
	compile_geometry:         proc(user_data: rawptr, vertices: []Vertex, indices: []c.int) -> Compiled_Geometry_Handle,
	render_geometry:          proc(user_data: rawptr, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle),
	release_geometry:         proc(user_data: rawptr, geometry: Compiled_Geometry_Handle),
	// Load the image at source; return 0 on failure.
	load_texture:             proc(user_data: rawptr, source: string) -> (texture: Texture_Handle, dimensions: Vector2i),
	// source is RGBA8 with premultiplied alpha, rows top to bottom.
	generate_texture:         proc(user_data: rawptr, source: []u8, dimensions: Vector2i) -> Texture_Handle,
	release_texture:          proc(user_data: rawptr, texture: Texture_Handle),
	enable_scissor_region:    proc(user_data: rawptr, enable: bool),
	set_scissor_region:       proc(user_data: rawptr, region: Rectanglei),

	// Optional, for clip masks, transforms, filters and shaders.
	enable_clip_mask:         proc(user_data: rawptr, enable: bool),
	render_to_clip_mask:      proc(user_data: rawptr, operation: Clip_Mask_Operation, geometry: Compiled_Geometry_Handle, translation: Vector2f),
	// transform is nil for the identity.
	set_transform:            proc(user_data: rawptr, transform: ^Matrix4f),
	push_layer:               proc(user_data: rawptr) -> Layer_Handle,
	composite_layers:         proc(user_data: rawptr, source, destination: Layer_Handle, blend_mode: Blend_Mode, filters: []Compiled_Filter_Handle),
	pop_layer:                proc(user_data: rawptr),
	save_layer_as_texture:    proc(user_data: rawptr) -> Texture_Handle,
	save_layer_as_mask_image: proc(user_data: rawptr) -> Compiled_Filter_Handle,
	compile_filter:           proc(user_data: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Filter_Handle,
	release_filter:           proc(user_data: rawptr, filter: Compiled_Filter_Handle),
	compile_shader:           proc(user_data: rawptr, name: string, parameters: ^Dictionary) -> Compiled_Shader_Handle,
	render_shader:            proc(user_data: rawptr, shader: Compiled_Shader_Handle, geometry: Compiled_Geometry_Handle, translation: Vector2f, texture: Texture_Handle),
	release_shader:           proc(user_data: rawptr, shader: Compiled_Shader_Handle),

	callback_context:         runtime.Context,
}

/*
A font engine. RmlUi needs one to lay out and draw text: either install one with
set_font_engine_interface, or build the library with FREETYPE=1 for RmlUi's own engine.

generate_string appends meshes with mesh_list_add. Glyph textures come from a
Texture_Source (texture_source_init), which RmlUi turns into textures on demand. The
shutdown callback must release those textures (texture_source_release_textures), because
RmlUi destroys its render managers right after calling it.
*/
Font_Engine_Interface :: struct {
	user_data:                  rawptr,
	initialize:                 proc(user_data: rawptr),
	shutdown:                   proc(user_data: rawptr),
	load_font_face_file:        proc(user_data: rawptr, file_name: string, face_index: int, fallback_face: bool, weight: Font_Weight) -> bool,
	load_font_face_file_family: proc(user_data: rawptr, file_name: string, face_index: int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool,
	load_font_face_memory:      proc(user_data: rawptr, data: []u8, face_index: int, family: string, style: Font_Style, weight: Font_Weight, fallback_face: bool) -> bool,
	// Return 0 if no matching face exists.
	get_font_face_handle:       proc(user_data: rawptr, family: string, style: Font_Style, weight: Font_Weight, size: int) -> Font_Face_Handle,
	get_font_metrics:           proc(user_data: rawptr, face: Font_Face_Handle) -> Font_Metrics,
	get_string_width:           proc(user_data: rawptr, face: Font_Face_Handle, text: string, shaping: Text_Shaping_Context, prior_character: rune) -> int,
	// Append text meshes at the baseline position and return the width; colour includes text opacity, opacity is for font effects.
	generate_string:            proc(user_data: rawptr, render_manager: ^Render_Manager, face: Font_Face_Handle, effects: Font_Effects_Handle, text: string, position: Vector2f, colour: Colourb, opacity: f32, shaping: Text_Shaping_Context, mesh_list: ^Mesh_List) -> int,
	// Increase the version whenever generated geometry of the face would change.
	get_version:                proc(user_data: rawptr, face: Font_Face_Handle) -> int,
	release_font_resources:     proc(user_data: rawptr),
	callback_context:           runtime.Context,
}
