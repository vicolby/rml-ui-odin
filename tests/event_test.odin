package tests

import "core:strings"
import "core:testing"

import rml "../rmlui"

EVENT_DOCUMENT :: `
<rml>
<head>
	<style>
		body { display: block; font-family: test; font-size: 16px; }
		#outer { display: block; width: 200px; height: 100px; }
		#inner { display: block; width: 100px; height: 50px; }
		input { display: inline-block; width: 100px; height: 20px; }
	</style>
</head>
<body>
	<div id="outer"><div id="inner">target</div></div>
	<input id="field" type="text" value=""/>
</body>
</rml>
`

Recorder :: struct {
	types:    [dynamic]string,
	targets:  [dynamic]^rml.Element,
	phases:   [dynamic]rml.Event_Phase,
	button:   i32,
	mouse_x:  i32,
	value:    string,
	stop:     bool,
	attached: int,
	detached: int,
}

recorder_destroy :: proc(r: ^Recorder) {
	delete(r.types)
	delete(r.targets)
	delete(r.phases)
	delete(r.value)
}

record :: proc(listener: ^rml.Event_Listener, event: ^rml.Event) {
	r := (^Recorder)(listener.user_data)
	// The type string belongs to the event, so keep a copy.
	append(&r.types, strings.clone(rml.event_get_type(event), context.temp_allocator))
	append(&r.targets, rml.event_get_current_element(event))
	append(&r.phases, rml.event_get_phase(event))
	if rml.event_get_type(event) == "click" {
		r.button = rml.event_get_parameter_int(event, "button", -1)
		r.mouse_x = rml.event_get_parameter_int(event, "mouse_x", -1)
	}
	if rml.event_get_type(event) == "change" {
		value, ok, _ := rml.event_get_parameter_string(event, "value")
		if ok {
			delete(r.value)
			r.value = value
		}
	}
	if r.stop {
		rml.event_stop_propagation(event)
	}
}

new_listener :: proc(r: ^Recorder) -> rml.Event_Listener {
	return {
		user_data = r,
		process_event = record,
		on_attach = proc(listener: ^rml.Event_Listener, _: ^rml.Element) {
			(^Recorder)(listener.user_data).attached += 1
		},
		on_detach = proc(listener: ^rml.Event_Listener, _: ^rml.Element) {
			(^Recorder)(listener.user_data).detached += 1
		},
	}
}

click_at :: proc(ctx: ^rml.Context, x, y: i32) {
	rml.context_process_mouse_move(ctx, x, y, {})
	rml.context_process_mouse_button_down(ctx, .Left, {})
	rml.context_process_mouse_button_up(ctx, .Left, {})
}

@(test)
test_mouse_click_bubbles_through_listeners :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	inner, outer := by_id(document, "inner"), by_id(document, "outer")

	rec: Recorder
	defer recorder_destroy(&rec)
	listener := new_listener(&rec)
	rml.event_listener_init(&listener)
	defer rml.event_listener_destroy(&listener)

	rml.element_add_event_listener(inner, "click", &listener)
	rml.element_add_event_listener(outer, "click", &listener)
	rml.context_add_event_listener(f.ctx, "click", &listener, in_capture_phase = true)
	testing.expect_value(t, rec.attached, 3)

	testing.expect_value(t, rml.context_get_element_at_point(f.ctx, {10, 10}), inner)
	click_at(f.ctx, 10, 10)

	// Capture on the root element first, then the target, then bubbling to outer.
	testing.expect_value(t, len(rec.types), 3)
	if len(rec.types) == 3 {
		testing.expect_value(t, rec.types[0], "click")
		testing.expect_value(t, rec.phases[0], rml.Event_Phase.Capture)
		testing.expect_value(t, rec.targets[1], inner)
		testing.expect_value(t, rec.phases[1], rml.Event_Phase.Target)
		testing.expect_value(t, rec.targets[2], outer)
		testing.expect_value(t, rec.phases[2], rml.Event_Phase.Bubble)
	}
	testing.expect_value(t, rec.button, 0)
	testing.expect_value(t, rec.mouse_x, 10)
	testing.expect_value(t, rml.context_get_hover_element(f.ctx), inner)

	// Stopping propagation at the target keeps the event from bubbling to outer.
	clear(&rec.types)
	clear(&rec.targets)
	clear(&rec.phases)
	rml.context_remove_event_listener(f.ctx, "click", &listener, in_capture_phase = true)
	rec.stop = true
	rml.element_click(inner)
	testing.expect_value(t, len(rec.types), 1)

	rml.element_remove_event_listener(inner, "click", &listener)
	rml.element_remove_event_listener(outer, "click", &listener)
	testing.expect_value(t, rec.detached, 3)
}

