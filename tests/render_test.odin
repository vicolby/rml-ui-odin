package tests

import "core:testing"

import "../backends/headless"
import rml "../rmlui"

RENDER_DOCUMENT :: `
<rml>
<head>
	<style>
		body { display: block; width: 100%; height: 100%; background-color: #102030; font-family: test; font-size: 20px; }
		#red { display: block; position: absolute; left: 10px; top: 20px; width: 40px; height: 30px; background-color: #ff0000; }
		#half { display: block; position: absolute; left: 100px; top: 20px; width: 20px; height: 20px; background-color: #ffffff80; }
		#clip { display: block; position: absolute; left: 10px; top: 100px; width: 30px; height: 20px; overflow: hidden; }
		#wide { display: block; width: 200px; height: 20px; background-color: #00ff00; }
		#text { display: block; position: absolute; left: 150px; top: 100px; color: #0000ff; }
	</style>
</head>
<body>
	<div id="red"/>
	<div id="half"/>
	<div id="clip"><div id="wide"/></div>
	<div id="text">AB</div>
</body>
</rml>
`

@(test)
test_render_backgrounds_and_blending :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	if fixture_load(&f, RENDER_DOCUMENT) == nil {
		return
	}
	fixture_render(&f)
	r := &f.renderer
	testing.expect(t, r.draw_calls > 0)

	background := [4]u8{0x10, 0x20, 0x30, 0xff}
	testing.expect_value(t, headless.software_renderer_pixel(r, 0, 0), background)
	testing.expect_value(t, headless.software_renderer_pixel(r, WIDTH - 1, HEIGHT - 1), background)

	// The red box covers [10, 50) x [20, 50).
	red := [4]u8{0xff, 0, 0, 0xff}
	testing.expect_value(t, headless.software_renderer_pixel(r, 10, 20), red)
	testing.expect_value(t, headless.software_renderer_pixel(r, 49, 49), red)
	testing.expect_value(t, headless.software_renderer_pixel(r, 9, 20), background)
	testing.expect_value(t, headless.software_renderer_pixel(r, 50, 20), background)
	testing.expect_value(t, headless.software_renderer_pixel(r, 10, 50), background)

	// Half-transparent white over the background, blended once (no seam on the quad diagonal).
	half := headless.software_renderer_pixel(r, 110, 30)
	diagonal := headless.software_renderer_pixel(r, 105, 25)
	testing.expect_value(t, diagonal, half)
	for k in 0 ..< 3 {
		expected := 128 + int(background[k]) * 127 / 255
		testing.expectf(t, abs(int(half[k]) - expected) <= 1, "channel %d: got %d, want %d", k, half[k], expected)
	}
}

@(test)
test_render_scissor_clips_overflow :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	if fixture_load(&f, RENDER_DOCUMENT) == nil {
		return
	}
	fixture_render(&f)
	r := &f.renderer
	green := [4]u8{0, 0xff, 0, 0xff}
	testing.expect_value(t, headless.software_renderer_pixel(r, 10, 100), green)
	testing.expect_value(t, headless.software_renderer_pixel(r, 39, 119), green)
	// #wide is 200px wide but its 30px parent hides the overflow.
	testing.expect_value(t, headless.software_renderer_pixel(r, 40, 100), [4]u8{0x10, 0x20, 0x30, 0xff})
}

@(test)
test_render_text_through_font_engine :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, RENDER_DOCUMENT)
	if document == nil {
		return
	}
	fixture_render(&f)
	r := &f.renderer

	// Glyph boxes are drawn with the white callback texture tinted by the text colour,
	// so the inside of the first glyph is pure blue.
	step := headless.advance(20)
	text := by_id(document, "text")
	baseline := rml.element_get_absolute_top(text) + 0.8 * 20 // The line box is font-size high; ascent 0.8.
	testing.expect_value(t, rml.element_get_offset_width(text), f32(2 * step)) // Absolute: shrinks to fit "AB".
	inside := headless.software_renderer_pixel(r, 150 + step / 2, int(baseline) - 3)
	testing.expect_value(t, inside, [4]u8{0, 0, 0xff, 0xff})
	// Between two glyphs there is a one pixel gap on each side.
	gap := headless.software_renderer_pixel(r, 150 + step, int(baseline) - 3)
	testing.expect_value(t, gap, [4]u8{0x10, 0x20, 0x30, 0xff})
}

