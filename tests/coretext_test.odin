#+build darwin

package tests

import "core:fmt"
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

// Lays out text at the origin of a 100px face and returns the quads.
coretext_quads :: proc(f: ^Coretext_Fixture, face: rml.Font_Face_Handle, text: string, shaping := rml.Text_Shaping_Context{}) -> (quads: [dynamic]coretext.Glyph_Quad, width: int) {
	width = coretext.font_engine_layout_string(&f.engine, face, text, {0, 0}, shaping, &quads)
	return
}

// The number of atlas pixels of the page with coverage, in [min, max) (page pixel coordinates).
coretext_coverage :: proc(f: ^Coretext_Fixture, page: int, min, max: [2]int) -> int {
	pixels := coretext.font_engine_atlas_pixels(&f.engine, page)
	n := 0
	for y in min.y ..< max.y {
		for x in min.x ..< max.x {
			if pixels[4 * (y * coretext.ATLAS_SIZE + x) + 3] != 0 {
				n += 1
			}
		}
	}
	return n
}

@(test)
test_coretext_draws_glyph_into_atlas :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	quads, width := coretext_quads(&f, face, "W")
	defer delete(quads)
	testing.expect_value(t, width, 90)
	if !testing.expect_value(t, len(quads), 1) {
		return
	}
	q := quads[0]
	// W is a box 80 wide and 70 high, 5 right of its origin; the bitmap has 1px of padding
	// around it, so the quad is [4, 86) x [-71, 1) around the baseline origin.
	testing.expect_value(t, q.min, rml.Vector2f{4, -71})
	testing.expect_value(t, q.max, rml.Vector2f{86, 1})

	// The atlas pixels of the quad: padding is empty, the box is solid.
	size := f32(coretext.ATLAS_SIZE)
	origin := [2]int{int(q.uv_min.x * size + 0.5), int(q.uv_min.y * size + 0.5)}
	testing.expect_value(t, origin, [2]int{0, 0})
	pixels := coretext.font_engine_atlas_pixels(&f.engine, q.page)
	at :: proc(pixels: []u8, x, y: int) -> [4]u8 {
		i := 4 * (y * coretext.ATLAS_SIZE + x)
		return {pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]}
	}
	testing.expect_value(t, at(pixels, origin.x, origin.y), [4]u8{})
	testing.expect_value(t, at(pixels, origin.x + 41, origin.y + 36), [4]u8{255, 255, 255, 255})
	testing.expect_value(t, coretext_coverage(&f, q.page, origin + {1, 1}, origin + {81, 71}), 80 * 70)
	// Nothing is drawn outside the glyph's bitmap.
	testing.expect_value(t, coretext_coverage(&f, q.page, {0, 0}, {coretext.ATLAS_SIZE, coretext.ATLAS_SIZE}), 80 * 70)
}

@(test)
test_coretext_glyph_bitmap_size_limit :: proc(t: ^testing.T) {
	font: Coretext_Fixture
	coretext_fixture_init(&font)
	defer coretext.font_engine_destroy(&font.engine)
	e := &font.engine
	rml.set_font_engine_interface(&e.interface)
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t, use_box_font = false) {
		return
	}
	if !testing.expect(t, rml.load_font_face(TEST_FONT)) {
		return
	}
	oversized := []struct {
		text:        string,
		size, width: int,
	} {
		{"W", 640, 576},
		{"A", 800, 560},
		{"W", 700, 630},
	}
	for c, i in oversized {
		face := e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, c.size)
		if !testing.expect(t, face != 0) {
			return
		}
		for _ in 0 ..< 3 {
			quads, width := coretext_quads(&font, face, c.text)
			defer delete(quads)
			testing.expect_value(t, len(quads), 0)
			testing.expect_value(t, width, c.width)
			testing.expect_value(t, coretext_width(&font, face, c.text), c.width)
			testing.expect_value(t, e.generate_string(e.user_data, nil, face, 0, c.text, {}, {255, 255, 255, 255}, 1, {}, nil), c.width)
			testing.expect_value(t, fixture_count_logs(&f, .Warning, "CoreText glyph"), i + 1)
		}
	}
	testing.expect_value(t, coretext.font_engine_atlas_stats(e).pages, 0)
	testing.expect_value(t, fixture_count_logs(&f, .Warning, "512x512 limit including padding"), len(oversized))

	supported := []struct {
		text:        string,
		size, width: int,
		bitmap:      rml.Vector2f,
	} {
		{"W", 635, 572, {511, 447}},
		{"A", 727, 509, {439, 511}},
	}
	for c in supported {
		face := e.get_font_face_handle(e.user_data, TEST_FAMILY, .Normal, .Normal, c.size)
		quads, width := coretext_quads(&font, face, c.text)
		defer delete(quads)
		testing.expect_value(t, width, c.width)
		if !testing.expect_value(t, len(quads), 1) {
			continue
		}
		testing.expect_value(t, quads[0].max - quads[0].min, c.bitmap)
		testing.expect(t, coretext_coverage(&font, quads[0].page, {0, 0}, {coretext.ATLAS_SIZE, coretext.ATLAS_SIZE}) > 0)
	}
	testing.expect_value(t, fixture_count_logs(&f, .Warning, "CoreText glyph"), len(oversized))
}

