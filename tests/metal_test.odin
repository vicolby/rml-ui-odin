#+build darwin

package tests

import "core:fmt"
import "core:testing"

import NS "core:sys/darwin/Foundation"
import AppKit "vendor:darwin/AppKit"

import "../backends/metal"

@(test)
test_metal_offscreen_clear_readback :: proc(t: ^testing.T) {
	target: metal.Target
	err := metal.target_init_offscreen(&target, 17, 11)
	if err == .No_Device {
		fmt.println("SKIP: Metal offscreen clear requires an available Metal device")
		return
	}
	if !testing.expect_value(t, err, metal.Error.None) {
		return
	}
	defer metal.target_destroy(&target)

	pixels: [17 * 11][4]u8
	// Unequal channels and a partial alpha catch BGRA swaps, sRGB conversion,
	// and unwanted premultiplication. Repeated clears catch stale readback.
	for color in ([3][4]u8{{17, 93, 201, 128}, {255, 0, 64, 255}, {0, 255, 0, 0}}) {
		clear := [4]f64{f64(color[0]) / 255, f64(color[1]) / 255, f64(color[2]) / 255, f64(color[3]) / 255}
		if !testing.expect_value(t, metal.target_clear(&target, clear), metal.Error.None) {
			return
		}
		if !testing.expect_value(t, metal.target_read_pixels(&target, pixels[:]), metal.Error.None) {
			return
		}
		for pixel, i in pixels {
			if !testing.expectf(t, pixel == color, "pixel %d: got %v, want %v", i, pixel, color) {
				return
			}
		}
	}
}

@(test)
test_metal_layer_frame_pure :: proc(t: ^testing.T) {
	for frame in ([]NS.Rect{{{0, 0}, {40, 30}}, {{13, 13}, {200, 100}}, {{-5.5, 7}, {1, 333}}}) {
		testing.expect_value(t, metal.layer_frame(frame), frame)
	}
}

@(test)
test_metal_view_layer_covers_offset_view :: proc(t: ^testing.T) {
	NS.scoped_autoreleasepool()
	container := AppKit.View.alloc()->initWithFrame({{0, 0}, {300, 200}})
	defer container->release()
	view := AppKit.View.alloc()->initWithFrame({{13, 13}, {120, 80}})
	defer view->release()
	container->addSubview(view)

	target: metal.Target
	err := metal.target_init_view(&target, view, 120, 80)
	if err == .No_Device {
		fmt.println("SKIP: Metal view placement requires an available Metal device")
		return
	}
	if !testing.expect_value(t, err, metal.Error.None) {
		return
	}
	defer metal.target_destroy(&target)

	got := target.layer->frame()
	testing.expectf(t, got == NS.Rect{{13, 13}, {120, 80}}, "layer frame %v, want the view frame", got)
	// Placement is idempotent across frames.
	metal.target_place_layer(&target)
	testing.expect_value(t, target.layer->frame(), got)
}