@(test)
test_custom_event_and_detach_on_destroy :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	inner := by_id(document, "inner")

	id := rml.register_event_type("odin-ping", interruptible = true, bubbles = false)
	testing.expect(t, id > 0)

	rec: Recorder
	defer recorder_destroy(&rec)
	listener := new_listener(&rec)
	rml.event_listener_init(&listener)
	defer rml.event_listener_destroy(&listener)
	rml.element_add_event_listener(inner, "odin-ping", &listener)
	rml.element_add_event_listener(by_id(document, "outer"), "odin-ping", &listener)

	testing.expect(t, rml.element_dispatch_event(inner, "odin-ping"))
	testing.expect_value(t, len(rec.types), 1) // Registered as non-bubbling.

	// Closing the document destroys its elements, which detaches the listener from both.
	rml.document_close(document)
	rml.context_update(f.ctx)
	testing.expect_value(t, rec.detached, 2)
}

@(test)
test_destroying_an_attached_listener_detaches_it :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	inner := by_id(document, "inner")

	rec: Recorder
	defer recorder_destroy(&rec)
	listener := new_listener(&rec)
	rml.event_listener_init(&listener)
	rml.element_add_event_listener(inner, "click", &listener)
	rml.element_add_event_listener(inner, "click", &listener) // Adding twice attaches once.
	rml.element_add_event_listener(inner, "mousedown", &listener)
	rml.context_add_event_listener(f.ctx, "click", &listener)
	testing.expect_value(t, rec.attached, 3)

	rml.event_listener_destroy(&listener)
	testing.expect_value(t, rec.detached, 3)
	testing.expect(t, listener.handle == nil)

	// The element no longer calls the destroyed listener.
	click_at(f.ctx, 10, 10)
	testing.expect_value(t, len(rec.types), 0)
}

@(test)
test_keyboard_and_text_input :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	field := by_id(document, "field")

	rec: Recorder
	defer recorder_destroy(&rec)
	listener := new_listener(&rec)
	rml.event_listener_init(&listener)
	defer rml.event_listener_destroy(&listener)
	rml.element_add_event_listener(field, "change", &listener)
	rml.element_add_event_listener(field, "keydown", &listener)

	testing.expect(t, rml.element_focus(field))
	testing.expect_value(t, rml.context_get_focus_element(f.ctx), field)
	rml.context_process_text_input(f.ctx, "héllo")
	rml.context_process_text_input_character(f.ctx, '!')
	rml.context_process_key_down(f.ctx, .Back, {})
	rml.context_process_key_up(f.ctx, .Back, {})
	rml.context_update(f.ctx)

	value, ok, _ := rml.element_get_attribute(field, "value", context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, value, "héllo")
	testing.expect_value(t, rec.value, "héllo")
	testing.expect(t, slice_contains(rec.types[:], "keydown"))

	rml.element_blur(field)
	testing.expect(t, rml.context_get_focus_element(f.ctx) != field)
}

@(test)
test_mouse_wheel_scrolls :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `<rml><head><style>
		body { display: block; font-family: test; font-size: 16px; }
		#scroller { display: block; width: 100px; height: 50px; overflow-y: scroll; }
		p { display: block; height: 20px; }
	</style></head><body><div id="scroller">`)
	for _ in 0 ..< 20 {
		strings.write_string(&b, "<p>line</p>")
	}
	strings.write_string(&b, `</div></body></rml>`)
	document := fixture_load(&f, strings.to_string(b))
	if document == nil {
		return
	}
	scroller := by_id(document, "scroller")
	testing.expect_value(t, rml.element_get_scroll_height(scroller), 400)
	rml.element_set_scroll_top(scroller, 60)
	testing.expect_value(t, rml.element_get_scroll_top(scroller), 60)
	rml.element_set_scroll_top(scroller, 0)

	rml.context_process_mouse_move(f.ctx, 10, 10, {})
	rml.context_process_mouse_wheel(f.ctx, {0, 1}, {})
	for _ in 0 ..< 60 {
		f.time += 0.05
		rml.context_update(f.ctx)
	}
	testing.expect(t, rml.element_get_scroll_top(scroller) > 0, "mouse wheel should scroll")
}

