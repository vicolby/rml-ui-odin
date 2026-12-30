/*
 * rmlui_c.h - a small, mechanical C API over the RmlUi C++ API.
 *
 * It exists so that languages without C++ interop (Odin) can call RmlUi.
 * The rules every declaration follows:
 *
 * - Every RmlUi class is an opaque pointer type, every function is
 *   `rml_<class>_<method>` and forwards to exactly one C++ call.
 * - Strings are passed in as `rml_string` (pointer + length, not
 *   NUL-terminated). Strings RmlUi owns and keeps (ids, tag names) are
 *   returned as borrowed `rml_string` views. Strings RmlUi computes are handed
 *   to a caller-provided `rml_string_sink`, so the caller decides how to
 *   allocate.
 * - Lists of elements are handed to a caller-provided `rml_element_sink`.
 * - Interfaces an application implements (system, file, render, font engine,
 *   event listener) are tables of function pointers plus a `void* user`
 *   pointer. A NULL entry falls back to RmlUi's default behaviour.
 * - Interface adapters created for RmlUi are owned by this shim and freed by
 *   rml_shutdown(), except event listeners and texture sources, which have an
 *   explicit create/destroy pair.
 *
 * Bound version: RmlUi 6.3.
 */
#ifndef RMLUI_C_H
#define RMLUI_C_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Value types --------------------------------------------------------- */

typedef struct rml_string {
	const char* data;
	ptrdiff_t len;
} rml_string;

typedef struct rml_vector2i {
	int x, y;
} rml_vector2i;

typedef struct rml_vector2f {
	float x, y;
} rml_vector2f;

typedef struct rml_colourb {
	uint8_t r, g, b, a;
} rml_colourb;

typedef struct rml_rectanglei {
	rml_vector2i p0, p1; /* top-left (inclusive) and bottom-right (exclusive) */
} rml_rectanglei;

typedef struct rml_vertex {
	rml_vector2f position;
	rml_colourb colour; /* premultiplied alpha */
	rml_vector2f tex_coord;
} rml_vertex;

typedef struct rml_vertex_span {
	const rml_vertex* data;
	ptrdiff_t len;
} rml_vertex_span;

typedef struct rml_int_span {
	const int* data;
	ptrdiff_t len;
} rml_int_span;

typedef struct rml_byte_span {
	const uint8_t* data;
	ptrdiff_t len;
} rml_byte_span;

typedef struct rml_handle_span {
	const uintptr_t* data;
	ptrdiff_t len;
} rml_handle_span;

typedef struct rml_font_metrics {
	int size;
	float ascent;
	float descent;
	float line_spacing;
	float x_height;
	float underline_position;
	float underline_thickness;
	bool has_ellipsis;
} rml_font_metrics;

typedef struct rml_text_shaping_context {
	rml_string language;
	int text_direction; /* Rml::Style::Direction */
	int font_kerning;   /* Rml::Style::FontKerning */
	float letter_spacing;
} rml_text_shaping_context;

/* ---- Opaque types -------------------------------------------------------- */

typedef struct rml_context rml_context;
typedef struct rml_element rml_element;
typedef struct rml_document rml_document;
typedef struct rml_event rml_event;
typedef struct rml_event_listener rml_event_listener;
typedef struct rml_dictionary rml_dictionary;
typedef struct rml_render_manager rml_render_manager;
typedef struct rml_mesh_list rml_mesh_list;
typedef struct rml_texture_source rml_texture_source;
typedef struct rml_callback_texture rml_callback_texture;

/* Receives a string computed by RmlUi. The string is only valid during the call. */
typedef void (*rml_string_sink)(void* user, rml_string str);
/* Receives a list of elements. The array is only valid during the call. */
typedef void (*rml_element_sink)(void* user, rml_element* const* elements, ptrdiff_t count);

/* ---- Interfaces ---------------------------------------------------------- */

