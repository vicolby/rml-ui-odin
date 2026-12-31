package tests

import "core:strings"
import "core:testing"

import "../backends/headless"
import rml "../rmlui"

WIDTH :: 320
HEIGHT :: 200

// A running RmlUi instance with a software renderer, the box font and a logging system
// interface. Tests run one at a time (ODIN_TEST_THREADS=1) because RmlUi is global.
Fixture :: struct {
	t:            ^testing.T,
	renderer:     headless.Software_Renderer,
	font:         headless.Box_Font,
	system:       rml.System_Interface,
	logs:         [dynamic]Log_Entry,
	time:         f64,
	ctx:          ^rml.Context,
	// Extra state for tests that install more system callbacks.
	system_state: ^System_State,
}

Log_Entry :: struct {
	type:    rml.Log_Type,
	message: string,
}

// With use_box_font = false the FreeType build's own font engine is used.
fixture_init :: proc(f: ^Fixture, t: ^testing.T, files: ^rml.File_Interface = nil, use_box_font := true, width := WIDTH, height := HEIGHT) -> bool {
	f.t = t
	f.logs = make([dynamic]Log_Entry)
	testing.expect_value(t, headless.software_renderer_init(&f.renderer, width, height), nil)
	headless.box_font_init(&f.font)
	f.system = rml.System_Interface {
		user_data = f,
		get_elapsed_time = proc(user_data: rawptr) -> f64 {
			return (^Fixture)(user_data).time
		},
		log_message = proc(user_data: rawptr, type: rml.Log_Type, message: string) -> bool {
			fixture := (^Fixture)(user_data)
			append(&fixture.logs, Log_Entry{type, strings.clone(message)})
			return true
		},
	}
	rml.set_system_interface(&f.system)
	if use_box_font {
		rml.set_font_engine_interface(&f.font.interface)
	}
	if files != nil {
		rml.set_file_interface(files)
	}
	if !testing.expect(t, rml.initialise(), "initialise failed") {
		return false
	}
	f.ctx = rml.create_context("test", {i32(width), i32(height)}, &f.renderer.interface)
	return testing.expect(t, f.ctx != nil, "create_context failed")
}

fixture_destroy :: proc(f: ^Fixture) {
	rml.shutdown()
	// RmlUi reports misuse through assert messages (only in DEBUG=1 builds); none may occur.
	for entry in f.logs {
		testing.expectf(f.t, entry.type != .Assert, "RmlUi assert: %s", entry.message)
	}
	headless.box_font_destroy(&f.font)
	headless.software_renderer_destroy(&f.renderer)
	for entry in f.logs {
		delete(entry.message)
	}
	delete(f.logs)
}

// Loads and shows a document, then runs one update so layout is done.
fixture_load :: proc(f: ^Fixture, rml_text: string) -> ^rml.Document {
	document := rml.context_load_document_from_memory(f.ctx, rml_text)
	if !testing.expect(f.t, document != nil, "document failed to load") {
		return nil
	}
	rml.document_show(document)
	rml.context_update(f.ctx)
	return document
}

fixture_render :: proc(f: ^Fixture) {
	headless.software_renderer_clear(&f.renderer)
	rml.context_update(f.ctx)
	rml.context_render(f.ctx)
}

// The number of logged messages of a type that contain text.
fixture_count_logs :: proc(f: ^Fixture, type: rml.Log_Type, text: string) -> int {
	n := 0
	for entry in f.logs {
		if entry.type == type && strings.contains(entry.message, text) {
			n += 1
		}
	}
	return n
}

by_id :: proc(document: ^rml.Document, id: string) -> ^rml.Element {
	return rml.element_get_element_by_id(rml.document_as_element(document), id)
}

// The number of pixels in [p0, p1) whose red channel is above 200.
fixture_count_bright_pixels :: proc(f: ^Fixture, p0, p1: [2]int) -> int {
	n := 0
	for y in p0.y ..< p1.y {
		for x in p0.x ..< p1.x {
			if headless.software_renderer_pixel(&f.renderer, x, y).r > 200 {
				n += 1
			}
		}
	}
	return n
}
