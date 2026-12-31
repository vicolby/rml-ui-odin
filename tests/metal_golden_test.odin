#+build darwin

package tests

import "core:fmt"
import "core:testing"

import "../backends/metal"
import rml "../rmlui"

// Renders a document through the Metal backend into an offscreen target. The software
// renderer of the fixture is created too (RmlUi needs one context to initialise) but unused.
golden_render_metal :: proc(t: ^testing.T, document: string, images: bool) -> (pixels: [][4]u8, ok: bool) {
	target: metal.Target
	r: metal.Renderer
	if !metal_setup(t, &target, &r, GOLDEN_WIDTH, GOLDEN_HEIGHT) {
		return nil, false
	}
	// Runs after fixture_destroy, which shuts RmlUi down and releases its geometry.
	defer metal_teardown(&target, &r)
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t, width = GOLDEN_WIDTH, height = GOLDEN_HEIGHT) {
		return nil, false
	}
	ctx := rml.create_context("metal", {GOLDEN_WIDTH, GOLDEN_HEIGHT}, &r.interface)
	if !testing.expect(t, ctx != nil, "create_context failed") {
		return nil, false
	}
	loaded := rml.context_load_document_from_memory(ctx, document)
	if !testing.expect(t, loaded != nil, "document failed to load in the Metal context") {
		return nil, false
	}
	rml.document_show(loaded)
	if !testing.expect_value(t, metal.renderer_begin_frame(&r, {}), metal.Error.None) {
		return nil, false
	}
	rml.context_update(ctx)
	rml.context_render(ctx)
	if !testing.expect_value(t, metal.renderer_end_frame(&r), metal.Error.None) {
		return nil, false
	}
	frame := make([][4]u8, GOLDEN_WIDTH * GOLDEN_HEIGHT, context.temp_allocator)
	if !testing.expect_value(t, metal.target_read_pixels(&target, frame), metal.Error.None) {
		return nil, false
	}
	return golden_opaque_copy(t, frame)
}

// Reports a skip when there is no Metal device, once for the test instead of once per document.
golden_metal_available :: proc() -> bool {
	target: metal.Target
	err := metal.target_init_offscreen(&target, 1, 1)
	metal.target_destroy(&target)
	if err == .No_Device {
		fmt.println("SKIP: Metal golden comparison requires an available Metal device")
		return false
	}
	return true
}

@(test)
test_golden_metal_matches_snapshots :: proc(t: ^testing.T) {
	if !golden_metal_available() {
		return
	}
	for c in GOLDEN_CASES {
		want := golden_snapshot(t, c.name) or_continue
		got := golden_render_metal(t, c.document, c.images) or_continue
		diff := golden_diff(got, want, GOLDEN_TOLERANCE)
		if !golden_close_enough(diff) {
			images := golden_write_failure_images(c.name, "metal", got, want, GOLDEN_TOLERANCE)
			testing.expectf(t, false, "%s: Metal differs from the snapshot: %d pixels differ by more than %d (largest difference %d), the first at %v (images: %s)", c.name, diff.differing, GOLDEN_TOLERANCE, diff.largest, diff.first, images)
		}
	}
}

@(test)
test_golden_metal_rejects_broken_documents :: proc(t: ^testing.T) {
	if !golden_metal_available() {
		return
	}
	for b in golden_broken() {
		want := golden_snapshot(t, b.case_) or_continue
		got := golden_render_metal(t, b.document, b.images) or_continue
		diff := golden_diff(got, want, GOLDEN_TOLERANCE)
		testing.expectf(t, !golden_close_enough(diff), "%s: the comparison accepts the Metal output (%d pixels differ)", b.name, diff.differing)
	}
}
