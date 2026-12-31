package tests

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:os"
import "core:strings"
import "core:testing"

import rml "../rmlui"
import "../backends/headless"

// Golden images. A few text-free documents are rendered at a fixed size by the software
// renderer, whose output is committed under tests/golden/ as PPM snapshots. Two checks
// use them: the software renderer must reproduce its snapshot exactly (it is
// deterministic CPU code, so the snapshots cannot drift unnoticed, on any platform), and
// on macOS the Metal backend must match it within the tolerance below (metal_golden_test).
// Run with UPDATE_GOLDEN=1 to rewrite the snapshots from the software renderer.

GOLDEN_WIDTH :: 96
GOLDEN_HEIGHT :: 64

GOLDEN_DIR :: #directory + "golden/"
// Where failing comparisons leave the images they compared.
GOLDEN_FAILURE_DIR :: #directory + "../build/golden/"

// A GPU and a CPU rasterizer do not agree bit for bit: the GPU blends in 8-bit fixed point
// and the CPU in float, the two round texture filtering and interpolated colours differently,
// and a pixel centre that lies almost exactly on a triangle edge can fall on either side of
// it. Pixels may therefore differ in each channel by up to GOLDEN_TOLERANCE, and up to
// GOLDEN_MAX_DIFFERING_FRACTION of all pixels may differ by more (edge pixels of rounded
// corners and rotated boxes). Both are tight on purpose: a missing clip, a wrong colour,
// a wrong transform or a missing image changes far more, and the negative tests prove it.
GOLDEN_TOLERANCE :: 2
GOLDEN_MAX_DIFFERING_FRACTION :: 0.004

Golden_Case :: struct {
	name:     string,
	document: string,
	// The document uses images, which the software renderer needs a decoder for.
	images:   bool,
}

// Absolute positions and no text: the layout does not depend on any font.
GOLDEN_STYLE :: `
		body { display: block; width: 100%; height: 100%; background-color: #102030; }
		div { display: block; position: absolute; }
`

GOLDEN_RECTS :: `<rml><head><style>` + GOLDEN_STYLE + `
		#red { left: 6px; top: 6px; width: 30px; height: 20px; background-color: #ff0000; border: 2px #ffcc00; }
		#half { left: 24px; top: 16px; width: 34px; height: 24px; background-color: #00ff0080; }
		#blue { left: 64px; top: 8px; width: 24px; height: 34px; background-color: #3060ffc0; border: 3px #ffffff80; }
		#faint { left: 8px; top: 46px; width: 80px; height: 12px; background-color: #ff40ff30; border: 1px #ffffff; }
</style></head><body>
	<div id="red"/><div id="half"/><div id="blue"/><div id="faint"/>
</body></rml>`

GOLDEN_ROUNDED :: `<rml><head><style>` + GOLDEN_STYLE + `
		#a { left: 4px; top: 4px; width: 24px; height: 24px; background-color: #ff8000; border-radius: 4px; }
		#b { left: 36px; top: 4px; width: 24px; height: 24px; background-color: #00c0ff; border-radius: 12px; }
		#c { left: 68px; top: 4px; width: 20px; height: 24px; background-color: #40ff40a0; border: 3px #ffffff; border-radius: 10px; }
		#d { left: 4px; top: 36px; width: 48px; height: 24px; background-color: #ff0060; border-radius: 16px 2px 8px 0px; }
		#e { left: 60px; top: 36px; width: 28px; height: 24px; background-color: #ffff00c0; border: 2px #ff0000; border-radius: 12px; }
</style></head><body>
	<div id="a"/><div id="b"/><div id="c"/><div id="d"/><div id="e"/>
</body></rml>`

// overflow: hidden is a scissor rectangle, and a nested clip intersects with its parent's.
// The clipped content is in flow, which is what the software renderer's scissor covers.
GOLDEN_CLIP :: `<rml><head><style>` + GOLDEN_STYLE + `
		#outer { left: 6px; top: 6px; width: 50px; height: 30px; overflow: hidden; background-color: #203040; }
		#outer div, #clipped div { position: static; }
		#wide { width: 120px; height: 12px; background-color: #ff0000; }
		#mid { margin-left: 20px; width: 40px; height: 12px; overflow: hidden; background-color: #404060; }
		#inner { margin-left: 8px; width: 80px; height: 30px; background-color: #ffff00; }
		#tall { margin-left: 10px; width: 20px; height: 100px; background-color: #00ff00c0; }
		#clipped { left: 4px; top: 42px; width: 40px; height: 16px; overflow: hidden; }
		#bar { margin-left: -10px; margin-top: 4px; width: 100px; height: 8px; background-color: #ff00ff; }
</style></head><body>
	<div id="outer"><div id="wide"/><div id="mid"><div id="inner"/></div><div id="tall"/></div>
	<div id="clipped"><div id="bar"/></div>
</body></rml>`

