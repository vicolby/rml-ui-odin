package rmlui

import "base:runtime"

// Accessors for the parameters RmlUi passes to Render_Interface.compile_filter and compile_shader.

// Returns a parameter converted to a string. ok is false if the key is missing.
dictionary_get_string :: proc(dict: ^Dictionary, key: string, allocator := context.allocator) -> (value: string, ok: bool, err: runtime.Allocator_Error) {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	ok = rml_dictionary_get_string(dict, key, string_sink, &sink)
	return sink.result, ok, sink.err
}
