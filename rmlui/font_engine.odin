package rmlui

import "base:runtime"
import "core:c"

/*
Font engine helpers: textures generated on demand and the mesh list that
Font_Engine_Interface.generate_string fills.
*/

// Called whenever RmlUi needs the texture, for each render interface that draws it.
// Call callback_texture_generate exactly once and return true on success.
Texture_Callback :: #type proc(user_data: rawptr, texture: ^Callback_Texture) -> bool

// A texture generated on demand, such as a glyph atlas.
Texture_Source :: struct {
	user_data:        rawptr,
	generate:         Texture_Callback,
	callback_context: runtime.Context, // Captured by texture_source_init.
	handle:           ^C_Texture_Source, // Set by texture_source_init.
}

// Creates the RmlUi side of a texture source. The source must not move until texture_source_destroy.
texture_source_init :: proc(source: ^Texture_Source) {
	assert(source.handle == nil, "texture source initialised twice")
	source.callback_context = context
	source.handle = rml_texture_source_create(proc "c" (user: rawptr, texture: ^Callback_Texture) -> bool {
		s := (^Texture_Source)(user)
		if s.generate == nil {
			return false
		}
		context = s.callback_context
		return s.generate(s.user_data, texture)
	}, source)
}

// Releases generated textures and invalidates cached font geometry. Textures are generated
// again when next used. During generate_string, pass its render_manager and mesh_list to
// refresh texture references in meshes already appended for earlier lines. Both may be nil
// when no pending meshes need refreshing.
// A font engine must call this (or texture_source_destroy) from its shutdown callback at the
// latest: RmlUi requires every render resource to be released before shutdown returns.
texture_source_release_textures :: proc(source: ^Texture_Source, render_manager: ^Render_Manager = nil, meshes: ^Mesh_List = nil) {
	if source.handle != nil {
		rml_texture_source_release_textures(source.handle, render_manager, meshes)
	}
}

// Destroys a texture source once no geometry uses it, for example from the font engine's
// shutdown callback.
texture_source_destroy :: proc(source: ^Texture_Source) {
	if source.handle != nil {
		rml_texture_source_destroy(source.handle)
		source.handle = nil
	}
}

// Appends a mesh drawn with the texture of source, or untextured when source is nil.
// Vertices and indices are copied.
mesh_list_add :: proc(list: ^Mesh_List, render_manager: ^Render_Manager, source: ^Texture_Source, vertices: []Vertex, indices: []c.int) {
	handle: ^C_Texture_Source
	if source != nil {
		assert(source.handle != nil, "call texture_source_init before using a texture source")
		handle = source.handle
	}
	rml_mesh_list_add(list, render_manager, handle, vertices, indices)
}

@(private)
C_Texture_Source :: struct {}