GOLDEN_STENCIL :: `<rml><head><style>` + GOLDEN_STYLE + `
		#round { left: 4px; top: 6px; width: 36px; height: 48px; overflow: hidden; border-radius: 12px; }
		#round div, #turned div { position: static; }
		#wide { width: 60px; height: 20px; background-color: #ff0000; }
		#nested { margin-left: 8px; width: 36px; height: 24px; overflow: hidden; border-radius: 10px; }
		#inner { margin-left: -8px; margin-top: -4px; width: 70px; height: 40px; background-color: #ffff00; }
		#turned { left: 54px; top: 10px; width: 32px; height: 40px; overflow: hidden; border-radius: 8px; transform: rotate(15deg); }
		#content { width: 60px; height: 60px; background-color: #4080ff; }
		#plain { left: 46px; top: 54px; width: 8px; height: 6px; background-color: #00ff00; }
</style></head><body>
	<div id="round"><div id="wide"/><div id="nested"><div id="inner"/></div></div>
	<div id="turned"><div id="content"/></div><div id="plain"/>
</body></rml>`

GOLDEN_TRANSFORM :: `<rml><head><style>` + GOLDEN_STYLE + `
		#turned { left: 8px; top: 20px; width: 40px; height: 16px; background-color: #ff0000; transform: rotate(90deg); }
		#tilted { left: 50px; top: 8px; width: 36px; height: 24px; background-color: #00ff00c0; transform: rotate(30deg); }
		#moved { left: 10px; top: 4px; width: 24px; height: 12px; background-color: #ffff00; transform: translateX(8px) translateY(36px); }
		#scaled { left: 56px; top: 40px; width: 16px; height: 12px; background-color: #40a0ff; transform: scale(1.5); }
</style></head><body>
	<div id="turned"/><div id="tilted"/><div id="moved"/><div id="scaled"/>
</body></rml>`

// Images at integer positions and natural size, so every texel is sampled at its centre and
// linear filtering agrees with the software renderer's nearest sampling.
GOLDEN_IMAGE :: `<rml><head><style>` + GOLDEN_STYLE + `
		#base { left: 36px; top: 4px; width: 40px; height: 24px; background-color: #ffcc00; }
		#img { position: absolute; left: 6px; top: 6px; }
		#over { position: absolute; left: 40px; top: 8px; }
		#deco { left: 6px; top: 24px; width: 8px; height: 8px; decorator: image(` + IMAGE_SOURCE + `); }
		#tint { left: 20px; top: 24px; width: 8px; height: 8px; decorator: image(` + IMAGE_SOURCE + `); image-color: #ff8040; }
		#row1 { position: absolute; left: 6px; top: 40px; }
		#row2 { position: absolute; left: 14px; top: 40px; }
		#row3 { position: absolute; left: 22px; top: 40px; }
		#row4 { position: absolute; left: 30px; top: 40px; }
		#row5 { position: absolute; left: 38px; top: 40px; }
		#row6 { position: absolute; left: 46px; top: 40px; }
</style></head><body>
	<div id="base"/>
	<img id="img" src="` + IMAGE_SOURCE + `"/><img id="over" src="` + IMAGE_SOURCE + `"/>
	<div id="deco"/><div id="tint"/>
	<img id="row1" src="` + IMAGE_SOURCE + `"/><img id="row2" src="` + IMAGE_SOURCE + `"/><img id="row3" src="` + IMAGE_SOURCE + `"/>
	<img id="row4" src="` + IMAGE_SOURCE + `"/><img id="row5" src="` + IMAGE_SOURCE + `"/><img id="row6" src="` + IMAGE_SOURCE + `"/>
</body></rml>`