typedef struct rml_system_interface {
	void* user;
	double (*get_elapsed_time)(void* user);
	/* Return the number of substitutions made; write the result through translated (borrowed until return). */
	int (*translate_string)(void* user, rml_string input, rml_string* translated);
	/* Write the joined path through result (borrowed until return). */
	void (*join_path)(void* user, rml_string document_path, rml_string path, rml_string* result);
	bool (*log_message)(void* user, int type, rml_string message);
	void (*set_mouse_cursor)(void* user, rml_string cursor_name);
	void (*set_clipboard_text)(void* user, rml_string text);
	/* Write the clipboard text through text (borrowed until return). */
	void (*get_clipboard_text)(void* user, rml_string* text);
	void (*activate_keyboard)(void* user, rml_vector2f caret_position, float line_height);
	void (*deactivate_keyboard)(void* user);
} rml_system_interface;

typedef struct rml_file_interface {
	void* user;
	/* Return 0 on failure. */
	uintptr_t (*open)(void* user, rml_string path);
	void (*close)(void* user, uintptr_t file);
	size_t (*read)(void* user, void* buffer, size_t size, uintptr_t file);
	/* origin is SEEK_SET, SEEK_CUR or SEEK_END. */
	bool (*seek)(void* user, uintptr_t file, long offset, int origin);
	size_t (*tell)(void* user, uintptr_t file);
	/* Optional. */
	size_t (*length)(void* user, uintptr_t file);
} rml_file_interface;

typedef struct rml_render_interface {
	void* user;
	/* Required. */
	uintptr_t (*compile_geometry)(void* user, rml_vertex_span vertices, rml_int_span indices);
	void (*render_geometry)(void* user, uintptr_t geometry, rml_vector2f translation, uintptr_t texture);
	void (*release_geometry)(void* user, uintptr_t geometry);
	uintptr_t (*load_texture)(void* user, rml_vector2i* texture_dimensions, rml_string source);
	uintptr_t (*generate_texture)(void* user, rml_byte_span source, rml_vector2i source_dimensions);
	void (*release_texture)(void* user, uintptr_t texture);
	void (*enable_scissor_region)(void* user, bool enable);
	void (*set_scissor_region)(void* user, rml_rectanglei region);
	/* Optional. */
	void (*enable_clip_mask)(void* user, bool enable);
	void (*render_to_clip_mask)(void* user, int operation, uintptr_t geometry, rml_vector2f translation);
	/* transform is a column-major 4x4 matrix, or NULL for identity. */
	void (*set_transform)(void* user, const float* transform);
	uintptr_t (*push_layer)(void* user);
	void (*composite_layers)(void* user, uintptr_t source, uintptr_t destination, int blend_mode, rml_handle_span filters);
	void (*pop_layer)(void* user);
	uintptr_t (*save_layer_as_texture)(void* user);
	uintptr_t (*save_layer_as_mask_image)(void* user);
	uintptr_t (*compile_filter)(void* user, rml_string name, const rml_dictionary* parameters);
	void (*release_filter)(void* user, uintptr_t filter);
	uintptr_t (*compile_shader)(void* user, rml_string name, const rml_dictionary* parameters);
	void (*render_shader)(void* user, uintptr_t shader, uintptr_t geometry, rml_vector2f translation, uintptr_t texture);
	void (*release_shader)(void* user, uintptr_t shader);
} rml_render_interface;

typedef struct rml_font_engine_interface {
	void* user;
	void (*initialize)(void* user);
	void (*shutdown)(void* user);
	bool (*load_font_face_file)(void* user, rml_string file_name, int face_index, bool fallback_face, int weight);
	bool (*load_font_face_file_family)(void* user, rml_string file_name, int face_index, rml_string family, int style, int weight,
		bool fallback_face);
	bool (*load_font_face_memory)(void* user, rml_byte_span data, int face_index, rml_string family, int style, int weight, bool fallback_face);
	uintptr_t (*get_font_face_handle)(void* user, rml_string family, int style, int weight, int size);
	void (*get_font_metrics)(void* user, uintptr_t face, rml_font_metrics* metrics);
	int (*get_string_width)(void* user, uintptr_t face, rml_string string, const rml_text_shaping_context* shaping, uint32_t prior_character);
	/* Append meshes with rml_mesh_list_add(); return the string width in pixels. */
	int (*generate_string)(void* user, rml_render_manager* render_manager, uintptr_t face, uintptr_t effects, rml_string string,
		rml_vector2f position, rml_colourb colour, float opacity, const rml_text_shaping_context* shaping, rml_mesh_list* mesh_list);
	int (*get_version)(void* user, uintptr_t face);
	void (*release_font_resources)(void* user);
} rml_font_engine_interface;