@(test)
test_render_resources_released_at_shutdown :: proc(t: ^testing.T) {
	f: Fixture
	if !fixture_init(&f, t) {
		fixture_destroy(&f)
		return
	}
	if fixture_load(&f, RENDER_DOCUMENT) != nil {
		fixture_render(&f)
		testing.expect(t, len(f.renderer.geometries) > 0)
		testing.expect_value(t, len(f.renderer.textures), 1) // The box font glyph texture.
	}
	rml.shutdown()
	testing.expect_value(t, len(f.renderer.geometries), 0)
	testing.expect_value(t, len(f.renderer.textures), 0)

	// fixture_destroy shuts down again, so initialise once more to keep it balanced.
	rml.set_font_engine_interface(&f.font.interface)
	testing.expect(t, rml.initialise())
	fixture_destroy(&f)
}

@(test)
test_texture_release_regenerates_cached_text :: proc(t: ^testing.T) {
	other: headless.Software_Renderer
	testing.expect_value(t, headless.software_renderer_init(&other, WIDTH, HEIGHT), nil)
	defer headless.software_renderer_destroy(&other)
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	State :: struct {
		generated: int,
	}
	state: State
	f.font.glyph_texture.user_data = &state
	f.font.glyph_texture.generate = proc(user: rawptr, texture: ^rml.Callback_Texture) -> bool {
		s := (^State)(user)
		s.generated += 1
		pixel := [4]u8{255, 255, 255, 255}
		if s.generated > 2 {
			pixel = {255, 0, 0, 255}
		}
		return rml.callback_texture_generate(texture, pixel[:], {1, 1})
	}
	other_ctx := rml.create_context("other", {WIDTH, HEIGHT}, &other.interface)
	if !testing.expect(t, other_ctx != nil) {
		return
	}
	defer rml.remove_context("other")
	document := fixture_load(&f, RENDER_DOCUMENT)
	if document == nil {
		return
	}
	other_doc := rml.context_load_document_from_memory(other_ctx, RENDER_DOCUMENT)
	if !testing.expect(t, other_doc != nil) {
		return
	}
	rml.document_show(other_doc)
	rml.context_update(other_ctx)
	fixture_render(&f)
	rml.context_render(other_ctx)
	testing.expect_value(t, state.generated, 2)
	baseline := rml.element_get_absolute_top(by_id(document, "text")) + 16
	x, y := 155, int(baseline) - 3
	for renderer in ([2]^headless.Software_Renderer{&f.renderer, &other}) {
		testing.expect_value(t, headless.software_renderer_pixel(renderer, x, y), [4]u8{0, 0, 255, 255})
		testing.expect_value(t, len(renderer.textures), 1)
	}
	for _ in 0 ..< 2 {
		rml.texture_source_release_textures(&f.font.glyph_texture)
	}
	for renderer in ([2]^headless.Software_Renderer{&f.renderer, &other}) {
		testing.expect_value(t, len(renderer.textures), 0)
		headless.software_renderer_clear(renderer)
	}
	rml.context_render(f.ctx)
	rml.context_render(other_ctx)
	testing.expect_value(t, state.generated, 4)
	for renderer in ([2]^headless.Software_Renderer{&f.renderer, &other}) {
		testing.expect_value(t, headless.software_renderer_pixel(renderer, x, y), [4]u8{0, 0, 0, 255})
		testing.expect_value(t, len(renderer.textures), 1)
	}
	rml.release_font_resources()
	fixture_render(&f)
	testing.expect_value(t, state.generated, 5)
	testing.expect_value(t, headless.software_renderer_pixel(&f.renderer, x, y), [4]u8{0, 0, 0, 255})
}

@(test)
test_text_opacity_applied_once :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, `<rml><head><style>
		body { display: block; font-family: test; font-size: 20px; }
		#text { display: block; position: absolute; left: 20px; top: 20px; color: white; opacity: 0.5; }
	</style></head><body><div id="text">A</div></body></rml>`)
	if document == nil {
		return
	}
	fixture_render(&f)
	baseline := rml.element_get_absolute_top(by_id(document, "text")) + 16
	pixel := headless.software_renderer_pixel(&f.renderer, 25, int(baseline) - 3)
	for channel in pixel {
		testing.expectf(t, abs(int(channel) - 128) <= 1, "half opacity channel: got %d, want about 128", channel)
	}
}