GOLDEN_CASES := [?]Golden_Case {
	{"rects", GOLDEN_RECTS, false},
	{"rounded", GOLDEN_ROUNDED, false},
	{"clip", GOLDEN_CLIP, false},
	{"stencil", GOLDEN_STENCIL, false},
	{"transform", GOLDEN_TRANSFORM, false},
	{"image", GOLDEN_IMAGE, true},
}

// A document that must not match the snapshot of the case it breaks.
Golden_Broken :: struct {
	name:     string, // What is wrong with it.
	case_:    string, // The snapshot it is compared with.
	document: string,
	images:   bool,
}

golden_broken :: proc() -> []Golden_Broken {
	cases := make([]Golden_Broken, 8, context.temp_allocator)
	copy(cases, []Golden_Broken {
		{"clip: no overflow hidden", "clip", replace_all(GOLDEN_CLIP, "overflow: hidden", "overflow: visible"), false},
		{"stencil: no overflow hidden", "stencil", replace_all(GOLDEN_STENCIL, "overflow: hidden", "overflow: visible"), false},
		{"rects: wrong colour", "rects", replace_all(GOLDEN_RECTS, "#ff0000", "#e01010"), false},
		{"rects: wrong alpha", "rects", replace_all(GOLDEN_RECTS, "#00ff0080", "#00ff0060"), false},
		{"rounded: square corners", "rounded", replace_all(GOLDEN_ROUNDED, "border-radius", "x-radius"), false},
		{"transform: not rotated", "transform", replace_all(GOLDEN_TRANSFORM, "rotate(30deg)", "rotate(0deg)"), false},
		{"transform: not moved", "transform", replace_all(GOLDEN_TRANSFORM, "translateX(8px) translateY(36px)", "translateX(0px)"), false},
		{"image: missing", "image", replace_all(GOLDEN_IMAGE, IMAGE_SOURCE, "tests/missing.png"), true},
	})
	return cases
}

replace_all :: proc(s, old, new: string) -> string {
	result, _ := strings.replace_all(s, old, new, context.temp_allocator)
	return result
}

// RmlUi strips the leading slash from the source of an image in a document loaded from
// memory, so the document names the fixture relative to the working directory, which is
// the repository root under make test.
IMAGE_SOURCE :: "tests/texture_fixture.png"

// The software renderer has no image decoder, so give it one for the comparison: decode
// the fixture independently of the Metal backend and upload it with generate_texture.
headless_load_texture :: proc(user_data: rawptr, source: string) -> (rml.Texture_Handle, rml.Vector2i) {
	r := (^headless.Software_Renderer)(user_data)
	file, read_err := os.read_entire_file(source, context.allocator)
	defer delete(file)
	if read_err != nil {
		return 0, {}
	}
	img, err := png.load_from_bytes(file, {.alpha_add_if_missing})
	defer image.destroy(img)
	if err != nil || img.channels != 4 || img.depth != 8 {
		return 0, {}
	}
	pixels := make([]u8, len(img.pixels), context.temp_allocator)
	for i := 0; i < len(pixels); i += 4 {
		a := int(img.pixels[i + 3])
		for k in 0 ..< 3 {
			pixels[i + k] = u8((int(img.pixels[i + k]) * a + 127) / 255)
		}
		pixels[i + 3] = u8(a)
	}
	size := rml.Vector2i{i32(img.width), i32(img.height)}
	return r.generate_texture(user_data, pixels, size), size
}

// Renders a document with the software renderer and returns a copy of the frame.
golden_render_software :: proc(t: ^testing.T, document: string, images: bool) -> (pixels: [][4]u8, ok: bool) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t, width = GOLDEN_WIDTH, height = GOLDEN_HEIGHT) {
		return nil, false
	}
	if images {
		f.renderer.load_texture = headless_load_texture
	}
	if fixture_load(&f, document) == nil {
		return nil, false
	}
	fixture_render(&f)
	return golden_opaque_copy(t, f.renderer.pixels)
}

// The frame as it is stored in a snapshot. The documents cover the whole frame with an
// opaque background, so a translucent pixel means the document is wrong.
golden_opaque_copy :: proc(t: ^testing.T, frame: [][4]u8) -> (pixels: [][4]u8, ok: bool) {
	pixels = make([][4]u8, len(frame), context.temp_allocator)
	copy(pixels, frame)
	for p in pixels {
		if !testing.expectf(t, p.a == 255, "a pixel is not opaque: %v", p) {
			return nil, false
		}
	}
	return pixels, true
}

