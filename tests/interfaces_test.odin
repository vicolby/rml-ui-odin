package tests

import "core:strings"
import "core:testing"

import rml "../rmlui"

// ---- File interface: an in-memory file system ----------------------------------

Memory_Files :: struct {
	files:  map[string]string,
	open:   map[rml.File_Handle]Open_File,
	next:   uintptr,
	opened: [dynamic]string,
}

Open_File :: struct {
	data:   string,
	offset: int,
}

memory_files_interface :: proc(m: ^Memory_Files) -> rml.File_Interface {
	return {
		user_data = m,
		open = proc(user_data: rawptr, path: string) -> rml.File_Handle {
			m := (^Memory_Files)(user_data)
			append(&m.opened, strings.clone(path, context.temp_allocator))
			data, ok := m.files[path]
			if !ok {
				return 0
			}
			m.next += 1
			m.open[rml.File_Handle(m.next)] = {data = data}
			return rml.File_Handle(m.next)
		},
		close = proc(user_data: rawptr, file: rml.File_Handle) {
			delete_key(&(^Memory_Files)(user_data).open, file)
		},
		read = proc(user_data: rawptr, buffer: []byte, file: rml.File_Handle) -> int {
			f := &(^Memory_Files)(user_data).open[file]
			n := copy(buffer, f.data[f.offset:])
			f.offset += n
			return n
		},
		seek = proc(user_data: rawptr, file: rml.File_Handle, offset: int, origin: rml.Seek_Origin) -> bool {
			f := &(^Memory_Files)(user_data).open[file]
			base: int
			switch origin {
			case .Set:
				base = 0
			case .Current:
				base = f.offset
			case .End:
				base = len(f.data)
			}
			if base + offset < 0 || base + offset > len(f.data) {
				return false
			}
			f.offset = base + offset
			return true
		},
		tell = proc(user_data: rawptr, file: rml.File_Handle) -> int {
			return (^Memory_Files)(user_data).open[file].offset
		},
	}
}

@(test)
test_file_interface_loads_documents_and_style_sheets :: proc(t: ^testing.T) {
	m: Memory_Files
	m.files["ui/main.rml"] = `<rml><head><link type="text/rcss" href="style.rcss"/></head><body><div id="box"/></body></rml>`
	m.files["ui/style.rcss"] = `body { display: block; font-family: test; } #box { display: block; width: 33px; height: 10px; }`
	defer delete(m.files)
	defer delete(m.open)
	defer delete(m.opened)
	files := memory_files_interface(&m)

	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t, &files) {
		return
	}
	document := rml.context_load_document(f.ctx, "ui/main.rml")
	if !testing.expect(t, document != nil, "document should load through the Odin file interface") {
		return
	}
	rml.context_update(f.ctx)
	testing.expect_value(t, rml.document_get_source_url(document), "ui/main.rml")
	testing.expect_value(t, rml.element_get_client_width(by_id(document, "box")), 33)
	testing.expect(t, slice_contains(m.opened[:], "ui/style.rcss"), "the style sheet path is resolved relative to the document")
	testing.expect_value(t, len(m.open), 0) // Every file was closed.
}

// ---- System interface: translation, paths and clipboard ---------------------

System_State :: struct {
	clipboard: string,
	joins:     int,
}

@(test)
test_system_interface_callbacks :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	// Reinstall the system interface with more callbacks; the fixture's logger stays.
	rml.shutdown()
	state := System_State{clipboard = "pasted"}
	f.system.translate_string = proc(_: rawptr, input: string) -> (string, int) {
		if input == "[greeting]" {
			return "Hello", 1
		}
		return input, 0
	}
	f.system.get_clipboard_text = proc(user_data: rawptr) -> string {
		return (^Fixture)(user_data).system_state.clipboard
	}
	f.system.set_clipboard_text = proc(user_data: rawptr, text: string) {
		s := (^Fixture)(user_data).system_state
		s.clipboard = strings.clone(text, context.temp_allocator)
	}
	f.system.join_path = proc(user_data: rawptr, document_path, path: string) -> string {
		(^Fixture)(user_data).system_state.joins += 1
		return strings.concatenate({"joined/", path}, context.temp_allocator)
	}
	f.system_state = &state
	rml.set_system_interface(&f.system)
	rml.set_font_engine_interface(&f.font.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	f.ctx = rml.create_context("test", {WIDTH, HEIGHT}, &f.renderer.interface)

	document := fixture_load(&f, `<rml><head><style>body { display: block; font-family: test; } input { display: block; width: 100px; height: 20px; }</style></head>
		<body><p id="p">[greeting]</p><input id="field" type="text" value=""/><img id="img" src="picture.png"/></body></rml>`)
	if document == nil {
		return
	}
	text := rml.element_get_first_child(by_id(document, "p"))
	inner := rml.element_get_inner_rml(rml.element_get_parent_node(text), context.temp_allocator)
	testing.expect_value(t, inner, "Hello")
	testing.expect(t, state.joins > 0, "image sources are resolved through join_path")

	// Paste with Ctrl+V into a focused text field reads the clipboard through the interface.
	field := by_id(document, "field")
	rml.element_focus(field)
	rml.context_process_key_down(f.ctx, .V, {.Ctrl})
	rml.context_update(f.ctx)
	value, _, _ := rml.element_get_attribute(field, "value", context.temp_allocator)
	testing.expect_value(t, value, "pasted")

	// Select all and copy writes the clipboard.
	rml.context_process_key_down(f.ctx, .A, {.Ctrl})
	rml.context_process_key_down(f.ctx, .C, {.Ctrl})
	testing.expect_value(t, state.clipboard, "pasted")
	state.clipboard = ""
	rml.context_process_key_down(f.ctx, .C, {.Ctrl})
	testing.expect_value(t, state.clipboard, "pasted")
}

