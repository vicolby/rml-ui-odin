package rmlui

// Every foreign declaration of the package, in the order of shim/rmlui_c.h. Each one maps
// to exactly one rml_* function of the C shim. Odin `string` and slices are passed as the
// shim's {pointer, length} structs, and [N]T vectors as its plain C structs.

import "core:c"

// Set with -define:RMLUI_FREETYPE=true when the library was built with FREETYPE=1.
RMLUI_FREETYPE :: #config(RMLUI_FREETYPE, false)

// The RmlUi release these bindings were written against.
RMLUI_VERSION :: "6.3"

when ODIN_OS == .Darwin {
	when RMLUI_FREETYPE {
		foreign import lib {"lib/librmlui_odin.a", "system:c++", "system:freetype"}
	} else {
		foreign import lib {"lib/librmlui_odin.a", "system:c++"}
	}
} else when ODIN_OS == .Linux {
	when RMLUI_FREETYPE {
		foreign import lib {"lib/librmlui_odin.a", "system:stdc++", "system:m", "system:freetype"}
	} else {
		foreign import lib {"lib/librmlui_odin.a", "system:stdc++", "system:m"}
	}
} else {
	#panic("rmlui: the Makefile builds the library for macOS and Linux only")
}

@(default_calling_convention = "c", link_prefix = "rml_")
foreign lib {
	// ---- Core ----

	// Initialises RmlUi. Install interfaces first. Returns false on failure, which is logged through the system interface.
	initialise :: proc() -> bool ---

	// Whether the library was built with RmlUi's FreeType font engine.
	has_freetype_font_engine :: proc() -> bool ---
	log_message :: proc(type: Log_Type, message: string) ---

	get_context :: proc(name: string) -> ^Context ---
	get_context_by_index :: proc(index: c.int) -> ^Context ---
	get_num_contexts :: proc() -> c.int ---
	remove_context :: proc(name: string) -> bool ---

	// Loads a font face through the font engine. face_index selects a face in a collection.
	load_font_face :: proc(file_path: string, fallback_face := false, weight := Font_Weight.Auto, face_index: c.int = 0) -> bool ---
	// Loads a font face under an explicit family name, style and weight.
	load_font_face_family :: proc(file_path: string, family: string, style: Font_Style, weight := Font_Weight.Auto, fallback_face := false, face_index: c.int = 0) -> bool ---
	// Loads a font face from memory. data must stay valid for as long as the font is in use.
	load_font_face_memory :: proc(data: []u8, family: string, style: Font_Style, weight := Font_Weight.Auto, fallback_face := false, face_index: c.int = 0) -> bool ---

	// Registers a custom event type, or changes the specification of an existing one. Returns its id.
	register_event_type :: proc(type: string, interruptible: bool, bubbles: bool, default_action_phase := Default_Action_Phase.None) -> c.int ---

	release_textures :: proc() ---
	release_texture :: proc(source: string) -> bool ---
	release_compiled_geometry :: proc() ---
	release_font_resources :: proc() ---

	// ---- Context ----

	// The name is owned by the context.
	context_get_name :: proc(ctx: ^Context) -> string ---
	context_set_dimensions :: proc(ctx: ^Context, dimensions: Vector2i) ---
	context_get_dimensions :: proc(ctx: ^Context) -> Vector2i ---
	context_set_density_independent_pixel_ratio :: proc(ctx: ^Context, ratio: f32) ---
	context_get_density_independent_pixel_ratio :: proc(ctx: ^Context) -> f32 ---

	// Updates layout, animations and events. Call once per frame before context_render.
	context_update :: proc(ctx: ^Context) -> bool ---
	// Renders the context through its render interface.
	context_render :: proc(ctx: ^Context) -> bool ---

	// Creates an empty document. Pass "" for the default "body" instancer.
	context_create_document :: proc(ctx: ^Context, instancer_name: string = "") -> ^Document ---
	// Loads a document through the file interface. Returns nil on failure; errors go to the system interface log.
	context_load_document :: proc(ctx: ^Context, document_path: string) -> ^Document ---
	// Loads a document from RML text. source_url is used to resolve relative paths; "" for none.
	context_load_document_from_memory :: proc(ctx: ^Context, document_rml: string, source_url: string = "") -> ^Document ---
	// Unloads a document. It is destroyed at the next context_update.
	context_unload_document :: proc(ctx: ^Context, document: ^Document) ---
	context_unload_all_documents :: proc(ctx: ^Context) ---

	context_enable_mouse_cursor :: proc(ctx: ^Context, enable: bool) ---
	context_activate_theme :: proc(ctx: ^Context, theme_name: string, activate: bool) ---
	context_is_theme_active :: proc(ctx: ^Context, theme_name: string) -> bool ---

	context_get_document :: proc(ctx: ^Context, id: string) -> ^Document ---
	context_get_document_by_index :: proc(ctx: ^Context, index: c.int) -> ^Document ---
	context_get_num_documents :: proc(ctx: ^Context) -> c.int ---
	context_get_hover_element :: proc(ctx: ^Context) -> ^Element ---
	context_get_focus_element :: proc(ctx: ^Context) -> ^Element ---
	context_get_root_element :: proc(ctx: ^Context) -> ^Element ---
	context_get_element_at_point :: proc(ctx: ^Context, point: Vector2f) -> ^Element ---
	context_pull_document_to_front :: proc(ctx: ^Context, document: ^Document) ---
	context_push_document_to_back :: proc(ctx: ^Context, document: ^Document) ---
	context_unfocus_document :: proc(ctx: ^Context, document: ^Document) ---

	// The process procedures return true if the event was not consumed by the UI.
	context_process_key_down :: proc(ctx: ^Context, key: Key_Identifier, modifiers: Key_Modifiers) -> bool ---
	context_process_key_up :: proc(ctx: ^Context, key: Key_Identifier, modifiers: Key_Modifiers) -> bool ---
	context_process_text_input_character :: proc(ctx: ^Context, character: rune) -> bool ---
	context_process_text_input :: proc(ctx: ^Context, text: string) -> bool ---
	context_process_mouse_move :: proc(ctx: ^Context, x, y: c.int, modifiers: Key_Modifiers) -> bool ---
	context_process_mouse_button_down :: proc(ctx: ^Context, button: Mouse_Button, modifiers: Key_Modifiers) -> bool ---
	context_process_mouse_button_up :: proc(ctx: ^Context, button: Mouse_Button, modifiers: Key_Modifiers) -> bool ---
	context_process_mouse_wheel :: proc(ctx: ^Context, wheel_delta: Vector2f, modifiers: Key_Modifiers) -> bool ---
	context_process_mouse_leave :: proc(ctx: ^Context) -> bool ---
	context_is_mouse_interacting :: proc(ctx: ^Context) -> bool ---

	// Asks for an update within delay seconds, for applications that only redraw on demand.
	context_request_next_update :: proc(ctx: ^Context, delay: f64) ---
	// Seconds until the context needs an update; +Inf when idle.
	context_get_next_update_delay :: proc(ctx: ^Context) -> f64 ---

	// ---- Element ----

	element_set_class :: proc(element: ^Element, class_name: string, activate: bool) ---
	element_is_class_set :: proc(element: ^Element, class_name: string) -> bool ---
	// Replaces all classes with a space-separated list.
	element_set_class_names :: proc(element: ^Element, class_names: string) ---

	// Sets a local style property from its RCSS value, for example ("width", "50px"). Returns false if it does not parse.
	element_set_property :: proc(element: ^Element, name: string, value: string) -> bool ---
	element_remove_property :: proc(element: ^Element, name: string) ---

	element_set_pseudo_class :: proc(element: ^Element, pseudo_class: string, activate: bool) ---
	element_is_pseudo_class_set :: proc(element: ^Element, pseudo_class: string) -> bool ---

	element_set_attribute :: proc(element: ^Element, name: string, value: string) ---
	element_has_attribute :: proc(element: ^Element, name: string) -> bool ---
	element_remove_attribute :: proc(element: ^Element, name: string) ---
	element_get_num_attributes :: proc(element: ^Element) -> c.int ---

	// Owned by the element.
	element_get_tag_name :: proc(element: ^Element) -> string ---
	// Owned by the element; valid until the id changes.
	element_get_id :: proc(element: ^Element) -> string ---
	element_set_id :: proc(element: ^Element, id: string) ---

	element_is_visible :: proc(element: ^Element, include_ancestors := false) -> bool ---
	element_get_z_index :: proc(element: ^Element) -> f32 ---

	// Position of a box area relative to the context.
	element_get_absolute_offset :: proc(element: ^Element, area := Box_Area.Content) -> Vector2f ---
	// Position of a box area relative to the offset parent.
	element_get_relative_offset :: proc(element: ^Element, area := Box_Area.Content) -> Vector2f ---
	element_get_absolute_left :: proc(element: ^Element) -> f32 ---
	element_get_absolute_top :: proc(element: ^Element) -> f32 ---
	element_get_client_left :: proc(element: ^Element) -> f32 ---
	element_get_client_top :: proc(element: ^Element) -> f32 ---
	element_get_client_width :: proc(element: ^Element) -> f32 ---
	element_get_client_height :: proc(element: ^Element) -> f32 ---
	element_get_offset_parent :: proc(element: ^Element) -> ^Element ---
	element_get_offset_left :: proc(element: ^Element) -> f32 ---
	element_get_offset_top :: proc(element: ^Element) -> f32 ---
	element_get_offset_width :: proc(element: ^Element) -> f32 ---
	element_get_offset_height :: proc(element: ^Element) -> f32 ---
	element_get_scroll_left :: proc(element: ^Element) -> f32 ---
	element_set_scroll_left :: proc(element: ^Element, scroll_left: f32) ---
	element_get_scroll_top :: proc(element: ^Element) -> f32 ---
	element_set_scroll_top :: proc(element: ^Element, scroll_top: f32) ---
	element_get_scroll_width :: proc(element: ^Element) -> f32 ---
	element_get_scroll_height :: proc(element: ^Element) -> f32 ---

	element_get_context :: proc(element: ^Element) -> ^Context ---
	element_get_owner_document :: proc(element: ^Element) -> ^Document ---
	element_get_parent_node :: proc(element: ^Element) -> ^Element ---
	// The nearest ancestor (or the element itself) matching the selectors.
	element_closest :: proc(element: ^Element, selectors: string) -> ^Element ---
	element_get_next_sibling :: proc(element: ^Element) -> ^Element ---
	element_get_previous_sibling :: proc(element: ^Element) -> ^Element ---
	element_get_first_child :: proc(element: ^Element) -> ^Element ---
	element_get_last_child :: proc(element: ^Element) -> ^Element ---
	element_get_child :: proc(element: ^Element, index: c.int) -> ^Element ---
	element_get_num_children :: proc(element: ^Element, include_non_dom_elements := false) -> c.int ---
	element_has_child_nodes :: proc(element: ^Element) -> bool ---

	// Replaces the element's children with parsed RML.
	element_set_inner_rml :: proc(element: ^Element, rml: string) ---

	element_focus :: proc(element: ^Element, focus_visible := false) -> bool ---
	element_blur :: proc(element: ^Element) ---
	// Simulates a mouse click, dispatching the click event.
	element_click :: proc(element: ^Element) ---
	// Dispatches an event without parameters, as registered with register_event_type (unregistered
	// types are interruptible and bubble). Returns false if a listener interrupted it.
	element_dispatch_event :: proc(element: ^Element, type: string) -> bool ---
	// Dispatches an event without parameters, overriding whether it is interruptible and bubbles.
	element_dispatch_event_with_flags :: proc(element: ^Element, type: string, interruptible, bubbles: bool) -> bool ---
	element_scroll_into_view :: proc(element: ^Element, align_with_top := true) ---

	// Takes ownership of child, which must come from document_create_element or document_create_text_node.
	// Returns the child.
	element_append_child :: proc(element: ^Element, child: ^Element, dom_element := true) -> ^Element ---
	// Takes ownership of child and inserts it before adjacent_element (or appends it when that is nil).
	element_insert_before :: proc(element: ^Element, child: ^Element, adjacent_element: ^Element) -> ^Element ---
	// Removes and destroys child. Returns false if it is not a child of element.
	element_remove_child :: proc(element: ^Element, child: ^Element) -> bool ---
	// Destroys an element from document_create_element that was never attached.
	element_release :: proc(element: ^Element) ---

	element_get_element_by_id :: proc(element: ^Element, id: string) -> ^Element ---
	element_query_selector :: proc(element: ^Element, selector: string) -> ^Element ---
	element_matches :: proc(element: ^Element, selector: string) -> bool ---
	element_contains :: proc(element: ^Element, other: ^Element) -> bool ---

	// Returns nil if the element is not a document.
	element_as_document :: proc(element: ^Element) -> ^Document ---

	// ---- Document ----

	// A document is an element; use this to call element_* procedures on it.
	document_as_element :: proc(document: ^Document) -> ^Element ---
	document_get_context :: proc(document: ^Document) -> ^Context ---
	document_set_title :: proc(document: ^Document, title: string) ---
	// Owned by the document.
	document_get_title :: proc(document: ^Document) -> string ---
	// Owned by the document.
	document_get_source_url :: proc(document: ^Document) -> string ---
	document_reload_style_sheet :: proc(document: ^Document) ---
	document_pull_to_front :: proc(document: ^Document) ---
	document_push_to_back :: proc(document: ^Document) ---
	// Documents load hidden; show them to make them visible.
	document_show :: proc(document: ^Document, modal := Modal_Flag.None, focus := Focus_Flag.Auto, scroll := Scroll_Flag.Auto) ---
	document_hide :: proc(document: ^Document) ---
	// Hides and unloads the document. It is destroyed at the next context_update.
	document_close :: proc(document: ^Document) ---
	// Creates an element owned by the caller until it is passed to element_append_child,
	// element_insert_before or element_release.
	document_create_element :: proc(document: ^Document, name: string) -> ^Element ---
	// Creates a text element, with the same ownership rules as document_create_element.
	document_create_text_node :: proc(document: ^Document, text: string) -> ^Element ---
	document_is_modal :: proc(document: ^Document) -> bool ---

	// ---- Event ----

	// The event type, for example "click". Owned by the event.
	event_get_type :: proc(event: ^Event) -> string ---
	event_get_id :: proc(event: ^Event) -> c.int ---
	event_get_phase :: proc(event: ^Event) -> Event_Phase ---
	// The element whose listener is being called.
	event_get_current_element :: proc(event: ^Event) -> ^Element ---
	// The element the event was dispatched to.
	event_get_target_element :: proc(event: ^Event) -> ^Element ---
	event_stop_propagation :: proc(event: ^Event) ---
	event_stop_immediate_propagation :: proc(event: ^Event) ---
	event_is_interruptible :: proc(event: ^Event) -> bool ---
	event_is_propagating :: proc(event: ^Event) -> bool ---
	event_is_immediate_propagating :: proc(event: ^Event) -> bool ---
	event_get_unprojected_mouse_screen_pos :: proc(event: ^Event) -> Vector2f ---
	event_has_parameter :: proc(event: ^Event, key: string) -> bool ---
	// Parameters such as "mouse_x", "button" or "key_identifier". Return default_value if missing.
	event_get_parameter_int :: proc(event: ^Event, key: string, default_value: c.int = 0) -> c.int ---
	event_get_parameter_float :: proc(event: ^Event, key: string, default_value: f32 = 0) -> f32 ---
	event_get_parameter_bool :: proc(event: ^Event, key: string, default_value := false) -> bool ---

	// ---- Dictionary ----

	dictionary_has :: proc(dict: ^Dictionary, key: string) -> bool ---
	// Return default_value if the key is missing.
	dictionary_get_int :: proc(dict: ^Dictionary, key: string, default_value: c.int = 0) -> c.int ---
	dictionary_get_float :: proc(dict: ^Dictionary, key: string, default_value: f32 = 0) -> f32 ---
	dictionary_get_bool :: proc(dict: ^Dictionary, key: string, default_value := false) -> bool ---
	dictionary_get_vector2f :: proc(dict: ^Dictionary, key: string, default_value := Vector2f{}) -> Vector2f ---
	// Colours are returned premultiplied.
	dictionary_get_colourb :: proc(dict: ^Dictionary, key: string, default_value := Colourb{}) -> Colourb ---

	// ---- Font engine helpers ----

	// Submits the pixels of a callback texture: RGBA8, premultiplied alpha, rows top to bottom.
	callback_texture_generate :: proc(texture: ^Callback_Texture, source: []u8, dimensions: Vector2i) -> bool ---
}