golden_path :: proc(name: string, suffix := "") -> string {
	return fmt.tprintf("%s%s%s.ppm", GOLDEN_DIR if suffix == "" else GOLDEN_FAILURE_DIR, name, suffix)
}

golden_update_requested :: proc() -> bool {
	value, _ := os.lookup_env("UPDATE_GOLDEN", context.temp_allocator)
	return golden_parse_update(value)
}

golden_parse_update :: proc(value: string) -> bool {
	return value == "1"
}

@(test)
test_golden_update_requires_one :: proc(t: ^testing.T) {
	testing.expect(t, golden_parse_update("1"))
	for value in ([?]string{"", "0", "false", "off", "true", "yes", "2", "01", " 1", "1 "}) {
		testing.expectf(t, !golden_parse_update(value), "UPDATE_GOLDEN=%q must not rewrite snapshots", value)
	}
}

// Binary PPM (P6), the alpha channel dropped.
golden_ppm_bytes :: proc(pixels: [][4]u8) -> []u8 {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "P6\n%d %d\n255\n", GOLDEN_WIDTH, GOLDEN_HEIGHT)
	for p in pixels {
		strings.write_byte(&b, p.r)
		strings.write_byte(&b, p.g)
		strings.write_byte(&b, p.b)
	}
	return transmute([]u8)strings.to_string(b)
}

golden_write_ppm :: proc(path: string, pixels: [][4]u8) -> os.Error {
	if err := os.make_directory_all(path[:strings.last_index_byte(path, '/')]); err != nil && err != .Exist {
		return err
	}
	return os.write_entire_file(path, golden_ppm_bytes(pixels))
}

// Reads a snapshot written by golden_write_ppm, with alpha 255.
golden_read_ppm :: proc(path: string) -> (pixels: [][4]u8, ok: bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return nil, false
	}
	header := fmt.tprintf("P6\n%d %d\n255\n", GOLDEN_WIDTH, GOLDEN_HEIGHT)
	if len(data) != len(header) + GOLDEN_WIDTH * GOLDEN_HEIGHT * 3 || string(data[:len(header)]) != header {
		return nil, false
	}
	pixels = make([][4]u8, GOLDEN_WIDTH * GOLDEN_HEIGHT, context.temp_allocator)
	for &p, i in pixels {
		rgb := data[len(header) + i * 3:]
		p = {rgb[0], rgb[1], rgb[2], 255}
	}
	return pixels, true
}

Golden_Diff :: struct {
	// Pixels whose largest channel difference exceeds the tolerance.
	differing: int,
	// The largest channel difference anywhere.
	largest:   int,
	first:     [2]int,
}

golden_diff :: proc(got, want: [][4]u8, tolerance: int) -> (diff: Golden_Diff) {
	for y in 0 ..< GOLDEN_HEIGHT {
		for x in 0 ..< GOLDEN_WIDTH {
			i := y * GOLDEN_WIDTH + x
			largest := 0
			for k in 0 ..< 4 {
				largest = max(largest, abs(int(got[i][k]) - int(want[i][k])))
			}
			diff.largest = max(diff.largest, largest)
			if largest > tolerance {
				if diff.differing == 0 {
					diff.first = {x, y}
				}
				diff.differing += 1
			}
		}
	}
	return
}

// Whether a frame is close enough to the reference: few pixels differ by more than the tolerance.
golden_close_enough :: proc(diff: Golden_Diff) -> bool {
	return f32(diff.differing) <= GOLDEN_MAX_DIFFERING_FRACTION * GOLDEN_WIDTH * GOLDEN_HEIGHT
}

// Writes got, want and a difference image (white where they differ by more than the
// tolerance, the dimmed reference elsewhere) and returns a description of the paths.
golden_write_failure_images :: proc(name, label: string, got, want: [][4]u8, tolerance: int) -> string {
	picture := make([][4]u8, len(got), context.temp_allocator)
	for &p, i in picture {
		p = want[i] / 4
		for k in 0 ..< 4 {
			if abs(int(got[i][k]) - int(want[i][k])) > tolerance {
				p = {255, 255, 255, 255}
			}
		}
	}
	got_path := golden_path(name, fmt.tprintf(".%s", label))
	want_path := golden_path(name, ".reference")
	diff_path := golden_path(name, ".diff")
	if golden_write_ppm(got_path, got) != nil || golden_write_ppm(want_path, want) != nil || golden_write_ppm(diff_path, picture) != nil {
		return "(the images could not be written)"
	}
	return fmt.tprintf("%s, %s and %s", got_path, want_path, diff_path)
}

