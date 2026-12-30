#+build darwin

package tests

import "core:os"
import "core:testing"

import "../backends/coretext"
import rml "../rmlui"

// RmlTest Sans, a font generated for these tests and released under CC0 1.0 (public domain): 1000 units per em, ascent 800, descent 200,
// line gap 100, x-height 500, underline 100 below the baseline and 50 thick. Advances:
// space 250, A 700, V 700, W 900, i 250, U+00E9 500, U+2026 1000, everything else (.notdef) 500.
// The only kerning pair is A V, -200. At 100px every number is a tenth of its unit value.
TEST_FONT :: #directory + "fonts/RmlTestSans-Regular.ttf"
TEST_FAMILY :: "RmlTest Sans"

// A running font engine, initialised the way RmlUi does it.
Coretext_Fixture :: struct {
	engine: coretext.Font_Engine,
}

coretext_fixture_init :: proc(f: ^Coretext_Fixture) {
	coretext.font_engine_init(&f.engine)
	f.engine.initialize(f.engine.user_data)
}

coretext_fixture_destroy :: proc(f: ^Coretext_Fixture) {
	f.engine.shutdown(f.engine.user_data)
	coretext.font_engine_destroy(&f.engine)
}

// Loads the test font and returns the handle of its 100px face.
coretext_test_face :: proc(t: ^testing.T, f: ^Coretext_Fixture, size := 100) -> rml.Font_Face_Handle {
	e := &f.engine
	if !testing.expect(t, e.load_font_face_file(e.user_data, TEST_FONT, 0, false, .Auto)) {
		return 0
	}
	face := e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, size)
	testing.expect(t, face != 0)
	return face
}

coretext_width :: proc(f: ^Coretext_Fixture, face: rml.Font_Face_Handle, text: string, prior: rune = 0, shaping := rml.Text_Shaping_Context{}) -> int {
	return f.engine.get_string_width(f.engine.user_data, face, text, shaping, prior)
}

expect_near :: proc(t: ^testing.T, got, want: f32, loc := #caller_location) {
	testing.expectf(t, abs(got - want) < 0.01, "expected %v, got %v", want, got, loc = loc)
}

@(test)
test_coretext_load_file_and_memory :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	e := &f.engine

	testing.expect(t, e.load_font_face_file(e.user_data, TEST_FONT, 0, false, .Auto))
	testing.expect(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 20) != 0)

	data, err := os.read_entire_file(TEST_FONT, context.allocator)
	defer delete(data)
	if !testing.expect(t, err == nil) {
		return
	}
	testing.expect(t, e.load_font_face_memory(e.user_data, data, 0, "Memory Face", .Italic, .Bold, false))
	testing.expect(t, e.get_font_face_handle(e.user_data, "Memory Face", .Italic, .Bold, 20) != 0)
	testing.expect(t, e.load_font_face_file_family(e.user_data, TEST_FONT, 0, "Family Face", .Normal, rml.Font_Weight(300), true))
	testing.expect_value(t, coretext.font_engine_face_count(&f.engine), 3)
	// Fallback faces are not found by family.
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "Family Face", .Normal, rml.Font_Weight(300), 20), 0)
}

// The test font with its OS/2 usWeightClass set to weight, as a font at that weight would have it.
coretext_font_with_weight :: proc(data: []u8, weight: u16) -> []u8 {
	be16 :: proc(b: []u8) -> int {return int(b[0]) << 8 | int(b[1])}
	be32 :: proc(b: []u8) -> int {return be16(b[:2]) << 16 | be16(b[2:4])}
	font := make([]u8, len(data))
	copy(font, data)
	for i in 0 ..< be16(font[4:6]) {
		record := font[12 + 16 * i:][:16]
		if string(record[:4]) == "OS/2" {
			// usWeightClass is the big-endian u16 at offset 4 of the OS/2 table.
			offset := be32(record[8:12]) + 4
			font[offset], font[offset + 1] = u8(weight >> 8), u8(weight)
		}
	}
	return font
}

@(test)
test_coretext_auto_weight_from_font :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	e := &f.engine

	data, err := os.read_entire_file(TEST_FONT, context.allocator)
	defer delete(data)
	if !testing.expect(t, err == nil) {
		return
	}
	light, medium := coretext_font_with_weight(data, 300), coretext_font_with_weight(data, 500)
	defer delete(light)
	defer delete(medium)
	// Loaded the way an app loads Light, Regular and Medium files of one family, leaving the weight to the font.
	testing.expect(t, e.load_font_face_memory(e.user_data, data, 0, "Weights", .Normal, .Auto, false))
	testing.expect(t, e.load_font_face_memory(e.user_data, light, 0, "Weights", .Normal, .Auto, false))
	testing.expect(t, e.load_font_face_memory(e.user_data, medium, 0, "Weights", .Normal, .Auto, false))

	regular_face := e.get_font_face_handle(e.user_data, "Weights", .Normal, .Normal, 20)
	light_face := e.get_font_face_handle(e.user_data, "Weights", .Normal, rml.Font_Weight(300), 20)
	medium_face := e.get_font_face_handle(e.user_data, "Weights", .Normal, rml.Font_Weight(500), 20)
	testing.expect(t, regular_face != 0 && light_face != 0 && medium_face != 0)
	testing.expect(t, light_face != regular_face && medium_face != regular_face && light_face != medium_face)
	// Requests between weights pick the closest loaded face.
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "Weights", .Normal, rml.Font_Weight(320), 20), light_face)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "Weights", .Normal, rml.Font_Weight(480), 20), medium_face)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "Weights", .Normal, .Bold, 20), medium_face)
}