/* ---- Core ---------------------------------------------------------------- */

/* Install interfaces before rml_initialise(). The table is copied; `user` must outlive rml_shutdown(). NULL restores the default. */
void rml_set_system_interface(const rml_system_interface* iface);
void rml_set_file_interface(const rml_file_interface* iface);
void rml_set_font_engine_interface(const rml_font_engine_interface* iface);
/* The default render interface for contexts created without one. */
void rml_set_render_interface(const rml_render_interface* iface);

bool rml_initialise(void);
/* Shuts RmlUi down and frees every interface adapter this shim created. */
void rml_shutdown(void);
void rml_get_version(rml_string_sink sink, void* user);
/* Whether the RmlUi build includes the FreeType font engine. */
bool rml_has_freetype_font_engine(void);
void rml_log_message(int type, rml_string message);

/* render_iface may be NULL to use the one from rml_set_render_interface(). */
rml_context* rml_create_context(rml_string name, rml_vector2i dimensions, const rml_render_interface* render_iface);
bool rml_remove_context(rml_string name);
rml_context* rml_get_context(rml_string name);
rml_context* rml_get_context_by_index(int index);
int rml_get_num_contexts(void);

bool rml_load_font_face(rml_string file_path, bool fallback_face, int weight, int face_index);
bool rml_load_font_face_family(rml_string file_path, rml_string family, int style, int weight, bool fallback_face, int face_index);
/* data must stay valid for as long as the font is in use. */
bool rml_load_font_face_memory(rml_byte_span data, rml_string family, int style, int weight, bool fallback_face, int face_index);

/* Returns the event id. */
int rml_register_event_type(rml_string type, bool interruptible, bool bubbles, int default_action_phase);
void rml_release_textures(void);
bool rml_release_texture(rml_string source);
void rml_release_compiled_geometry(void);
void rml_release_font_resources(void);

/* ---- Context ------------------------------------------------------------- */

rml_string rml_context_get_name(rml_context* ctx);
void rml_context_set_dimensions(rml_context* ctx, rml_vector2i dimensions);
rml_vector2i rml_context_get_dimensions(rml_context* ctx);
void rml_context_set_density_independent_pixel_ratio(rml_context* ctx, float ratio);
float rml_context_get_density_independent_pixel_ratio(rml_context* ctx);
bool rml_context_update(rml_context* ctx);
bool rml_context_render(rml_context* ctx);
rml_document* rml_context_create_document(rml_context* ctx, rml_string instancer_name);
rml_document* rml_context_load_document(rml_context* ctx, rml_string document_path);
rml_document* rml_context_load_document_from_memory(rml_context* ctx, rml_string document_rml, rml_string source_url);
void rml_context_unload_document(rml_context* ctx, rml_document* document);
void rml_context_unload_all_documents(rml_context* ctx);
void rml_context_enable_mouse_cursor(rml_context* ctx, bool enable);
void rml_context_activate_theme(rml_context* ctx, rml_string theme_name, bool activate);
bool rml_context_is_theme_active(rml_context* ctx, rml_string theme_name);
rml_document* rml_context_get_document(rml_context* ctx, rml_string id);
rml_document* rml_context_get_document_by_index(rml_context* ctx, int index);
int rml_context_get_num_documents(rml_context* ctx);
rml_element* rml_context_get_hover_element(rml_context* ctx);
rml_element* rml_context_get_focus_element(rml_context* ctx);
rml_element* rml_context_get_root_element(rml_context* ctx);
rml_element* rml_context_get_element_at_point(rml_context* ctx, rml_vector2f point);
void rml_context_pull_document_to_front(rml_context* ctx, rml_document* document);
void rml_context_push_document_to_back(rml_context* ctx, rml_document* document);
void rml_context_unfocus_document(rml_context* ctx, rml_document* document);
void rml_context_add_event_listener(rml_context* ctx, rml_string event, rml_event_listener* listener, bool in_capture_phase);
void rml_context_remove_event_listener(rml_context* ctx, rml_string event, rml_event_listener* listener, bool in_capture_phase);
bool rml_context_process_key_down(rml_context* ctx, int key_identifier, int key_modifier_state);
bool rml_context_process_key_up(rml_context* ctx, int key_identifier, int key_modifier_state);
bool rml_context_process_text_input_character(rml_context* ctx, uint32_t character);
bool rml_context_process_text_input(rml_context* ctx, rml_string text);
bool rml_context_process_mouse_move(rml_context* ctx, int x, int y, int key_modifier_state);
bool rml_context_process_mouse_button_down(rml_context* ctx, int button_index, int key_modifier_state);
bool rml_context_process_mouse_button_up(rml_context* ctx, int button_index, int key_modifier_state);
bool rml_context_process_mouse_wheel(rml_context* ctx, rml_vector2f wheel_delta, int key_modifier_state);
bool rml_context_process_mouse_leave(rml_context* ctx);
bool rml_context_is_mouse_interacting(rml_context* ctx);
void rml_context_request_next_update(rml_context* ctx, double delay);
double rml_context_get_next_update_delay(rml_context* ctx);