// ---- Render interface: optional procedures --------------------------------------

Recording_Renderer :: struct {
	using interface: rml.Render_Interface,
	next:            uintptr,
	transforms:      int,
	identity_resets: int,
	layers_pushed:   int,
	layers_popped:   int,
	filters:         [dynamic]string,
	filter_value:    f32,
	composited:      int,
	released:        int,
	geometries:      int,
}

recording_renderer :: proc(r: ^Recording_Renderer) {
	r.user_data = r
	r.compile_geometry = proc(user_data: rawptr, _: []rml.Vertex, _: []i32) -> rml.Compiled_Geometry_Handle {
		r := (^Recording_Renderer)(user_data)
		r.next += 1
		r.geometries += 1
		return rml.Compiled_Geometry_Handle(r.next)
	}
	r.release_geometry = proc(user_data: rawptr, _: rml.Compiled_Geometry_Handle) {
		(^Recording_Renderer)(user_data).geometries -= 1
	}
	r.set_transform = proc(user_data: rawptr, transform: ^rml.Matrix4f) {
		r := (^Recording_Renderer)(user_data)
		if transform == nil {
			r.identity_resets += 1
		} else {
			r.transforms += 1
		}
	}
	r.push_layer = proc(user_data: rawptr) -> rml.Layer_Handle {
		r := (^Recording_Renderer)(user_data)
		r.layers_pushed += 1
		return rml.Layer_Handle(r.layers_pushed)
	}
	r.pop_layer = proc(user_data: rawptr) {
		(^Recording_Renderer)(user_data).layers_popped += 1
	}
	r.compile_filter = proc(user_data: rawptr, name: string, parameters: ^rml.Dictionary) -> rml.Compiled_Filter_Handle {
		r := (^Recording_Renderer)(user_data)
		append(&r.filters, strings.clone(name, context.temp_allocator))
		r.filter_value = rml.dictionary_get_float(parameters, "value", -1)
		r.next += 1
		return rml.Compiled_Filter_Handle(r.next)
	}
	r.composite_layers = proc(user_data: rawptr, _, _: rml.Layer_Handle, _: rml.Blend_Mode, filters: []rml.Compiled_Filter_Handle) {
		(^Recording_Renderer)(user_data).composited += len(filters)
	}
	r.release_filter = proc(user_data: rawptr, _: rml.Compiled_Filter_Handle) {
		(^Recording_Renderer)(user_data).released += 1
	}
}

@(test)
test_render_interface_optional_procedures :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	r: Recording_Renderer
	defer delete(r.filters)
	recording_renderer(&r)
	ctx := rml.create_context("recording", {200, 200}, &r.interface)
	document := rml.context_load_document_from_memory(ctx, `<rml><head><style>
		body { display: block; font-family: test; }
		#turned { display: block; width: 50px; height: 50px; transform: rotate(10deg); background-color: red; }
		#faded { display: block; width: 50px; height: 50px; filter: opacity(0.25); background-color: blue; }
	</style></head><body><div id="turned"/><div id="faded"/></body></rml>`)
	if !testing.expect(t, document != nil) {
		return
	}
	rml.document_show(document)
	rml.context_update(ctx)
	rml.context_render(ctx)

	testing.expect(t, r.transforms > 0, "a transformed element sets a transform")
	testing.expect(t, r.identity_resets > 0, "the transform is reset afterwards")
	testing.expect(t, r.layers_pushed > 0 && r.layers_pushed == r.layers_popped, "filters render through balanced layers")
	testing.expect(t, slice_contains(r.filters[:], "opacity"), "the opacity filter is compiled")
	testing.expect_value(t, r.filter_value, 0.25)
	testing.expect(t, r.composited > 0, "the layer is composited with the filter")

	testing.expect(t, rml.remove_context("recording"))
	testing.expect_value(t, r.geometries, 0)
	testing.expect_value(t, r.released, len(r.filters))
}