slice_contains :: proc(s: []string, value: string) -> bool {
	for v in s {
		if v == value {
			return true
		}
	}
	return false
}

@(test)
test_reentrant_listener_explicit_removal :: proc(t: ^testing.T) {
	for from_context in ([2]bool{false, true}) {
		for capture in ([2]bool{false, true}) {
			f: Fixture
			defer fixture_destroy(&f)
			if !fixture_init(&f, t) {
				return
			}
			document := fixture_load(&f, EVENT_DOCUMENT)
			if document == nil {
				return
			}
			detached := 0
			listener := rml.Event_Listener {
				user_data = &detached,
				on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
					(^int)(l.user_data)^ += 1
					rml.event_listener_destroy(l)
				},
			}
			rml.event_listener_init(&listener)
			defer rml.event_listener_destroy(&listener)
			if from_context {
				rml.context_add_event_listener(f.ctx, "click", &listener, capture)
				rml.context_remove_event_listener(f.ctx, "click", &listener, capture)
			} else {
				inner := by_id(document, "inner")
				rml.element_add_event_listener(inner, "click", &listener, capture)
				rml.element_remove_event_listener(inner, "click", &listener, capture)
			}
			testing.expect_value(t, detached, 1)
			testing.expect(t, listener.handle == nil)
		}
	}
}

@(test)
test_reentrant_listener_bulk_detach :: proc(t: ^testing.T) {
	for mode in 0 ..< 4 {
		f: Fixture
		defer fixture_destroy(&f)
		if !fixture_init(&f, t) {
			return
		}
		document := fixture_load(&f, EVENT_DOCUMENT)
		if document == nil {
			return
		}
		detached := 0
		listener := rml.Event_Listener {
			user_data = &detached,
			on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
				(^int)(l.user_data)^ += 1
				rml.event_listener_destroy(l)
			},
		}
		rml.event_listener_init(&listener)
		defer rml.event_listener_destroy(&listener)
		inner := by_id(document, "inner")
		for capture in ([2]bool{false, true}) {
			rml.element_add_event_listener(inner, "click", &listener, capture)
			rml.element_add_event_listener(inner, "mousedown", &listener, capture)
		}
		rml.element_add_event_listener(by_id(document, "field"), "click", &listener)
		rml.context_add_event_listener(f.ctx, "click", &listener)
		switch mode {
		case 0:
			rml.element_set_inner_rml(by_id(document, "outer"), "")
		case 1:
			rml.document_close(document)
			rml.context_update(f.ctx)
		case 2:
			testing.expect(t, rml.remove_context("test"))
			f.ctx = nil
		case 3:
			rml.event_listener_destroy(&listener)
		}
		testing.expect_value(t, detached, 6 if mode == 3 else 1)
		testing.expect(t, listener.handle == nil)
	}
}

@(test)
test_listener_teardown_destroys_other_target :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	State :: struct {
		parent:   ^rml.Element,
		target:   ^rml.Element,
		detached: int,
	}
	state := State {
		parent = rml.document_as_element(document),
		target = by_id(document, "outer"),
	}
	listener := rml.Event_Listener {
		user_data = &state,
		on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
			s := (^State)(l.user_data)
			s.detached += 1
			if s.target != nil {
				target := s.target
				s.target = nil
				rml.element_remove_child(s.parent, target)
			}
			rml.event_listener_destroy(l)
		},
	}
	rml.event_listener_init(&listener)
	defer rml.event_listener_destroy(&listener)
	rml.element_add_event_listener(by_id(document, "inner"), "click", &listener)
	rml.element_add_event_listener(by_id(document, "inner"), "mousedown", &listener, true)
	rml.element_add_event_listener(by_id(document, "field"), "click", &listener)
	rml.event_listener_destroy(&listener)
	testing.expect_value(t, state.detached, 3)
	testing.expect(t, listener.handle == nil)
	testing.expect(t, by_id(document, "inner") == nil)
}

