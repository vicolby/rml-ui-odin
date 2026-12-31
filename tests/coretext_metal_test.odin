#+build darwin

package tests

import "core:fmt"
import "core:slice"
import "core:os"
import "core:strings"
import "core:testing"
import "../backends/coretext"
import "../backends/metal"
import rml "../rmlui"

// These end-to-end checks run real RmlUi documents through CoreText and Metal.
// Expected box sizes and advances come from the CC0 test font's documented metrics.
// Set CORETEXT_EVIDENCE_DIR to retain actual GPU readback as reviewer-visible PPMs.
CORETEXT_EVIDENCE_DIR :: #config(CORETEXT_EVIDENCE_DIR, "")
CT_METAL_SIDE :: 1200

Coretext_Metal_Fixture :: struct {
	engine: coretext.Font_Engine,
	targets: [2]metal.Target,
	renderers: [2]metal.Renderer,
	contexts: [2]^rml.Context,
	system: rml.System_Interface,
	warnings: int,
	initialized: bool,
}

coretext_metal_init :: proc(t: ^testing.T, f: ^Coretext_Metal_Fixture) -> bool {
	coretext.font_engine_init(&f.engine)
	f.system = {user_data = f, log_message = proc(p: rawptr, kind: rml.Log_Type, message: string) -> bool {
		if kind == .Warning && strings.contains(message, "CoreText glyph") {
			(^Coretext_Metal_Fixture)(p).warnings += 1
		}
		fmt.println(kind, message)
		return true
	}}
	rml.set_system_interface(&f.system)
	rml.set_font_engine_interface(&f.engine.interface)
	f.initialized = rml.initialise()
	if !testing.expect(t, f.initialized) || !testing.expect(t, rml.load_font_face(TEST_FONT)) {return false}
	for i in 0 ..< 2 {
		if !metal_setup(t, &f.targets[i], &f.renderers[i], CT_METAL_SIDE, CT_METAL_SIDE) {return false}
		f.contexts[i] = rml.create_context(fmt.tprintf("metal-%d", i), {CT_METAL_SIDE, CT_METAL_SIDE}, &f.renderers[i].interface)
		if !testing.expect(t, f.contexts[i] != nil) {return false}
	}
	return true
}

coretext_metal_destroy :: proc(f: ^Coretext_Metal_Fixture) {
	if f.initialized {rml.shutdown()}
	for i in 0 ..< 2 {
		metal.renderer_destroy(&f.renderers[i])
		metal.target_destroy(&f.targets[i])
	}
	coretext.font_engine_destroy(&f.engine)
}

coretext_metal_doc :: proc(t: ^testing.T, f: ^Coretext_Metal_Fixture, index: int, content: string, size := 100, extra := "") -> ^rml.Document {
	markup := fmt.aprintf(`<rml><head><style>
		body {{ margin: 0; font-family: "RmlTest Sans"; font-size: %dpx; color: #ff8000; }}
		#text {{ position: absolute; left: 20px; top: 20px; white-space: pre; line-height: 1.1; width: 1160px; %s }}
	</style></head><body><div id="text">%s</div></body></rml>`, size, extra, content)
	defer delete(markup)
	doc := rml.context_load_document_from_memory(f.contexts[index], markup)
	if testing.expect(t, doc != nil) {rml.document_show(doc)}
	return doc
}

coretext_metal_frame :: proc(t: ^testing.T, f: ^Coretext_Metal_Fixture, index: int, evidence: string) -> [][4]u8 {
	rml.context_update(f.contexts[index])
	if !testing.expect_value(t, metal.renderer_begin_frame(&f.renderers[index], {0, 0, 0, 1}), metal.Error.None) {return nil}
	rml.context_render(f.contexts[index])
	if !testing.expect_value(t, metal.renderer_end_frame(&f.renderers[index]), metal.Error.None) {return nil}
	pixels := make([][4]u8, CT_METAL_SIDE * CT_METAL_SIDE)
	testing.expect_value(t, metal.target_read_pixels(&f.targets[index], pixels), metal.Error.None)
	if CORETEXT_EVIDENCE_DIR != "" && evidence != "" {
		b := strings.builder_make()
		defer strings.builder_destroy(&b)
		fmt.sbprintf(&b, "P6\n%d %d\n255\n", CT_METAL_SIDE, CT_METAL_SIDE)
		for &p in pixels {strings.write_bytes(&b, p[:3])}
		testing.expect_value(t, os.write_entire_file(fmt.tprintf("%s/%s.ppm", CORETEXT_EVIDENCE_DIR, evidence), strings.to_string(b)), nil)
	}
	return pixels
}

