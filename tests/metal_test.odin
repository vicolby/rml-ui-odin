#+build darwin

package tests

import "core:fmt"
import "core:testing"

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