@(test)
test_coretext_load_garbage_fails :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	e := &f.engine

	// A PNG is a readable file that is not a font.
	testing.expect(t, !e.load_font_face_file(e.user_data, #directory + "texture_fixture.png", 0, false, .Auto))
	testing.expect(t, !e.load_font_face_file(e.user_data, "does/not/exist.ttf", 0, false, .Auto))
	testing.expect(t, !e.load_font_face_file_family(e.user_data, "does/not/exist.ttf", 0, "x", .Normal, .Auto, false))
	garbage := []u8{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16}
	testing.expect(t, !e.load_font_face_memory(e.user_data, garbage, 0, "x", .Normal, .Auto, false))
	testing.expect(t, !e.load_font_face_memory(e.user_data, nil, 0, "x", .Normal, .Auto, false))

	// A valid font with a face index it does not have.
	data, err := os.read_entire_file(TEST_FONT, context.allocator)
	defer delete(data)
	if testing.expect(t, err == nil) {
		testing.expect(t, !e.load_font_face_memory(e.user_data, data, 1, "x", .Normal, .Auto, false))
		testing.expect(t, !e.load_font_face_memory(e.user_data, data, -1, "x", .Normal, .Auto, false))
	}
	testing.expect_value(t, coretext.font_engine_face_count(&f.engine), 0)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "x", .Normal, .Normal, 20), 0)
}

@(test)
test_coretext_face_handles :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	e := &f.engine
	face := coretext_test_face(t, &f, 20)

	// The same request gives the same handle; family matching ignores case.
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 20), face)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "rmltest sans", .Normal, .Auto, 20), face)
	// Another size is another handle; misses give 0.
	other := e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 21)
	testing.expect(t, other != 0 && other != face)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, "No Such Family", .Normal, .Normal, 20), 0)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 0), 0)
	// A style or weight that was not loaded resolves to the closest face.
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Italic, .Bold, 20) != 0, true)
	// The version is constant, and unknown handles are harmless.
	testing.expect_value(t, e.get_font_metrics(e.user_data, 0), rml.Font_Metrics{})
	testing.expect_value(t, e.get_font_metrics(e.user_data, 9999), rml.Font_Metrics{})
	testing.expect_value(t, coretext_width(&f, 9999, "abc"), 0)
	testing.expect_value(t, e.get_version(e.user_data, face), 0)
	testing.expect_value(t, coretext_width(&f, face, "iiii"), 20)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 22) != 0, true)
	testing.expect_value(t, e.get_version(e.user_data, face), 0)

	e.release_font_resources(e.user_data)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 20), face)
	e.shutdown(e.user_data)
	testing.expect_value(t, e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, 20), 0)
}

@(test)
test_coretext_metrics :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	m := f.engine.get_font_metrics(f.engine.user_data, face)

	testing.expect_value(t, m.size, 100)
	// CoreText converts font units with a float scale, so allow a hundredth of a pixel.
	expect_near(t, m.ascent, 80)
	expect_near(t, m.descent, 20)
	expect_near(t, m.line_spacing, 110)
	expect_near(t, m.x_height, 50)
	expect_near(t, m.underline_position, 10)
	expect_near(t, m.underline_thickness, 5)
	testing.expect(t, m.has_ellipsis)
}

@(test)
test_coretext_string_width :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)

	testing.expect_value(t, coretext_width(&f, face, ""), 0)
	testing.expect_value(t, coretext_width(&f, face, "i"), 25)
	testing.expect_value(t, coretext_width(&f, face, "iiii"), 100)
	testing.expect_value(t, coretext_width(&f, face, "WWWW"), 360)
	testing.expect_value(t, coretext_width(&f, face, "i W"), 140)
	// Multi-byte: "é" is two bytes but one character, the ellipsis three.
	testing.expect_value(t, coretext_width(&f, face, "é"), 50)
	testing.expect_value(t, coretext_width(&f, face, "iéi…"), 200)
	// A character the font lacks still measures something, and emoji (outside the BMP) do not crash.
	testing.expect(t, coretext_width(&f, face, "?") > 0)
	testing.expect(t, coretext_width(&f, face, "😀") > 0)
	testing.expect(t, coretext_width(&f, face, "i😀👨‍👩‍👧i") > coretext_width(&f, face, "ii"))
	// Invalid UTF-8 is measured as replacement characters instead of failing.
	testing.expect(t, coretext_width(&f, face, "i\xff\xfei") > 50)
	// Letter spacing adds to every character; a smaller size is proportionally narrower.
	testing.expect_value(t, coretext_width(&f, face, "iiii", shaping = {letter_spacing = 2}), 108)
	small := f.engine.get_font_face_handle(f.engine.user_data, TEST_FAMILY, .Normal, .Normal, 50)
	testing.expect_value(t, coretext_width(&f, small, "WWWW"), 180)
}