@(test)
test_coretext_empty_and_space_draw_nothing :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	for text in ([]string{"", " ", "   "}) {
		quads, width := coretext_quads(&f, face, text)
		defer delete(quads)
		testing.expect_value(t, len(quads), 0)
		testing.expect_value(t, width, coretext_width(&f, face, text))
	}
	// A space has no pixels: no atlas page holds coverage.
	stats := coretext.font_engine_atlas_stats(&f.engine)
	for page in 0 ..< stats.pages {
		testing.expect_value(t, coretext_coverage(&f, page, {0, 0}, {coretext.ATLAS_SIZE, coretext.ATLAS_SIZE}), 0)
	}
	// generate_string takes the same path, and a nil mesh list is allowed for text without geometry.
	e := &f.engine
	testing.expect_value(t, e.generate_string(e.user_data, nil, face, 0, "", {0, 0}, {255, 255, 255, 255}, 1, {}, nil), 0)
	testing.expect_value(t, e.generate_string(e.user_data, nil, face, 0, " ", {0, 0}, {255, 255, 255, 255}, 1, {}, nil), 25)
	// An unknown handle draws nothing and measures nothing.
	quads, width := coretext_quads(&f, 99, "W")
	defer delete(quads)
	testing.expect_value(t, len(quads) + width, 0)
}

@(test)
test_coretext_repeated_strings_reuse_cached_glyphs :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	first, _ := coretext_quads(&f, face, "WAW")
	defer delete(first)
	before := coretext.font_engine_atlas_stats(&f.engine)
	testing.expect_value(t, before.glyphs, 2)
	testing.expect_value(t, before.rasterized, 2)
	testing.expect_value(t, before.pages, 1)
	for _ in 0 ..< 3 {
		again, _ := coretext_quads(&f, face, "WAW")
		defer delete(again)
		testing.expect_value(t, len(again), len(first))
		for q, i in again {
			testing.expect_value(t, q, first[i])
		}
	}
	testing.expect_value(t, coretext.font_engine_atlas_stats(&f.engine), before)

	// Another size is another glyph; many sizes of the glyph fill a page and open a second one.
	for size in 101 ..< 140 {
		bigger := f.engine.get_font_face_handle(f.engine.user_data, TEST_FAMILY, .Normal, .Normal, size)
		quads, _ := coretext_quads(&f, bigger, "W")
		delete(quads)
	}
	after := coretext.font_engine_atlas_stats(&f.engine)
	testing.expect(t, after.pages > 1)
	testing.expect_value(t, after.glyphs, 2 + 39)
	// Cached glyphs keep their page when the atlas has grown.
	again, _ := coretext_quads(&f, face, "WAW")
	defer delete(again)
	testing.expect_value(t, again[0], first[0])
}

