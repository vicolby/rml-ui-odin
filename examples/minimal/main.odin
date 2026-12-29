/*
A minimal, headless RmlUi program: it loads a document, clicks its button through an
event listener, renders the result with the software renderer and writes it as a PPM
image.

	make run-example
	# or: ./build/minimal examples/minimal/assets/demo.rml out.ppm
*/
package minimal

import "core:fmt"
import "core:log"
import "core:os"
import "core:time"

import "../../backends/headless"
import rml "../../rmlui"

WIDTH :: 640
HEIGHT :: 360

App :: struct {
	status: ^rml.Element,
	clicks: int,
}

main :: proc() {
	context.logger = log.create_console_logger(.Info)
	defer log.destroy_console_logger(context.logger)

	if len(os.args) < 2 {
		fmt.eprintln("usage: minimal <document.rml> [output.ppm]")
		os.exit(2)
	}
	if !run(os.args[1], os.args[2] if len(os.args) > 2 else "") {
		os.exit(1)
	}
}

run :: proc(document_path, image_path: string) -> bool {
	start := time.tick_now()
	system := rml.System_Interface {
		user_data = &start,
		get_elapsed_time = proc(user_data: rawptr) -> f64 {
			return time.duration_seconds(time.tick_since((^time.Tick)(user_data)^))
		},
		log_message = proc(_: rawptr, type: rml.Log_Type, message: string) -> bool {
			#partial switch type {
			case .Error, .Assert:
				log.error(message)
			case .Warning:
				log.warn(message)
			case:
				log.info(message)
			}
			return true
		},
	}

	renderer: headless.Software_Renderer
	if headless.software_renderer_init(&renderer, WIDTH, HEIGHT) != nil {
		return false
	}
	defer headless.software_renderer_destroy(&renderer)

	font: headless.Box_Font
	headless.box_font_init(&font)
	defer headless.box_font_destroy(&font)

	rml.set_system_interface(&system)
	rml.set_font_engine_interface(&font.interface)
	if !rml.initialise() {
		log.error("RmlUi failed to initialise")
		return false
	}
	defer rml.shutdown()

	version := rml.get_version(context.temp_allocator)
	log.infof("RmlUi %s", version)

	ctx := rml.create_context("main", {WIDTH, HEIGHT}, &renderer.interface)
	document := rml.context_load_document(ctx, document_path)
	if document == nil {
		log.errorf("could not load %s", document_path)
		return false
	}
	rml.document_show(document)
	root := rml.document_as_element(document)

	app := App {
		status = rml.element_get_element_by_id(root, "status"),
	}
	button := rml.element_get_element_by_id(root, "button")
	if app.status == nil || button == nil {
		log.error("the document needs #status and #button elements")
		return false
	}

	on_click := rml.Event_Listener {
		user_data = &app,
		process_event = proc(listener: ^rml.Event_Listener, event: ^rml.Event) {
			a := (^App)(listener.user_data)
			a.clicks += 1
			target := rml.event_get_target_element(event)
			rml.element_set_class(target, "clicked", true)
			rml.element_set_inner_rml(a.status, fmt.tprintf("Clicked %d time(s).", a.clicks))
		},
	}
	rml.event_listener_init(&on_click)
	defer rml.event_listener_destroy(&on_click) // Also detaches it from the button.
	rml.element_add_event_listener(button, "click", &on_click)

	// Click the button the way a user would: move the mouse over it and press.
	rml.context_update(ctx)
	centre := rml.element_get_absolute_offset(button, .Border) + {rml.element_get_offset_width(button), rml.element_get_offset_height(button)} / 2
	rml.context_process_mouse_move(ctx, i32(centre.x), i32(centre.y), {})
	rml.context_process_mouse_button_down(ctx, .Left, {})
	rml.context_process_mouse_button_up(ctx, .Left, {})

	headless.software_renderer_clear(&renderer)
	rml.context_update(ctx)
	rml.context_render(ctx)

	status_text := rml.element_get_inner_rml(app.status, context.temp_allocator)
	fmt.printfln("document:   %s", rml.document_get_title(document))
	fmt.printfln("status:     %s", status_text)
	fmt.printfln("clicks:     %d", app.clicks)
	fmt.printfln("draw calls: %d", renderer.draw_calls)
	p := headless.software_renderer_pixel(&renderer, int(centre.x), int(centre.y) - 8)
	fmt.printfln("button pixel: #%02x%02x%02x", p.r, p.g, p.b)

	if image_path != "" {
		if err := headless.software_renderer_write_ppm(&renderer, image_path); err != nil {
			log.errorf("could not write %s: %v", image_path, err)
			return false
		}
		fmt.printfln("wrote %s", image_path)
	}
	return app.clicks == 1
}