/* ---- Element ------------------------------------------------------------- */

void rml_element_set_class(rml_element* el, rml_string class_name, bool activate);
bool rml_element_is_class_set(rml_element* el, rml_string class_name);
void rml_element_set_class_names(rml_element* el, rml_string class_names);
void rml_element_get_class_names(rml_element* el, rml_string_sink sink, void* user);
void rml_element_get_address(rml_element* el, bool include_pseudo_classes, bool include_parents, rml_string_sink sink, void* user);
bool rml_element_set_property(rml_element* el, rml_string name, rml_string value);
void rml_element_remove_property(rml_element* el, rml_string name);
/* Returns false and does not call sink if the property is unknown. */
bool rml_element_get_property(rml_element* el, rml_string name, rml_string_sink sink, void* user);
bool rml_element_get_local_property(rml_element* el, rml_string name, rml_string_sink sink, void* user);
void rml_element_set_pseudo_class(rml_element* el, rml_string pseudo_class, bool activate);
bool rml_element_is_pseudo_class_set(rml_element* el, rml_string pseudo_class);
void rml_element_set_attribute(rml_element* el, rml_string name, rml_string value);
/* Returns false and does not call sink if the attribute is missing. */
bool rml_element_get_attribute(rml_element* el, rml_string name, rml_string_sink sink, void* user);
bool rml_element_has_attribute(rml_element* el, rml_string name);
void rml_element_remove_attribute(rml_element* el, rml_string name);
int rml_element_get_num_attributes(rml_element* el);
rml_string rml_element_get_tag_name(rml_element* el);
rml_string rml_element_get_id(rml_element* el);
void rml_element_set_id(rml_element* el, rml_string id);
bool rml_element_is_visible(rml_element* el, bool include_ancestors);
float rml_element_get_z_index(rml_element* el);
rml_vector2f rml_element_get_absolute_offset(rml_element* el, int box_area);
rml_vector2f rml_element_get_relative_offset(rml_element* el, int box_area);
float rml_element_get_absolute_left(rml_element* el);
float rml_element_get_absolute_top(rml_element* el);
float rml_element_get_client_left(rml_element* el);
float rml_element_get_client_top(rml_element* el);
float rml_element_get_client_width(rml_element* el);
float rml_element_get_client_height(rml_element* el);
rml_element* rml_element_get_offset_parent(rml_element* el);
float rml_element_get_offset_left(rml_element* el);
float rml_element_get_offset_top(rml_element* el);
float rml_element_get_offset_width(rml_element* el);
float rml_element_get_offset_height(rml_element* el);
float rml_element_get_scroll_left(rml_element* el);
void rml_element_set_scroll_left(rml_element* el, float scroll_left);
float rml_element_get_scroll_top(rml_element* el);
void rml_element_set_scroll_top(rml_element* el, float scroll_top);
float rml_element_get_scroll_width(rml_element* el);
float rml_element_get_scroll_height(rml_element* el);
rml_context* rml_element_get_context(rml_element* el);
rml_document* rml_element_get_owner_document(rml_element* el);
rml_element* rml_element_get_parent_node(rml_element* el);
rml_element* rml_element_closest(rml_element* el, rml_string selectors);
rml_element* rml_element_get_next_sibling(rml_element* el);
rml_element* rml_element_get_previous_sibling(rml_element* el);
rml_element* rml_element_get_first_child(rml_element* el);
rml_element* rml_element_get_last_child(rml_element* el);
rml_element* rml_element_get_child(rml_element* el, int index);
int rml_element_get_num_children(rml_element* el, bool include_non_dom_elements);
bool rml_element_has_child_nodes(rml_element* el);
void rml_element_get_inner_rml(rml_element* el, rml_string_sink sink, void* user);
void rml_element_set_inner_rml(rml_element* el, rml_string rml);
bool rml_element_focus(rml_element* el, bool focus_visible);
void rml_element_blur(rml_element* el);
void rml_element_click(rml_element* el);
void rml_element_add_event_listener(rml_element* el, rml_string event, rml_event_listener* listener, bool in_capture_phase);
void rml_element_remove_event_listener(rml_element* el, rml_string event, rml_event_listener* listener, bool in_capture_phase);
/* Dispatches an event without parameters, as registered (or interruptible and bubbling if unregistered). Returns false if
 * the event was interrupted. */