@(test)
test_coretext_quads_advance_by_measured_widths :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	// W advances 90.
	quads, width := coretext_quads(&f, face, "WW")
	defer delete(quads)
	testing.expect_value(t, width, 180)
	if testing.expect_value(t, len(quads), 2) {
		testing.expect_value(t, quads[1].min.x - quads[0].min.x, 90)
		testing.expect_value(t, quads[1].min.y, quads[0].min.y)
	}
	// The quads of a string follow its measured prefixes.
	prefix := coretext_width(&f, face, "W")
	testing.expect_value(t, prefix, 90)

	// A V after an A is kerned by -20 on top of the 70 advance.
	kerned, kerned_width := coretext_quads(&f, face, "AV")
	defer delete(kerned)
	testing.expect_value(t, kerned_width, 120)
	if testing.expect_value(t, len(kerned), 2) {
		testing.expect_value(t, kerned[1].min.x - kerned[0].min.x, 50)
	}
	unkerned, unkerned_width := coretext_quads(&f, face, "AV", {font_kerning = .None})
	defer delete(unkerned)
	testing.expect_value(t, unkerned_width, 140)
	if testing.expect_value(t, len(unkerned), 2) {
		testing.expect_value(t, unkerned[1].min.x - unkerned[0].min.x, 70)
	}

	// Letter spacing follows every character, and the position is the baseline origin.
	spaced := rml.Text_Shaping_Context {
		letter_spacing = 5,
	}
	moved: [dynamic]coretext.Glyph_Quad
	defer delete(moved)
	moved_width := coretext.font_engine_layout_string(&f.engine, face, "WW", {10, 20}, spaced, &moved)
	testing.expect_value(t, moved_width, 190)
	if testing.expect_value(t, len(moved), 2) {
		testing.expect_value(t, moved[1].min.x - moved[0].min.x, 95)
		testing.expect_value(t, moved[0].min, rml.Vector2f{14, -51})
	}
	e := &f.engine
	testing.expect_value(t, e.generate_string(e.user_data, nil, face, 0, "WW", {0, 0}, {255, 255, 255, 255}, 1, spaced, nil), 190)
}

@(test)
test_coretext_letter_spacing_follows_visual_order :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	cases := []struct {
		text:           string,
		visual_indices: []int,
		characters:     int,
	} {
		{"אא", []int{0, 1}, 2},
		{"WאאW", []int{0, 1, 2, 3}, 4},
		{"אWא", []int{0, 1, 2}, 3},
		{"א😀א", []int{0, 1, 2}, 3},
		{"א א", []int{0, 2}, 3},
		{"لا", []int{0}, 2},
		{"لالا", []int{0, 2}, 4},
		{"WلاW", []int{0, 1, 3}, 4},
		{"لا لا", []int{0, 3}, 5},
	}
	for c in cases {
		plain, plain_width := coretext_quads(&f, face, c.text)
		defer delete(plain)
		if !testing.expect_value(t, len(plain), len(c.visual_indices)) {
			continue
		}
		for spacing in ([]f32{12, -7}) {
			shaping := rml.Text_Shaping_Context{letter_spacing = spacing}
			spaced, width := coretext_quads(&f, face, c.text, shaping)
			defer delete(spaced)
			if !testing.expect_value(t, len(spaced), len(plain)) {
				continue
			}
			for q, k in plain {
				visual_order := 0
				for other in plain {
					visual_order += int(other.min.x < q.min.x)
				}
				shift := f32(c.visual_indices[visual_order]) * spacing
				testing.expect_value(t, spaced[k].min, q.min + rml.Vector2f{shift, 0})
				testing.expect_value(t, spaced[k].max, q.max + rml.Vector2f{shift, 0})
				testing.expect_value(t, spaced[k].uv_min, q.uv_min)
				testing.expect_value(t, spaced[k].uv_max, q.uv_max)
			}
			expected_width := plain_width + c.characters * int(spacing)
			testing.expect_value(t, width, expected_width)
			testing.expect_value(t, coretext_width(&f, face, c.text, 0, shaping), expected_width)
			e := &f.engine
			testing.expect_value(t, e.generate_string(e.user_data, nil, face, 0, c.text, {0, 0}, {255, 255, 255, 255}, 1, shaping, nil), expected_width)
		}
	}
}

