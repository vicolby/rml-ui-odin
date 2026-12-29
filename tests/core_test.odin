package tests

import "core:testing"

import rml "../rmlui"

@(test)
test_version :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	version := rml.get_version(context.temp_allocator)
	testing.expect_value(t, version, rml.RMLUI_VERSION)
	testing.expect_value(t, rml.has_freetype_font_engine(), rml.RMLUI_FREETYPE)
}

@(test)
test_initialise_twice_in_sequence :: proc(t: ^testing.T) {
	for _ in 0 ..< 2 {
		f: Fixture
		if fixture_init(&f, t) {
			testing.expect(t, fixture_load(&f, `<rml><body><p id="p">hi</p></body></rml>`) != nil)
		}
		fixture_destroy(&f)
	}
}

@(test)
test_contexts :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	testing.expect_value(t, rml.get_num_contexts(), 1)
	testing.expect_value(t, rml.get_context("test"), f.ctx)
	testing.expect_value(t, rml.get_context_by_index(0), f.ctx)
	testing.expect_value(t, rml.context_get_name(f.ctx), "test")
	testing.expect_value(t, rml.context_get_dimensions(f.ctx), rml.Vector2i{WIDTH, HEIGHT})

	rml.context_set_dimensions(f.ctx, {100, 50})
	testing.expect_value(t, rml.context_get_dimensions(f.ctx), rml.Vector2i{100, 50})
	rml.context_set_density_independent_pixel_ratio(f.ctx, 2)
	testing.expect_value(t, rml.context_get_density_independent_pixel_ratio(f.ctx), 2)

	// A second context shares the render interface and with it the render manager.
	other := rml.create_context("other", {10, 10}, &f.renderer.interface)
	testing.expect(t, other != nil)
	testing.expect_value(t, rml.get_num_contexts(), 2)
	testing.expect(t, rml.remove_context("other"))
	testing.expect_value(t, rml.get_num_contexts(), 1)
	testing.expect(t, rml.get_context("other") == nil)
}

@(test)
test_documents_in_context :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	a := fixture_load(&f, `<rml><head><title>First</title></head><body id="a"></body></rml>`)
	b := fixture_load(&f, `<rml><head><title>Second</title></head><body id="b"></body></rml>`)
	if a == nil || b == nil {
		return
	}
	testing.expect_value(t, rml.context_get_num_documents(f.ctx), 2)
	testing.expect_value(t, rml.context_get_document(f.ctx, "b"), b)
	testing.expect_value(t, rml.document_get_title(a), "First")
	testing.expect_value(t, rml.document_get_source_url(a), "[document from memory]")
	testing.expect_value(t, rml.document_get_context(a), f.ctx)

	rml.document_set_title(a, "Renamed")
	testing.expect_value(t, rml.document_get_title(a), "Renamed")

	rml.document_show(a, .Modal)
	testing.expect(t, rml.document_is_modal(a))
	rml.document_hide(a)
	testing.expect(t, !rml.element_is_visible(rml.document_as_element(a)))

	rml.context_unload_document(f.ctx, a)
	rml.context_update(f.ctx)
	testing.expect_value(t, rml.context_get_num_documents(f.ctx), 1)
	testing.expect_value(t, rml.context_get_document_by_index(f.ctx, 0), b)

	rml.context_unload_all_documents(f.ctx)
	rml.context_update(f.ctx)
	testing.expect_value(t, rml.context_get_num_documents(f.ctx), 0)
}

@(test)
test_load_document_reports_errors :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := rml.context_load_document(f.ctx, "does/not/exist.rml")
	testing.expect(t, document == nil)
	testing.expect(t, fixture_count_logs(&f, .Warning, "does/not/exist.rml") == 1, "a missing file is logged as a warning")
}

@(test)
test_default_render_interface :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	// Contexts created without a render interface use the default one, which must be set before initialise.
	rml.shutdown()
	rml.set_system_interface(&f.system)
	rml.set_font_engine_interface(&f.font.interface)
	rml.set_render_interface(&f.renderer.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	f.ctx = rml.create_context("test", {WIDTH, HEIGHT})
	if !testing.expect(t, f.ctx != nil) {
		return
	}
	if fixture_load(&f, `<rml><head><style>body { display: block; width: 100%; height: 100%; background-color: #ff0000; }</style></head><body/></rml>`) == nil {
		return
	}
	fixture_render(&f)
	testing.expect(t, f.renderer.draw_calls > 0)
	testing.expect_value(t, fixture_count_bright_pixels(&f, {0, 0}, {WIDTH, HEIGHT}), WIDTH * HEIGHT)
}