bool rml_element_dispatch_event(rml_element* el, rml_string type);
/* Dispatches an event without parameters, overriding whether it is interruptible and bubbles. */
bool rml_element_dispatch_event_with_flags(rml_element* el, rml_string type, bool interruptible, bool bubbles);
void rml_element_scroll_into_view(rml_element* el, bool align_with_top);
/* Takes ownership of `child`, which must come from rml_document_create_element() or rml_document_create_text_node(). */
rml_element* rml_element_append_child(rml_element* el, rml_element* child, bool dom_element);
rml_element* rml_element_insert_before(rml_element* el, rml_element* child, rml_element* adjacent_element);
/* Removes and destroys `child`. Returns false if it is not a child of `el`. */
bool rml_element_remove_child(rml_element* el, rml_element* child);
rml_element* rml_element_get_element_by_id(rml_element* el, rml_string id);
void rml_element_get_elements_by_tag_name(rml_element* el, rml_string tag, rml_element_sink sink, void* user);
void rml_element_get_elements_by_class_name(rml_element* el, rml_string class_name, rml_element_sink sink, void* user);
rml_element* rml_element_query_selector(rml_element* el, rml_string selector);
void rml_element_query_selector_all(rml_element* el, rml_string selector, rml_element_sink sink, void* user);
bool rml_element_matches(rml_element* el, rml_string selector);
bool rml_element_contains(rml_element* el, rml_element* other);
/* Destroys an element created by rml_document_create_element() that was never attached. */
void rml_element_release(rml_element* el);
/* Returns NULL if the element is not a document. */
rml_document* rml_element_as_document(rml_element* el);

/* ---- Document ------------------------------------------------------------ */

rml_element* rml_document_as_element(rml_document* doc);
rml_context* rml_document_get_context(rml_document* doc);
void rml_document_set_title(rml_document* doc, rml_string title);
rml_string rml_document_get_title(rml_document* doc);
rml_string rml_document_get_source_url(rml_document* doc);
void rml_document_reload_style_sheet(rml_document* doc);
void rml_document_pull_to_front(rml_document* doc);
void rml_document_push_to_back(rml_document* doc);
void rml_document_show(rml_document* doc, int modal_flag, int focus_flag, int scroll_flag);
void rml_document_hide(rml_document* doc);
void rml_document_close(rml_document* doc);
/* The caller owns the result until it is passed to rml_element_append_child()/insert_before() or rml_element_release(). */
rml_element* rml_document_create_element(rml_document* doc, rml_string name);
rml_element* rml_document_create_text_node(rml_document* doc, rml_string text);
bool rml_document_is_modal(rml_document* doc);

/* ---- Event --------------------------------------------------------------- */

