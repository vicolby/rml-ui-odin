#+build darwin

package main

import "core:fmt"
import NS "core:sys/darwin/Foundation"
import AppKit "vendor:darwin/AppKit"

import "rml:backends/metal"

main :: proc() {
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
	fmt.assertf(err == .None, "target_init_view: %v", err)
	defer metal.target_destroy(&target)

	got := target.layer->frame()
	fmt.assertf(got == NS.Rect{{13, 13}, {120, 80}}, "layer frame %v, want the view frame", got)
	metal.target_place_layer(&target)
	fmt.assertf(target.layer->frame() == got, "layer placement changed across frames")
}