coretext_metal_bounds :: proc(pixels: [][4]u8, y0 := 0, y1 := CT_METAL_SIDE) -> (lo, hi: [2]int, count: int) {
	lo = {CT_METAL_SIDE, CT_METAL_SIDE}
	for y in y0 ..< y1 {
		for x in 0 ..< CT_METAL_SIDE {
			if pixels[y * CT_METAL_SIDE + x].r != 0 || pixels[y * CT_METAL_SIDE + x].g != 0 || pixels[y * CT_METAL_SIDE + x].b != 0 {
				lo = {min(lo.x, x), min(lo.y, y)}
				hi = {max(hi.x, x + 1), max(hi.y, y + 1)}
				count += 1
			}
		}
	}
	return
}

@(test)
test_coretext_metal_document_pixels :: proc(t: ^testing.T) {
	f: Coretext_Metal_Fixture
	defer coretext_metal_destroy(&f)
	if !coretext_metal_init(t, &f) {return}
	doc := coretext_metal_doc(t, &f, 0, "WAW W", 40)
	pixels := coretext_metal_frame(t, &f, 0, "01-box-text")
	defer delete(pixels)
	lo, hi, count := coretext_metal_bounds(pixels)
	testing.expect_value(t, hi.y - lo.y, 28)
	testing.expect_value(t, count, (32 + 24 + 32 + 32) * 28)
	// At 40px: W advances 36, A advances 28, space advances 10; all boxes start 2px in.
	for y in lo.y ..< hi.y {
		for x in 0 ..< CT_METAL_SIDE {
			inside := (x >= 22 && x < 54) || (x >= 58 && x < 82) || (x >= 86 && x < 118) || (x >= 132 && x < 164)
			want := [4]u8{255, 128, 0, 255} if inside else [4]u8{0, 0, 0, 255}
			if !testing.expectf(t, pixels[y * CT_METAL_SIDE + x] == want, "GPU pixel (%d,%d): %v, expected %v", x, y, pixels[y * CT_METAL_SIDE + x], want) {return}
		}
	}
	text := by_id(doc, "text")
	rml.element_set_inner_rml(text, "AV")
	kerned := coretext_metal_frame(t, &f, 0, "01-kerned")
	defer delete(kerned)
	_, _, kerned_count := coretext_metal_bounds(kerned)
	// At 40px the 24px boxes overlap by 4px due to the -8px kern.
	testing.expect_value(t, kerned_count, 44 * 28)
	testing.expect(t, rml.element_set_property(text, "letter-spacing", "5px"))
	spaced := coretext_metal_frame(t, &f, 0, "01-spaced")
	defer delete(spaced)
	_, _, spaced_count := coretext_metal_bounds(spaced)
	testing.expect_value(t, spaced_count, 48 * 28)
	rml.element_set_inner_rml(text, "   ")
	empty := coretext_metal_frame(t, &f, 0, "")
	defer delete(empty)
	_, _, empty_count := coretext_metal_bounds(empty)
	testing.expect_value(t, empty_count, 0)
	// Exercise CoreText's real fallback cascade, including a colour emoji, on Metal.
	rml.element_set_inner_rml(text, "日本語 😀 é…")
	unicode := coretext_metal_frame(t, &f, 0, "01-system-fallback")
	defer delete(unicode)
	_, _, unicode_count := coretext_metal_bounds(unicode)
	testing.expect(t, unicode_count > 500)
	coloured := 0
	for p in unicode {coloured += int(p.b > 0 && p.r != p.g)}
	testing.expect(t, coloured > 20, "colour emoji retains its own colours instead of orange text tint")
	fmt.println("Metal document: exact font-box pixels, kerning, spacing, blank text and coloured fallback rendered")
}

@(test)
test_coretext_metal_multiline_atlas_update :: proc(t: ^testing.T) {
	f: Coretext_Metal_Fixture
	defer coretext_metal_destroy(&f)
	if !coretext_metal_init(t, &f) {return}
	coretext_metal_doc(t, &f, 0, "WV", 400)
	a := coretext_metal_frame(t, &f, 0, "")
	defer delete(a)
	doc := coretext_metal_doc(t, &f, 1, "V", 400)
	before := coretext_metal_frame(t, &f, 1, "02-before")
	defer delete(before)
	testing.expect_value(t, coretext.font_engine_atlas_stats(&f.engine).pages, 2)
	rml.element_set_inner_rml(by_id(doc, "text"), "V\nWi")
	first := coretext_metal_frame(t, &f, 1, "02-same-frame-multiline")
	defer delete(first)
	// The first line's V must remain exactly unchanged in the SAME updated frame.
	for i in 0 ..< CT_METAL_SIDE * 440 {
		if !testing.expectf(t, first[i] == before[i], "first-line pixel %d changed after a later line invalidated its atlas texture", i) {return}
	}
	_, _, below := coretext_metal_bounds(first, 460)
	testing.expect(t, below > 320 * 280, "second line draws W plus i from two atlas pages")
	stable := coretext_metal_frame(t, &f, 1, "")
	defer delete(stable)
	testing.expect(t, slice.equal(first, stable), "first updated frame already equals the next stable frame")
	again := coretext_metal_frame(t, &f, 0, "02-other-renderer")
	defer delete(again)
	testing.expect(t, slice.equal(again, a), "the other renderer's existing WV text survives atlas replacement")
	testing.expect_value(t, coretext.font_engine_atlas_stats(&f.engine).pages, 2)
	fmt.println("Metal multiline update: first-line pixels preserved in the same frame, both real render interfaces remain correct")
}