@(test)
test_cross_listener_bulk_teardown :: proc(t: ^testing.T) {
	for mode in 0 ..< 8 {
		for capture in ([2]bool{false, true}) {
			f: Fixture
			defer fixture_destroy(&f)
			if !fixture_init(&f, t) {
				return
			}
			document := fixture_load(&f, EVENT_DOCUMENT)
			if document == nil {
				return
			}
			State :: struct {
				victim:           ^rml.Event_Listener,
				survivor:         ^rml.Element,
				trigger_detaches: int,
				victim_callbacks: int,
			}
			state: State
			victim := rml.Event_Listener {
				user_data = &state,
				process_event = proc(l: ^rml.Event_Listener, _: ^rml.Event) {
					(^State)(l.user_data).victim_callbacks += 1
				},
				on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
					(^State)(l.user_data).victim_callbacks += 1
				},
			}
			state.victim = &victim
			state.survivor = by_id(document, "field")
			rml.register_event_type("odin-pending", interruptible = true, bubbles = false)
			trigger := rml.Event_Listener {
				user_data = &state,
				on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
					s := (^State)(l.user_data)
					s.trigger_detaches += 1
					rml.event_listener_destroy(s.victim)
					rml.element_dispatch_event(s.survivor, "odin-pending")
				},
			}
			rml.event_listener_init(&trigger)
			defer rml.event_listener_destroy(&trigger)
			rml.event_listener_init(&victim)
			defer rml.event_listener_destroy(&victim)
			inner := by_id(document, "inner")
			if mode == 5 {
				inner = rml.document_create_element(document, "div")
			}
			rml.element_add_event_listener(inner, "click", &trigger, capture)
			rml.element_add_event_listener(inner, "click", &victim, capture)
			rml.element_add_event_listener(state.survivor, "odin-pending", &victim)
			switch mode {
			case 0:
				rml.document_close(document)
				rml.context_update(f.ctx)
			case 1:
				rml.context_unload_document(f.ctx, document)
				rml.context_update(f.ctx)
			case 2:
				rml.context_unload_all_documents(f.ctx)
				rml.context_update(f.ctx)
			case 3:
				rml.element_set_inner_rml(by_id(document, "outer"), "")
			case 4:
				testing.expect(t, rml.element_remove_child(by_id(document, "outer"), inner))
			case 5:
				rml.element_release(inner)
			case 6:
				testing.expect(t, rml.remove_context("test"))
				f.ctx = nil
			case 7:
				rml.shutdown()
				f.ctx = nil
				rml.set_system_interface(&f.system)
				rml.set_font_engine_interface(&f.font.interface)
				testing.expect(t, rml.initialise())
			}
			testing.expect_value(t, state.trigger_detaches, 1)
			testing.expect_value(t, state.victim_callbacks, 0)
			testing.expect(t, victim.handle == nil)
			if mode >= 3 && mode <= 5 {
				rml.element_dispatch_event(state.survivor, "odin-pending")
				testing.expect_value(t, state.victim_callbacks, 0)
			}
		}
	}
}

@(test)
test_cross_listener_dispatch_destruction :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	callbacks := 0
	victim := rml.Event_Listener {
		user_data = &callbacks,
		process_event = proc(l: ^rml.Event_Listener, _: ^rml.Event) {
			(^int)(l.user_data)^ += 1
		},
		on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
			(^int)(l.user_data)^ += 1
		},
	}
	trigger := rml.Event_Listener {
		user_data = &victim,
		process_event = proc(l: ^rml.Event_Listener, _: ^rml.Event) {
			rml.event_listener_destroy((^rml.Event_Listener)(l.user_data))
		},
	}
	rml.event_listener_init(&trigger)
	defer rml.event_listener_destroy(&trigger)
	rml.event_listener_init(&victim)
	defer rml.event_listener_destroy(&victim)
	inner := by_id(document, "inner")
	rml.element_add_event_listener(inner, "click", &trigger)
	rml.element_add_event_listener(inner, "click", &victim)
	rml.element_click(inner)
	testing.expect(t, victim.handle == nil)
	testing.expect_value(t, callbacks, 0)
}

@(test)
test_listener_destruction_during_attach :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, EVENT_DOCUMENT)
	if document == nil {
		return
	}
	detached := 0
	listener := rml.Event_Listener {
		user_data = &detached,
		on_attach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
			rml.event_listener_destroy(l)
		},
		on_detach = proc(l: ^rml.Event_Listener, _: ^rml.Element) {
			(^int)(l.user_data)^ += 1
		},
	}
	rml.event_listener_init(&listener)
	defer rml.event_listener_destroy(&listener)
	rml.element_add_event_listener(by_id(document, "inner"), "click", &listener)
	testing.expect(t, listener.handle == nil)
	testing.expect_value(t, detached, 0)
}