@(test)
test_coretext_odd_text_does_not_crash :: proc(t: ^testing.T) {
	f: Coretext_Fixture
	coretext_fixture_init(&f)
	defer coretext_fixture_destroy(&f)
	face := coretext_test_face(t, &f)
	// The test font has U+00E9 and U+2026; the rest comes from the system fallback fonts or
	// is .notdef. Whatever it is, drawn and measured widths agree.
	texts := []string {
		"\u00e9\u2026",
		"日本語",
		"😀",
		"e\u0301",
		"a\U0001F468\u200D\U0001F469\u200D\U0001F467b",
		"\xff\xfeW\xc3",
		"\u0000W",
		"\u202Eabc",
	}
	for text in texts {
		quads, width := coretext_quads(&f, face, text, {letter_spacing = 1})
		defer delete(quads)
		testing.expect_value(t, width, coretext_width(&f, face, text, 0, {letter_spacing = 1}))
		for q in quads {
			testing.expect(t, q.max.x > q.min.x && q.max.y > q.min.y)
			testing.expect(t, q.page >= 0 && q.page < coretext.font_engine_atlas_stats(&f.engine).pages)
		}
	}
	// A glyph the test font has draws from the test font.
	quads, _ := coretext_quads(&f, face, "\u00e9")
	defer delete(quads)
	testing.expect_value(t, len(quads), 1)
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

// A render interface that records what RmlUi sends it: textures generated, geometry and draws.
Capture_Renderer :: struct {
	using interface:    rml.Render_Interface,
	textures:           map[rml.Texture_Handle][]u8,
	texture_sizes:      map[rml.Texture_Handle]rml.Vector2i,
	geometries:         map[rml.Compiled_Geometry_Handle][]rml.Vertex,
	released_textures:  int,
	generated_textures: int,
	drawn:              [dynamic]Capture_Draw,
	next:               uintptr,
}

Capture_Draw :: struct {
	geometry: rml.Compiled_Geometry_Handle,
	texture:  rml.Texture_Handle,
}

capture_renderer_init :: proc(r: ^Capture_Renderer) {
	r^ = {}
	r.user_data = r
	r.compile_geometry = proc(user_data: rawptr, vertices: []rml.Vertex, indices: []i32) -> rml.Compiled_Geometry_Handle {
		r := (^Capture_Renderer)(user_data)
		r.next += 1
		handle := rml.Compiled_Geometry_Handle(r.next)
		r.geometries[handle] = slice_clone(vertices)
		return handle
	}
	r.render_geometry = proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle, _: rml.Vector2f, texture: rml.Texture_Handle) {
		r := (^Capture_Renderer)(user_data)
		append(&r.drawn, Capture_Draw{geometry, texture})
	}
	r.release_geometry = proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle) {
		r := (^Capture_Renderer)(user_data)
		delete(r.geometries[geometry])
		delete_key(&r.geometries, geometry)
	}
	r.load_texture = proc(_: rawptr, _: string) -> (rml.Texture_Handle, rml.Vector2i) {
		return 0, {}
	}
	r.generate_texture = proc(user_data: rawptr, source: []u8, dimensions: rml.Vector2i) -> rml.Texture_Handle {
		r := (^Capture_Renderer)(user_data)
		r.next += 1
		handle := rml.Texture_Handle(r.next)
		r.textures[handle] = slice_clone(source)
		r.texture_sizes[handle] = dimensions
		r.generated_textures += 1
		return handle
	}
	r.release_texture = proc(user_data: rawptr, texture: rml.Texture_Handle) {
		r := (^Capture_Renderer)(user_data)
		delete(r.textures[texture])
		delete_key(&r.textures, texture)
		r.released_textures += 1
	}
	r.enable_scissor_region = proc(_: rawptr, _: bool) {}
	r.set_scissor_region = proc(_: rawptr, _: rml.Rectanglei) {}
}