// Declarations wrapped by procedures in the other files of the package.
@(default_calling_convention = "c", private)
foreign lib {
	rml_set_system_interface :: proc(iface: ^C_System_Interface) ---
	rml_set_file_interface :: proc(iface: ^C_File_Interface) ---
	rml_set_font_engine_interface :: proc(iface: ^C_Font_Engine_Interface) ---
	rml_set_render_interface :: proc(iface: ^C_Render_Interface) ---
	rml_shutdown :: proc() ---
	rml_get_version :: proc(sink: String_Sink, user: rawptr) ---
	rml_create_context :: proc(name: string, dimensions: Vector2i, render_iface: ^C_Render_Interface) -> ^Context ---

	rml_element_get_class_names :: proc(element: ^Element, sink: String_Sink, user: rawptr) ---
	rml_element_get_address :: proc(element: ^Element, include_pseudo_classes, include_parents: bool, sink: String_Sink, user: rawptr) ---
	rml_element_get_property :: proc(element: ^Element, name: string, sink: String_Sink, user: rawptr) -> bool ---
	rml_element_get_local_property :: proc(element: ^Element, name: string, sink: String_Sink, user: rawptr) -> bool ---
	rml_element_get_attribute :: proc(element: ^Element, name: string, sink: String_Sink, user: rawptr) -> bool ---
	rml_element_get_inner_rml :: proc(element: ^Element, sink: String_Sink, user: rawptr) ---
	rml_element_get_elements_by_tag_name :: proc(element: ^Element, tag: string, sink: Element_Sink, user: rawptr) ---
	rml_element_get_elements_by_class_name :: proc(element: ^Element, class_name: string, sink: Element_Sink, user: rawptr) ---
	rml_element_query_selector_all :: proc(element: ^Element, selector: string, sink: Element_Sink, user: rawptr) ---

	rml_event_listener_create :: proc(callbacks: ^C_Event_Listener_Callbacks) -> ^C_Event_Listener ---
	rml_event_listener_destroy :: proc(listener: ^C_Event_Listener) ---
	rml_element_add_event_listener :: proc(element: ^Element, event: string, listener: ^C_Event_Listener, in_capture_phase: bool) ---
	rml_element_remove_event_listener :: proc(element: ^Element, event: string, listener: ^C_Event_Listener, in_capture_phase: bool) ---
	rml_context_add_event_listener :: proc(ctx: ^Context, event: string, listener: ^C_Event_Listener, in_capture_phase: bool) ---
	rml_context_remove_event_listener :: proc(ctx: ^Context, event: string, listener: ^C_Event_Listener, in_capture_phase: bool) ---
	rml_event_get_parameter_string :: proc(event: ^Event, key: string, sink: String_Sink, user: rawptr) -> bool ---

	rml_dictionary_get_string :: proc(dict: ^Dictionary, key: string, sink: String_Sink, user: rawptr) -> bool ---

	rml_texture_source_create :: proc(callback: proc "c" (user: rawptr, texture: ^Callback_Texture) -> bool, user: rawptr) -> ^C_Texture_Source ---
	rml_texture_source_release_textures :: proc(source: ^C_Texture_Source, render_manager: ^Render_Manager, meshes: ^Mesh_List) ---
	rml_texture_source_destroy :: proc(source: ^C_Texture_Source) ---
	rml_mesh_list_add :: proc(list: ^Mesh_List, render_manager: ^Render_Manager, source: ^C_Texture_Source, vertices: []Vertex, indices: []c.int) ---
}
