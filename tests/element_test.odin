package tests

import "core:testing"

import "../backends/headless"
import rml "../rmlui"

DOM_DOCUMENT :: `
<rml>
<head>
	<title>DOM</title>
	<style>
		body { display: block; font-family: test; font-size: 20px; }
		div { display: block; }
		.wide { width: 120px; }
		#box { width: 50px; height: 30px; padding: 5px; margin-left: 7px; }
	</style>
</head>
<body>
	<div id="box" class="a b" data-kind="sample">first</div>
	<div id="list">
		<p class="item">one</p>
		<p class="item">two</p>
		<p class="item special">three</p>
	</div>
	<span id="text">abcd</span>
</body>
</rml>
`

@(test)
test_element_identity_and_tree :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, DOM_DOCUMENT)
	if document == nil {
		return
	}
	body := rml.document_as_element(document)
	testing.expect_value(t, rml.element_as_document(body), document)
	testing.expect_value(t, rml.element_get_tag_name(body), "body")

	box := by_id(document, "box")
	if !testing.expect(t, box != nil) {
		return
	}
	testing.expect_value(t, rml.element_get_id(box), "box")
	testing.expect_value(t, rml.element_get_tag_name(box), "div")
	testing.expect(t, rml.element_as_document(box) == nil)
	testing.expect_value(t, rml.element_get_owner_document(box), document)
	testing.expect_value(t, rml.element_get_context(box), f.ctx)
	testing.expect_value(t, rml.element_get_parent_node(box), body)
	testing.expect_value(t, rml.element_get_first_child(body), box)
	testing.expect_value(t, rml.element_get_num_children(body), 3)
	testing.expect_value(t, rml.element_get_child(body, 1), by_id(document, "list"))
	testing.expect_value(t, rml.element_get_next_sibling(box), by_id(document, "list"))
	testing.expect_value(t, rml.element_get_previous_sibling(by_id(document, "list")), box)
	testing.expect_value(t, rml.element_get_last_child(body), by_id(document, "text"))
	testing.expect(t, rml.element_has_child_nodes(box))
	testing.expect(t, rml.element_contains(body, box))
	testing.expect(t, !rml.element_contains(box, body))

	address := rml.element_get_address(box, allocator = context.temp_allocator)
	testing.expect_value(t, address, "div#box.a.b < body < #root#test")

	rml.element_set_id(box, "renamed")
	testing.expect_value(t, rml.element_get_id(box), "renamed")
	testing.expect(t, by_id(document, "box") == nil)
}

@(test)
test_element_classes_attributes_and_properties :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, DOM_DOCUMENT)
	if document == nil {
		return
	}
	box := by_id(document, "box")

	testing.expect(t, rml.element_is_class_set(box, "a"))
	rml.element_set_class(box, "a", false)
	rml.element_set_class(box, "c", true)
	names := rml.element_get_class_names(box, context.temp_allocator)
	testing.expect_value(t, names, "b c")
	rml.element_set_class_names(box, "wide")
	testing.expect(t, rml.element_is_class_set(box, "wide"))
	testing.expect(t, !rml.element_is_class_set(box, "b"))

	value, ok, err := rml.element_get_attribute(box, "data-kind", context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, value, "sample")
	_, ok, _ = rml.element_get_attribute(box, "missing", context.temp_allocator)
	testing.expect(t, !ok)
	rml.element_set_attribute(box, "data-extra", "42")
	testing.expect(t, rml.element_has_attribute(box, "data-extra"))
	testing.expect_value(t, rml.element_get_num_attributes(box), 4) // id, class, data-kind, data-extra
	rml.element_remove_attribute(box, "data-extra")
	testing.expect(t, !rml.element_has_attribute(box, "data-extra"))

	testing.expect(t, rml.element_set_property(box, "height", "40px"))
	testing.expect(t, !rml.element_set_property(box, "height", "not a length"))
	height, found, _ := rml.element_get_property(box, "height", context.temp_allocator)
	testing.expect(t, found)
	testing.expect_value(t, height, "40px")
	local, local_found, _ := rml.element_get_local_property(box, "height", context.temp_allocator)
	testing.expect(t, local_found)
	testing.expect_value(t, local, "40px")
	rml.element_remove_property(box, "height")
	height, found, _ = rml.element_get_property(box, "height", context.temp_allocator)
	testing.expect_value(t, height, "30px")
	_, found, _ = rml.element_get_property(box, "no-such-property", context.temp_allocator)
	testing.expect(t, !found)

	rml.element_set_pseudo_class(box, "checked", true)
	testing.expect(t, rml.element_is_pseudo_class_set(box, "checked"))
}

