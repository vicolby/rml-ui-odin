package rmlui

import "base:runtime"

/*
Receives events from the elements and contexts it is added to.

	listener := rmlui.Event_Listener{process_event = on_click, user_data = &app}
	rmlui.event_listener_init(&listener)
	rmlui.element_add_event_listener(button, "click", &listener)
	...
	rmlui.event_listener_destroy(&listener) // Also detaches it from button.

A listener stays attached until it is removed or its element is destroyed; on_detach is
called either way. event_listener_destroy detaches it from everything it is still attached
to. Destruction from a callback stops further callbacks immediately; native detachment
finishes before the enclosing RmlUi call returns.
*/
Event_Listener :: struct {
	user_data:        rawptr,
	process_event:    proc(listener: ^Event_Listener, event: ^Event),
	on_attach:        proc(listener: ^Event_Listener, element: ^Element), // Optional.
	on_detach:        proc(listener: ^Event_Listener, element: ^Element), // Optional.
	callback_context: runtime.Context, // Captured by event_listener_init.
	handle:           ^C_Event_Listener, // Set by event_listener_init.
}

// Creates the RmlUi side of a listener. The listener must not move until event_listener_destroy.
event_listener_init :: proc(listener: ^Event_Listener) {
	assert(listener.handle == nil, "event listener initialised twice")
	listener.callback_context = context
	callbacks := C_Event_Listener_Callbacks {
		user = listener,
		process_event = proc "c" (user: rawptr, event: ^Event) {
			l := (^Event_Listener)(user)
			if l.process_event != nil {
				context = l.callback_context
				l.process_event(l, event)
			}
		},
		on_attach = proc "c" (user: rawptr, element: ^Element) {
			l := (^Event_Listener)(user)
			if l.on_attach != nil {
				context = l.callback_context
				l.on_attach(l, element)
			}
		},
		on_detach = proc "c" (user: rawptr, element: ^Element) {
			l := (^Event_Listener)(user)
			if l.on_detach != nil {
				context = l.callback_context
				l.on_detach(l, element)
			}
		},
	}
	listener.handle = rml_event_listener_create(&callbacks)
}

// Destroys the RmlUi side of a listener, first detaching it from every element and context it is
// still attached to (on_detach is called for each when destruction starts outside callbacks).
event_listener_destroy :: proc(listener: ^Event_Listener) {
	if listener.handle != nil {
		handle := listener.handle
		listener.handle = nil
		rml_event_listener_destroy(handle)
	}
}

element_add_event_listener :: proc(element: ^Element, event: string, listener: ^Event_Listener, in_capture_phase := false) {
	assert(listener.handle != nil, "call event_listener_init before adding a listener")
	rml_element_add_event_listener(element, event, listener.handle, in_capture_phase)
}

element_remove_event_listener :: proc(element: ^Element, event: string, listener: ^Event_Listener, in_capture_phase := false) {
	if listener.handle != nil {
		rml_element_remove_event_listener(element, event, listener.handle, in_capture_phase)
	}
}

// Listens to events on the context's root element, for every document in it.
context_add_event_listener :: proc(ctx: ^Context, event: string, listener: ^Event_Listener, in_capture_phase := false) {
	assert(listener.handle != nil, "call event_listener_init before adding a listener")
	rml_context_add_event_listener(ctx, event, listener.handle, in_capture_phase)
}

context_remove_event_listener :: proc(ctx: ^Context, event: string, listener: ^Event_Listener, in_capture_phase := false) {
	if listener.handle != nil {
		rml_context_remove_event_listener(ctx, event, listener.handle, in_capture_phase)
	}
}

// Returns a string parameter of the event, such as "value" of a change event.
// ok is false if the event has no such parameter.
event_get_parameter_string :: proc(event: ^Event, key: string, allocator := context.allocator) -> (value: string, ok: bool, err: runtime.Allocator_Error) {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	ok = rml_event_get_parameter_string(event, key, string_sink, &sink)
	return sink.result, ok, sink.err
}

@(private)
C_Event_Listener :: struct {}

@(private)
C_Event_Listener_Callbacks :: struct {
	user:          rawptr,
	process_event: proc "c" (user: rawptr, event: ^Event),
	on_attach:     proc "c" (user: rawptr, element: ^Element),
	on_detach:     proc "c" (user: rawptr, element: ^Element),
}