@(test)
test_coretext_kerning :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)

	// A V is kerned by -20 at 100px.
	testing.expect_value(t, coretext_width(&f, face, "AV"), 120)
	testing.expect_value(t, coretext_width(&f, face, "AV", shaping = {font_kerning = .None}), 140)
	testing.expect_value(t, coretext_width(&f, face, "AV", shaping = {font_kerning = .Normal}), 120)
	// Across text segments the prior character kerns with the first one: "V" after "A".
	testing.expect_value(t, coretext_width(&f, face, "V"), 70)
	testing.expect_value(t, coretext_width(&f, face, "V", 'A'), 50)
	testing.expect_value(t, coretext_width(&f, face, "V", 'A', {font_kerning = .None}), 70)
	// Without a kerning pair the prior character changes nothing.
	testing.expect_value(t, coretext_width(&f, face, "V", 'i'), 70)
	testing.expect_value(t, coretext_width(&f, face, "V", 'é'), 70)
}

@(test)
test_coretext_metric_and_width_relations :: proc(t: ^testing.T) {
	// Relations that hold for any font, so they would survive swapping in a system font.
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	m := f.engine.get_font_metrics(f.engine.user_data, face)
	testing.expect(t, m.ascent > 0)
	testing.expect(t, m.descent >= 0)
	testing.expect(t, m.line_spacing >= m.ascent + m.descent)
	testing.expect(t, coretext_width(&f, face, "WWWW") > coretext_width(&f, face, "iiii"))
	testing.expect(t, coretext_width(&f, face, "iiii") > coretext_width(&f, face, "ii"))
	testing.expect(t, coretext_width(&f, face, "AV") <= coretext_width(&f, face, "A") + coretext_width(&f, face, "V"))
}

@(test)
test_coretext_generate_string_draws_nothing :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	// Glyph drawing is the next slice: the width comes back, no mesh is requested.
	width := f.engine.generate_string(f.engine.user_data, nil, face, 0, "iiii", {0, 0}, {255, 255, 255, 255}, 1, {}, nil)
	testing.expect_value(t, width, 100)
}

CORETEXT_LAYOUT_DOCUMENT :: `<rml><head><style>
	body { display: block; width: 100%; height: 100%; font-family: "RmlTest Sans"; font-size: 40px; }
	#box { display: inline-block; }
	#kern { display: inline-block; }
</style></head><body><div id="box">WiWi</div><br/><div id="kern">AVAV</div></body></rml>`

@(test)
test_coretext_layout_through_rmlui :: proc(t: ^testing.T) {
	// The engine outlives rml.shutdown, which fixture_destroy calls, so it is destroyed last.
	engine: coretext.Font_Engine
	coretext.font_engine_init(&engine)
	defer coretext.font_engine_destroy(&engine)
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	// Swap the box font for the CoreText engine.
	rml.shutdown()
	rml.set_system_interface(&f.system)
	rml.set_font_engine_interface(&engine.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	f.ctx = rml.create_context("test", {WIDTH, HEIGHT}, &f.renderer.interface)
	if !testing.expect(t, f.ctx != nil) {
		return
	}
	testing.expect(t, rml.load_font_face(TEST_FONT))
	document := fixture_load(&f, CORETEXT_LAYOUT_DOCUMENT)
	if document == nil {
		return
	}

	// "WiWi" at 40px: 2 * (36 + 10) = 92. "AVAV": 4 * 28 - 2 * 8 kerning (A V pairs) = 96, kerning
	// across the V A boundary is none.
	box, kern := by_id(document, "box"), by_id(document, "kern")
	testing.expect_value(t, rml.element_get_offset_width(box), f32(92))
	testing.expect_value(t, rml.element_get_offset_width(kern), f32(96))
	metrics_width := f32(engine.get_string_width(engine.user_data, engine.get_font_face_handle(engine.user_data, "RmlTest Sans", .Normal, .Normal, 40), "WiWi", {}, 0))
	testing.expect_value(t, rml.element_get_offset_width(box), metrics_width)
	testing.expect(t, rml.element_get_offset_height(box) > 0)
}
