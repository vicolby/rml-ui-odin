/*
Odin bindings for RmlUi 6.3, the C++ HTML/CSS user interface library.

RmlUi has no C API, so these bindings call a small C shim (shim/rmlui_c.h)
that is compiled together with RmlUi into lib/librmlui_odin.a by the
repository Makefile.

Typical use:

	rmlui.set_system_interface(&system)       // optional
	rmlui.set_font_engine_interface(&fonts)   // unless built with FREETYPE=1
	rmlui.initialise()
	ctx := rmlui.create_context("main", {1280, 720}, &renderer)
	doc := rmlui.context_load_document(ctx, "ui.rml")
	rmlui.document_show(doc)
	for running {
		// feed input with context_process_*
		rmlui.context_update(ctx)
		rmlui.context_render(ctx)
	}
	rmlui.shutdown()

Conventions:
- Strings passed in are borrowed for the duration of the call; they need not be NUL-terminated.
- Strings returned as plain `string` are owned by RmlUi and stay valid until the object
  changes or is destroyed. Procedures that build a new string take an allocator.
- Interface structs (System_Interface, File_Interface, Render_Interface,
  Font_Engine_Interface, Event_Listener) hold ordinary Odin procedures. Their callbacks run
  with the context that was active when the interface was installed. A nil procedure
  falls back to RmlUi's default behaviour.
*/
package rmlui

import "base:runtime"

// Shuts RmlUi down. Every context and document is destroyed. Interfaces must be installed again before
// the next initialise.
shutdown :: proc() {
	rml_shutdown()
}

// Returns the RmlUi version string, for example "6.3".
get_version :: proc(allocator := context.allocator) -> (version: string, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	rml_get_version(string_sink, &sink)
	return sink.result, sink.err
}

// Creates a context. render_interface may be nil to use the one passed to set_render_interface.
// The render interface must outlive shutdown.
create_context :: proc(name: string, dimensions: Vector2i, render_interface: ^Render_Interface = nil) -> ^Context {
	if render_interface == nil {
		return rml_create_context(name, dimensions, nil)
	}
	table := c_render_interface(render_interface)
	return rml_create_context(name, dimensions, &table)
}

// Installs the system interface used for time, logging, translation and the clipboard.
// Call before initialise; iface must outlive shutdown. nil restores the default.
set_system_interface :: proc(iface: ^System_Interface) {
	if iface == nil {
		rml_set_system_interface(nil)
		return
	}
	table := c_system_interface(iface)
	rml_set_system_interface(&table)
}

// Installs the file interface RmlUi reads documents, style sheets and fonts through.
// Call before initialise; iface must outlive shutdown. nil restores the default (C stdio).
set_file_interface :: proc(iface: ^File_Interface) {
	if iface == nil {
		rml_set_file_interface(nil)
		return
	}
	table := c_file_interface(iface)
	rml_set_file_interface(&table)
}

// Installs the font engine. Required unless the library was built with FREETYPE=1.
// Call before initialise; iface must outlive shutdown. nil restores the default.
set_font_engine_interface :: proc(iface: ^Font_Engine_Interface) {
	if iface == nil {
		rml_set_font_engine_interface(nil)
		return
	}
	table := c_font_engine_interface(iface)
	rml_set_font_engine_interface(&table)
}

// Installs the render interface used by contexts created without one.
// Call before initialise; iface must outlive shutdown.
set_render_interface :: proc(iface: ^Render_Interface) {
	if iface == nil {
		rml_set_render_interface(nil)
		return
	}
	table := c_render_interface(iface)
	rml_set_render_interface(&table)
}