capture_renderer_destroy :: proc(r: ^Capture_Renderer) {
	for _, v in r.textures {
		delete(v)
	}
	for _, v in r.geometries {
		delete(v)
	}
	delete(r.textures)
	delete(r.texture_sizes)
	delete(r.geometries)
	delete(r.drawn)
}

slice_clone :: proc(s: []$T) -> []T {
	c := make([]T, len(s))
	copy(c, s)
	return c
}

CORETEXT_TEXT_DOCUMENT :: `<rml><head><style>
	body { display: block; width: 100%; height: 100%; font-family: "RmlTest Sans"; font-size: 40px; color: #ff8000; }
	#text { display: block; position: absolute; left: 20px; top: 30px; }
</style></head><body><div id="text">WAW W</div></body></rml>`

@(test)
test_coretext_text_geometry_through_rmlui :: proc(t: ^testing.T) {
	// The engine and the renderer outlive rml.shutdown, so they are destroyed last.
	engine: coretext.Font_Engine
	coretext.font_engine_init(&engine)
	defer coretext.font_engine_destroy(&engine)
	renderer: Capture_Renderer
	capture_renderer_init(&renderer)
	defer capture_renderer_destroy(&renderer)
	system := rml.System_Interface{}
	rml.set_system_interface(&system)
	rml.set_font_engine_interface(&engine.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	defer rml.shutdown()
	ctx := rml.create_context("test", {WIDTH, HEIGHT}, &renderer.interface)
	if !testing.expect(t, ctx != nil) || !testing.expect(t, rml.load_font_face(TEST_FONT)) {
		return
	}
	document := rml.context_load_document_from_memory(ctx, CORETEXT_TEXT_DOCUMENT)
	if !testing.expect(t, document != nil) {
		return
	}
	rml.document_show(document)
	rml.context_update(ctx)
	rml.context_render(ctx)

	// The text laid out at its measured width: W 36 + A 28 + W 36 + space 10 + W 36.
	text := by_id(document, "text")
	testing.expect_value(t, rml.element_get_offset_width(text), f32(146))

	// RmlUi asked the render interface for the atlas texture and drew glyph geometry with it.
	testing.expect_value(t, renderer.generated_textures, 1)
	textured := 0
	for draw in renderer.drawn {
		if draw.texture == 0 {
			continue
		}
		textured += 1
		size := renderer.texture_sizes[draw.texture]
		testing.expect_value(t, size, rml.Vector2i{coretext.ATLAS_SIZE, coretext.ATLAS_SIZE})
		coverage := 0
		for i := 3; i < len(renderer.textures[draw.texture]); i += 4 {
			coverage += int(renderer.textures[draw.texture][i] != 0)
		}
		testing.expect(t, coverage > 0, "the atlas texture has glyph pixels")

		// Four glyphs, each a quad tinted by the text colour, sampling inside the atlas.
		vertices := renderer.geometries[draw.geometry]
		testing.expect_value(t, len(vertices), 16)
		for v in vertices {
			testing.expect_value(t, v.colour, [4]u8{255, 128, 0, 255})
			testing.expect(t, v.tex_coord.x >= 0 && v.tex_coord.x <= 1 && v.tex_coord.y >= 0 && v.tex_coord.y <= 1)
		}
		// Positions are relative to the element, which render_geometry translates. At 40px W's
		// box is 2 pixels in, and its bitmap starts one pixel earlier.
		testing.expect_value(t, vertices[0].position.x, 1)
	}
	testing.expect_value(t, textured, 1)

	// Releasing font resources frees the atlas texture; the next frame draws the glyphs again.
	rml.release_font_resources()
	testing.expect_value(t, renderer.released_textures, 1)
	testing.expect_value(t, coretext.font_engine_atlas_stats(&engine).pages, 0)
	clear(&renderer.drawn)
	rml.context_update(ctx)
	rml.context_render(ctx)
	testing.expect_value(t, coretext.font_engine_atlas_stats(&engine).pages, 1)
	testing.expect_value(t, renderer.generated_textures, 2)
	testing.expect(t, len(renderer.drawn) > 0)
}

@(test)
test_coretext_atlas_invalidation_preserves_pending_lines :: proc(t: ^testing.T) {
	engine: coretext.Font_Engine
	coretext.font_engine_init(&engine)
	defer coretext.font_engine_destroy(&engine)
	renderers: [2]Capture_Renderer
	for &renderer in renderers {
		capture_renderer_init(&renderer)
	}
	defer {
		for &renderer in renderers {
			capture_renderer_destroy(&renderer)
		}
	}
	system := rml.System_Interface{}
	rml.set_system_interface(&system)
	rml.set_font_engine_interface(&engine.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	defer rml.shutdown()
	if !testing.expect(t, rml.load_font_face(TEST_FONT)) {
		return
	}
	contexts := [2]^rml.Context {
		rml.create_context("atlas-a", {1200, 1200}, &renderers[0].interface),
		rml.create_context("atlas-b", {1200, 1200}, &renderers[1].interface),
	}
	for ctx in contexts {
		if !testing.expect(t, ctx != nil) {
			return
		}
	}
	texts := [2]string{"WV", "V"}
	documents: [2]^rml.Document
	for ctx, i in contexts {
		documents[i] = rml.context_load_document_from_memory(ctx, fmt.tprintf(`<rml><head><style>
			body {{ font-family: "RmlTest Sans"; font-size: 400px; }}
			#text {{ white-space: pre; }}
		</style></head><body><div id="text">%s</div></body></rml>`, texts[i]))
		if !testing.expect(t, documents[i] != nil) {
			return
		}
		rml.document_show(documents[i])
		rml.context_update(ctx)
		rml.context_render(ctx)
	}
	testing.expect_value(t, coretext.font_engine_atlas_stats(&engine).pages, 2)
	testing.expect_value(t, renderers[1].generated_textures, 1)

	rml.element_set_inner_rml(by_id(documents[1], "text"), "V\nWi")
	clear(&renderers[1].drawn)
	rml.context_update(contexts[1])
	rml.context_render(contexts[1])
	testing.expect_value(t, coretext.font_engine_atlas_stats(&engine).pages, 2)
	testing.expect_value(t, renderers[1].released_textures, 1)
	textured := 0
	for draw in renderers[1].drawn {
		if draw.texture == 0 {
			continue
		}
		vertices := renderers[1].geometries[draw.geometry]
		if !testing.expect_value(t, len(vertices), 4) {
			return
		}
		if textured == 0 {
			testing.expect_value(t, vertices[2].position - vertices[0].position, rml.Vector2f{242, 282})
			pixels, alive := renderers[1].textures[draw.texture]
			if !testing.expect(t, alive) {
				return
			}
			x := int(vertices[2].tex_coord.x * coretext.ATLAS_SIZE) - 1
			y := int((vertices[0].tex_coord.y + vertices[2].tex_coord.y) * (coretext.ATLAS_SIZE / 2))
			testing.expect_value(t, pixels[4 * (y * coretext.ATLAS_SIZE + x) + 3], u8(0))
			testing.expect_value(t, pixels[4 * (y * coretext.ATLAS_SIZE + x - 1) + 3], u8(255))
		}
		textured += 1
	}
	testing.expect_value(t, textured, 3)
	clear(&renderers[0].drawn)
	rml.context_update(contexts[0])
	rml.context_render(contexts[0])
	testing.expect_value(t, len(renderers[0].textures), 2)
	testing.expect_value(t, renderers[0].generated_textures, 3)
}

@(test)
test_coretext_atlas_reuses_uploaded_pages :: proc(t: ^testing.T) {
	engine: coretext.Font_Engine
	coretext.font_engine_init(&engine)
	defer coretext.font_engine_destroy(&engine)
	renderer: Capture_Renderer
	capture_renderer_init(&renderer)
	defer capture_renderer_destroy(&renderer)
	system := rml.System_Interface{}
	rml.set_system_interface(&system)
	rml.set_font_engine_interface(&engine.interface)
	if !testing.expect(t, rml.initialise()) {
		return
	}
	defer rml.shutdown()
	ctx := rml.create_context("test", {WIDTH, HEIGHT}, &renderer.interface)
	if !testing.expect(t, ctx != nil) || !testing.expect(t, rml.load_font_face(TEST_FONT)) {
		return
	}
	document := rml.context_load_document_from_memory(ctx, `<rml><head><style>
		body { font-family: "RmlTest Sans"; font-size: 40px; }
	</style></head><body><div id="old">W</div><div id="new">W</div></body></rml>`)
	if !testing.expect(t, document != nil) {
		return
	}
	rml.document_show(document)
	rml.context_update(ctx)
	rml.context_render(ctx)
	testing.expect_value(t, renderer.generated_textures, 1)
	if !testing.expect_value(t, len(renderer.textures), 1) {
		return
	}
	initial_pixels: []u8
	initial_texture: rml.Texture_Handle
	for texture, pixels in renderer.textures {
		initial_texture = texture
		initial_pixels = slice_clone(pixels)
	}
	defer delete(initial_pixels)
	initial_coverage := 0
	for i := 3; i < len(initial_pixels); i += 4 {
		initial_coverage += int(initial_pixels[i] != 0)
	}
	testing.expect(t, initial_coverage == 32 * 28, "RmlTest Sans W has an 800 by 700 unit box at 1000 units per em")

	text := by_id(document, "new")
	rml.element_set_inner_rml(text, "A")
	rml.context_update(ctx)
	rml.context_render(ctx)
	testing.expect(t, coretext.font_engine_atlas_stats(&engine).pages == 1, "a new glyph after upload fits on the existing page")
	testing.expect_value(t, renderer.released_textures, 1)
	testing.expect_value(t, renderer.generated_textures, 2)
	testing.expect_value(t, len(renderer.textures), 1)
	_, old_texture_alive := renderer.textures[initial_texture]
	testing.expect(t, !old_texture_alive)
	for _, pixels in renderer.textures {
		coverage := 0
		preserved := true
		for i := 3; i < len(pixels); i += 4 {
			coverage += int(pixels[i] != 0)
			if initial_pixels[i] != 0 {
				for channel in 0 ..< 4 {
					preserved = preserved && pixels[i - 3 + channel] == initial_pixels[i - 3 + channel]
				}
			}
		}
		testing.expect(t, preserved, "re-upload preserves the previously rendered W pixels")
		testing.expect(t, coverage == (32 + 24) * 28, "RmlTest Sans W and A boxes are 800 and 600 by 700 units at 40px")
	}

	clear(&renderer.drawn)
	rml.context_update(ctx)
	rml.context_render(ctx)
	testing.expect_value(t, renderer.generated_textures, 2)
	textured := 0
	for draw in renderer.drawn {
		if draw.texture == 0 {
			continue
		}
		textured += 1
		_, alive := renderer.textures[draw.texture]
		testing.expect(t, alive && draw.texture != initial_texture, "both text elements use the current texture after invalidation")
		testing.expect_value(t, len(renderer.geometries[draw.geometry]), 4)
	}
	testing.expect_value(t, textured, 2)

	rml.element_set_inner_rml(text, "W")
	for size in 20 ..< 80 {
		font_size := fmt.tprintf("%dpx", size)
		testing.expect(t, rml.element_set_property(text, "font-size", font_size))
		clear(&renderer.drawn)
		rml.context_update(ctx)
		rml.context_render(ctx)
		stats := coretext.font_engine_atlas_stats(&engine)
		testing.expect(t, stats.pages <= 2, "sixty W bitmaps of at most 66 by 58 pixels fit within two 512px shelf-packed pages")
		textured := 0
		for draw in renderer.drawn {
			if draw.texture == 0 {
				continue
			}
			textured += 1
			testing.expect_value(t, len(renderer.geometries[draw.geometry]), 4)
		}
		testing.expect_value(t, textured, 2)
	}
	testing.expect_value(t, coretext.font_engine_atlas_stats(&engine).glyphs, 61)
}