// Reads the snapshot of a case, reporting a missing or damaged one.
golden_snapshot :: proc(t: ^testing.T, name: string) -> (pixels: [][4]u8, ok: bool) {
	pixels, ok = golden_read_ppm(golden_path(name))
	testing.expectf(t, ok, "snapshot %s is missing or damaged; run UPDATE_GOLDEN=1 make test to create it", golden_path(name))
	return
}

@(test)
test_golden_software_matches_snapshots :: proc(t: ^testing.T) {
	update := golden_update_requested()
	for c in GOLDEN_CASES {
		got, ok := golden_render_software(t, c.document, c.images)
		if !ok {
			continue
		}
		if update {
			err := golden_write_ppm(golden_path(c.name), got)
			testing.expectf(t, err == nil, "writing %s: %v", golden_path(c.name), err)
			fmt.printfln("UPDATED: %s", golden_path(c.name))
			continue
		}
		want := golden_snapshot(t, c.name) or_continue
		diff := golden_diff(got, want, 0)
		if diff.differing > 0 {
			images := golden_write_failure_images(c.name, "software", got, want, 0)
			testing.expectf(t, false, "%s: the software renderer no longer matches its snapshot: %d pixels differ, the first at %v (images: %s). If the change is intended, run UPDATE_GOLDEN=1 make test", c.name, diff.differing, diff.first, images)
		}
		// A blank frame would match a blank snapshot.
		testing.expectf(t, len(distinct_colours(got)) > 3, "%s: the frame is nearly blank", c.name)
	}
}

distinct_colours :: proc(pixels: [][4]u8) -> map[[4]u8]struct{} {
	seen := make(map[[4]u8]struct{}, context.temp_allocator)
	for p in pixels {
		seen[p] = {}
	}
	return seen
}

// The comparison used for Metal must tell broken documents from the real ones. The software
// renderer stands in here so that the check also runs where there is no Metal device.
@(test)
test_golden_comparison_rejects_broken_documents :: proc(t: ^testing.T) {
	for c in GOLDEN_CASES {
		want := golden_snapshot(t, c.name) or_continue
		got, ok := golden_render_software(t, c.document, c.images)
		if ok {
			testing.expectf(t, golden_close_enough(golden_diff(got, want, GOLDEN_TOLERANCE)), "%s: the unbroken document is rejected", c.name)
		}
	}
	for b in golden_broken() {
		want := golden_snapshot(t, b.case_) or_continue
		got, ok := golden_render_software(t, b.document, b.images)
		if !ok {
			continue
		}
		diff := golden_diff(got, want, GOLDEN_TOLERANCE)
		testing.expectf(t, !golden_close_enough(diff), "%s: the comparison accepts it (%d pixels differ)", b.name, diff.differing)
	}
}

// A few pixels off by a rounding step are expected and accepted, but a frame with the
// same pixels off by more is not.
@(test)
test_golden_comparison_tolerance :: proc(t: ^testing.T) {
	want := make([][4]u8, GOLDEN_WIDTH * GOLDEN_HEIGHT, context.temp_allocator)
	got := make([][4]u8, len(want), context.temp_allocator)
	for &p in want {
		p = {10, 20, 30, 255}
	}
	copy(got, want)
	for i in 0 ..< len(got) {
		got[i].r += GOLDEN_TOLERANCE
	}
	testing.expect(t, golden_close_enough(golden_diff(got, want, GOLDEN_TOLERANCE)))
	for i in 0 ..< len(got) {
		got[i].r += 1
	}
	testing.expect(t, !golden_close_enough(golden_diff(got, want, GOLDEN_TOLERANCE)))
	copy(got, want)
	limit: f32 = GOLDEN_MAX_DIFFERING_FRACTION * GOLDEN_WIDTH * GOLDEN_HEIGHT
	few := int(limit)
	for i in 0 ..< few {
		got[i].g += 100
	}
	testing.expect(t, golden_close_enough(golden_diff(got, want, GOLDEN_TOLERANCE)))
	got[few].g += 100
	testing.expect(t, !golden_close_enough(golden_diff(got, want, GOLDEN_TOLERANCE)))
}