@(test)
test_element_layout :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, DOM_DOCUMENT)
	if document == nil {
		return
	}
	box := by_id(document, "box")
	testing.expect_value(t, rml.element_get_client_width(box), 60) // width + padding
	testing.expect_value(t, rml.element_get_client_height(box), 40)
	testing.expect_value(t, rml.element_get_offset_width(box), 60)
	testing.expect_value(t, rml.element_get_offset_left(box), 7)
	testing.expect_value(t, rml.element_get_absolute_left(box), 7)
	testing.expect_value(t, rml.element_get_absolute_offset(box, .Content), rml.Vector2f{12, 5})
	testing.expect_value(t, rml.element_get_absolute_offset(box, .Border), rml.Vector2f{7, 0})
	testing.expect(t, rml.element_is_visible(box, true))
	testing.expect_value(t, rml.context_get_element_at_point(f.ctx, {20, 10}), box)

	// The box font advances every character by the same amount, so text width is exact.
	text := by_id(document, "text")
	testing.expect_value(t, rml.element_get_offset_width(text), f32(4 * headless.advance(20)))
}

@(test)
test_element_queries :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, DOM_DOCUMENT)
	if document == nil {
		return
	}
	body := rml.document_as_element(document)

	items := rml.element_query_selector_all(body, "#list .item")
	defer delete(items)
	testing.expect_value(t, len(items), 3)

	by_class := rml.element_get_elements_by_class_name(body, "special")
	defer delete(by_class)
	testing.expect_value(t, len(by_class), 1)
	if len(items) == 3 && len(by_class) == 1 {
		testing.expect_value(t, by_class[0], items[2])
	}

	by_tag := rml.element_get_elements_by_tag_name(body, "p", context.temp_allocator)
	testing.expect_value(t, len(by_tag), 3)

	none := rml.element_query_selector_all(body, ".nothing", context.temp_allocator)
	testing.expect_value(t, len(none), 0)

	first := rml.element_query_selector(body, "p.item")
	testing.expect(t, first != nil && rml.element_matches(first, ".item:first-child"))
	testing.expect(t, rml.element_query_selector(body, "table") == nil)
	testing.expect_value(t, rml.element_closest(first, "div"), by_id(document, "list"))
}

@(test)
test_element_mutation :: proc(t: ^testing.T) {
	f: Fixture
	defer fixture_destroy(&f)
	if !fixture_init(&f, t) {
		return
	}
	document := fixture_load(&f, DOM_DOCUMENT)
	if document == nil {
		return
	}
	list := by_id(document, "list")

	inner := rml.element_get_inner_rml(by_id(document, "box"), context.temp_allocator)
	testing.expect_value(t, inner, "first")

	rml.element_set_inner_rml(list, `<p id="only">replaced</p>`)
	testing.expect_value(t, rml.element_get_num_children(list), 1)
	testing.expect(t, by_id(document, "only") != nil)

	created := rml.document_create_element(document, "p")
	rml.element_set_id(created, "created")
	rml.element_append_child(created, rml.document_create_text_node(document, "new text"))
	testing.expect_value(t, rml.element_append_child(list, created), created)
	testing.expect_value(t, rml.element_get_num_children(list), 2)
	testing.expect_value(t, rml.element_get_last_child(list), created)

	before := rml.document_create_element(document, "p")
	rml.element_insert_before(list, before, by_id(document, "only"))
	testing.expect_value(t, rml.element_get_first_child(list), before)

	testing.expect(t, rml.element_remove_child(list, created))
	testing.expect(t, by_id(document, "created") == nil)
	testing.expect(t, !rml.element_remove_child(list, rml.document_as_element(document)))

	// An element that is never attached is released explicitly.
	orphan := rml.document_create_element(document, "div")
	rml.element_release(orphan)

	text, err := rml.element_get_inner_rml(list, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, text, `<p /><p id="only">replaced</p>`)
}