typedef struct rml_event_listener_callbacks {
	void* user;
	void (*process_event)(void* user, rml_event* event);
	/* Optional. */
	void (*on_attach)(void* user, rml_element* element);
	void (*on_detach)(void* user, rml_element* element);
} rml_event_listener_callbacks;

/* A listener remembers what it was added to through the functions below, so destroying it detaches it from every element
 * and context it is still attached to (calling on_detach for each when destruction starts outside callbacks). Destruction
 * from a callback stops further callbacks immediately, and native detachment finishes before the enclosing RmlUi call
 * returns. Elements that are destroyed detach it themselves. */
rml_event_listener* rml_event_listener_create(const rml_event_listener_callbacks* callbacks);
void rml_event_listener_destroy(rml_event_listener* listener);

rml_string rml_event_get_type(rml_event* ev);
int rml_event_get_id(rml_event* ev);
int rml_event_get_phase(rml_event* ev);
rml_element* rml_event_get_current_element(rml_event* ev);
rml_element* rml_event_get_target_element(rml_event* ev);
void rml_event_stop_propagation(rml_event* ev);
void rml_event_stop_immediate_propagation(rml_event* ev);
bool rml_event_is_interruptible(rml_event* ev);
bool rml_event_is_propagating(rml_event* ev);
bool rml_event_is_immediate_propagating(rml_event* ev);
rml_vector2f rml_event_get_unprojected_mouse_screen_pos(rml_event* ev);
bool rml_event_has_parameter(rml_event* ev, rml_string key);
/* Return default_value if the parameter is missing. */
int rml_event_get_parameter_int(rml_event* ev, rml_string key, int default_value);
float rml_event_get_parameter_float(rml_event* ev, rml_string key, float default_value);
bool rml_event_get_parameter_bool(rml_event* ev, rml_string key, bool default_value);
/* Returns false and does not call sink if the parameter is missing. */
bool rml_event_get_parameter_string(rml_event* ev, rml_string key, rml_string_sink sink, void* user);

/* ---- Dictionary (filter and shader parameters) --------------------------- */

bool rml_dictionary_has(const rml_dictionary* dict, rml_string key);
int rml_dictionary_get_int(const rml_dictionary* dict, rml_string key, int default_value);
float rml_dictionary_get_float(const rml_dictionary* dict, rml_string key, float default_value);
bool rml_dictionary_get_bool(const rml_dictionary* dict, rml_string key, bool default_value);
rml_vector2f rml_dictionary_get_vector2f(const rml_dictionary* dict, rml_string key, rml_vector2f default_value);
/* Colours are returned premultiplied. */
rml_colourb rml_dictionary_get_colourb(const rml_dictionary* dict, rml_string key, rml_colourb default_value);
bool rml_dictionary_get_string(const rml_dictionary* dict, rml_string key, rml_string_sink sink, void* user);

/* ---- Font engine helpers ------------------------------------------------- */

/* Called whenever RmlUi needs the texture; call rml_callback_texture_generate() exactly once and return true on success. */
typedef bool (*rml_texture_callback)(void* user, rml_callback_texture* texture);

/* A texture generated on demand, for example a glyph atlas. */
rml_texture_source* rml_texture_source_create(rml_texture_callback callback, void* user);
/* Releases the textures generated so far; they are generated again when next used. A font engine must call this (or
 * destroy the source) from its shutdown callback at the latest, because RmlUi requires every render resource to be
 * released before Rml::Shutdown() returns. */
void rml_texture_source_release_textures(rml_texture_source* source, rml_render_manager* render_manager, rml_mesh_list* meshes);
/* Destroy only once no geometry uses the texture, for example from the font engine's shutdown callback. */
void rml_texture_source_destroy(rml_texture_source* source);
/* `source` is RGBA8, premultiplied, rows top to bottom. */
bool rml_callback_texture_generate(rml_callback_texture* texture, rml_byte_span source, rml_vector2i dimensions);

/* Appends a mesh. `texture` may be NULL for untextured geometry. */
void rml_mesh_list_add(rml_mesh_list* list, rml_render_manager* render_manager, rml_texture_source* texture, rml_vertex_span vertices,
	rml_int_span indices);

#ifdef __cplusplus
}
#endif

#endif
