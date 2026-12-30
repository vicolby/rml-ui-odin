#+build !darwin

package tests

import "core:fmt"
import "core:testing"

@(test)
test_metal_offscreen_clear_readback :: proc(_: ^testing.T) {
	fmt.println("SKIP: Metal offscreen clear is only available on macOS")
}