@(test)
test_coretext_metal_rtl_ligature_origin :: proc(t: ^testing.T) {
	f: Coretext_Metal_Fixture
	defer coretext_metal_destroy(&f)
	if !coretext_metal_init(t, &f) {return}
	doc := coretext_metal_doc(t, &f, 0, "لا", 100)
	plain := coretext_metal_frame(t, &f, 0, "03-ligature-plain")
	defer delete(plain)
	_, _, count := coretext_metal_bounds(plain)
	testing.expect(t, count > 100)
	for spacing in ([]string{"12px", "-7px"}) {
		testing.expect(t, rml.element_set_property(by_id(doc, "text"), "letter-spacing", spacing))
		spaced := coretext_metal_frame(t, &f, 0, "03-ligature-spaced")
		testing.expect(t, slice.equal(spaced, plain), "letter spacing cannot shift the first and only visual lam-alef cluster")
		delete(spaced)
	}
	fmt.println("Metal RTL: positive and negative letter spacing preserve the first lam-alef cluster pixel-for-pixel")
}

@(test)
test_coretext_metal_bitmap_limits :: proc(t: ^testing.T) {
	f: Coretext_Metal_Fixture
	defer coretext_metal_destroy(&f)
	if !coretext_metal_init(t, &f) {return}
	doc := coretext_metal_doc(t, &f, 0, "W", 635)
	text := by_id(doc, "text")
	for c in ([]struct {text, size, evidence: string, visible: bool, warnings: int} {
		{"W", "635px", "04-supported-width", true, 0},
		{"W", "640px", "04-oversized-width", false, 1},
		{"A", "727px", "04-supported-height", true, 1},
		{"A", "800px", "04-oversized-height", false, 2},
	}) {
		rml.element_set_inner_rml(text, c.text)
		testing.expect(t, rml.element_set_property(text, "font-size", c.size))
		for frame in 0 ..< 2 {
			pixels := coretext_metal_frame(t, &f, 0, c.evidence if frame == 0 else "")
			_, _, count := coretext_metal_bounds(pixels)
			testing.expect_value(t, count > 0, c.visible)
			testing.expect_value(t, f.warnings, c.warnings)
			delete(pixels)
		}
	}
	fmt.println("Metal limits: near-limit W/A visible, width/height overflow blank with one warning each across repeat frames")
}

@(test)
test_coretext_metal_resource_release_redraw :: proc(t: ^testing.T) {
	f: Coretext_Metal_Fixture
	defer coretext_metal_destroy(&f)
	if !coretext_metal_init(t, &f) {return}
	doc := coretext_metal_doc(t, &f, 0, "W", 100)
	before := coretext_metal_frame(t, &f, 0, "05-before")
	defer delete(before)
	rml.element_set_inner_rml(by_id(doc, "text"), "WA")
	expanded := coretext_metal_frame(t, &f, 0, "05-expanded")
	defer delete(expanded)
	testing.expect_value(t, coretext.font_engine_atlas_stats(&f.engine).pages, 1)
	for y in 0 ..< CT_METAL_SIDE {
		for x in 0 ..< 110 {
			testing.expect_value(t, expanded[y * CT_METAL_SIDE + x], before[y * CT_METAL_SIDE + x])
		}
	}
	rml.release_font_resources()
	testing.expect_value(t, len(f.renderers[0].textures), 0)
	testing.expect_value(t, coretext.font_engine_atlas_stats(&f.engine).pages, 0)
	after := coretext_metal_frame(t, &f, 0, "05-after-release")
	defer delete(after)
	testing.expect(t, slice.equal(expanded, after), "resource release rebuilds identical final Metal pixels")
	testing.expect_value(t, len(f.renderers[0].textures), 1)
	fmt.println("Metal resources: uploaded page reused, existing W preserved, release frees textures and rebuilds identical pixels")
}
