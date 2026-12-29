package rmlui

import "base:runtime"

// Returns the space-separated class names.
element_get_class_names :: proc(element: ^Element, allocator := context.allocator) -> (names: string, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	rml_element_get_class_names(element, string_sink, &sink)
	return sink.result, sink.err
}

// Returns a selector-like address such as "body > div#main > p.note", for diagnostics.
element_get_address :: proc(element: ^Element, include_pseudo_classes := false, include_parents := true, allocator := context.allocator) -> (address: string, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	rml_element_get_address(element, include_pseudo_classes, include_parents, string_sink, &sink)
	return sink.result, sink.err
}

// Returns the element's value of a style property as RCSS text, for example "50px".
// ok is false if the property name is unknown.
element_get_property :: proc(element: ^Element, name: string, allocator := context.allocator) -> (value: string, ok: bool, err: runtime.Allocator_Error) {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	ok = rml_element_get_property(element, name, string_sink, &sink)
	return sink.result, ok, sink.err
}

// Like element_get_property, but only for properties set on the element itself.
element_get_local_property :: proc(element: ^Element, name: string, allocator := context.allocator) -> (value: string, ok: bool, err: runtime.Allocator_Error) {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	ok = rml_element_get_local_property(element, name, string_sink, &sink)
	return sink.result, ok, sink.err
}

// Returns an attribute converted to a string. ok is false if the element has no such attribute.
element_get_attribute :: proc(element: ^Element, name: string, allocator := context.allocator) -> (value: string, ok: bool, err: runtime.Allocator_Error) {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	ok = rml_element_get_attribute(element, name, string_sink, &sink)
	return sink.result, ok, sink.err
}

// Returns the element's children serialised as RML.
element_get_inner_rml :: proc(element: ^Element, allocator := context.allocator) -> (rml: string, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := String_Sink_State{ctx = context, allocator = allocator}
	rml_element_get_inner_rml(element, string_sink, &sink)
	return sink.result, sink.err
}

// Returns every descendant with the tag. The slice is allocated; the elements are owned by RmlUi.
element_get_elements_by_tag_name :: proc(element: ^Element, tag: string, allocator := context.allocator) -> (elements: []^Element, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := Element_Sink_State{ctx = context, allocator = allocator}
	rml_element_get_elements_by_tag_name(element, tag, element_sink, &sink)
	return sink.result, sink.err
}

// Returns every descendant with the class. The slice is allocated; the elements are owned by RmlUi.
element_get_elements_by_class_name :: proc(element: ^Element, class_name: string, allocator := context.allocator) -> (elements: []^Element, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := Element_Sink_State{ctx = context, allocator = allocator}
	rml_element_get_elements_by_class_name(element, class_name, element_sink, &sink)
	return sink.result, sink.err
}

// Returns every descendant matching the selector. The slice is allocated; the elements are owned by RmlUi.
element_query_selector_all :: proc(element: ^Element, selector: string, allocator := context.allocator) -> (elements: []^Element, err: runtime.Allocator_Error) #optional_allocator_error {
	sink := Element_Sink_State{ctx = context, allocator = allocator}
	rml_element_query_selector_all(element, selector, element_sink, &sink)
	return sink.result, sink.err
}
