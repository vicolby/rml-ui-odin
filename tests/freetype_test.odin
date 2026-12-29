package tests

import "core:testing"

import rml "../rmlui"

// Run from the repository root, as `make test FREETYPE=1` does.
FONT_PATH :: "vendor/RmlUi/Samples/assets/LatoLatin-Regular.ttf"

@(test)
test_freetype_font_engine_renders_text :: proc(t: ^testing.T) {
	when !rml.RMLUI_FREETYPE {
		return
	} else {
		f: Fixture
		defer fixture_destroy(&f)
		if !fixture_init(&f, t, use_box_font = false) {
			return
		}
		testing.expect(t, rml.has_freetype_font_engine())
		if !testing.expect(t, rml.load_font_face(FONT_PATH), "font should load") {
			return
		}
		document := fixture_load(&f, `<rml><head><style>
			body { display: block; background-color: #000000; font-family: LatoLatin; font-size: 32px; color: #ffffff; }
		</style></head><body><span id="text">Hello</span></body></rml>`)
		if document == nil {
			return
		}
		fixture_render(&f)
		width := rml.element_get_offset_width(by_id(document, "text"))
		testing.expectf(t, width > 40, "text is measured by FreeType, got width %v", width)

		// Some glyph pixels are drawn white inside the text box.
		lit := fixture_count_bright_pixels(&f, {0, 0}, {100, 50})
		testing.expectf(t, lit > 50, "expected glyph pixels, found %d", lit)
	}
}
