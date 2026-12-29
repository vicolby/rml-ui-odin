package rmlui

import "core:c"

// Opaque handles to RmlUi objects. RmlUi owns all of them; never free one yourself.
Context :: struct {}
Element :: struct {}
Document :: struct {} // An Rml::ElementDocument. Use document_as_element to call element procedures on it.
Event :: struct {}
Dictionary :: struct {} // Parameters of a filter or shader, see the dictionary_* procedures.
Render_Manager :: struct {}
Mesh_List :: struct {}
Callback_Texture :: struct {}

// Handles an application chooses for the resources its interfaces create.
File_Handle :: distinct uintptr
Texture_Handle :: distinct uintptr
Compiled_Geometry_Handle :: distinct uintptr
Compiled_Filter_Handle :: distinct uintptr
Compiled_Shader_Handle :: distinct uintptr
Layer_Handle :: distinct uintptr
Font_Face_Handle :: distinct uintptr
Font_Effects_Handle :: distinct uintptr

Vector2i :: [2]c.int
Vector2f :: [2]f32

// A colour with premultiplied alpha, as RmlUi hands it to render interfaces.
Colourb :: [4]u8

// An integer rectangle: p0 is the top-left corner (inclusive), p1 the bottom-right corner (exclusive).
Rectanglei :: struct {
	p0, p1: Vector2i,
}

// The element that makes up all geometry sent to a render interface.
Vertex :: struct {
	position:  Vector2f,
	colour:    Colourb,
	tex_coord: Vector2f,
}

#assert(size_of(Vertex) == 20)

// A column-major 4x4 matrix, the layout RmlUi passes to set_transform.
Matrix4f :: matrix[4, 4]f32

Log_Type :: enum c.int {
	Always  = 0,
	Error   = 1,
	Assert  = 2,
	Warning = 3,
	Info    = 4,
	Debug   = 5,
}

Box_Area :: enum c.int {
	Margin,
	Border,
	Padding,
	Content,
	Auto,
}

Font_Style :: enum c.int {
	Normal,
	Italic,
}

// Any value in [1, 1000] is a valid weight, for example Font_Weight(600).
Font_Weight :: enum c.int {
	Auto   = 0,
	Normal = 400,
	Bold   = 700,
}

Text_Direction :: enum c.int {
	Auto,
	Ltr,
	Rtl,
}

Font_Kerning :: enum c.int {
	Auto,
	Normal,
	None,
}

// Metrics of a font face, returned by a font engine. Sizes are in pixels.
Font_Metrics :: struct {
	size:                c.int,
	ascent:              f32, // Distance above the baseline, positive up.
	descent:             f32, // Distance below the baseline, positive down.
	line_spacing:        f32,
	x_height:            f32,
	underline_position:  f32, // Relative to the baseline, positive down.
	underline_thickness: f32,
	has_ellipsis:        bool,
}

// Properties of the element whose text is being shaped.
Text_Shaping_Context :: struct {
	language:       string,
	text_direction: Text_Direction,
	font_kerning:   Font_Kerning,
	letter_spacing: f32, // In pixels.
}

Event_Phase :: enum c.int {
	None    = 0,
	Capture = 1,
	Target  = 2,
	Bubble  = 4,
}

Default_Action_Phase :: enum c.int {
	None              = 0,
	Target            = 2,
	Target_And_Bubble = 6,
}

Modal_Flag :: enum c.int {
	None,  // Remove the modal state.
	Modal, // Other documents cannot receive focus.
	Keep,  // Leave the modal state unchanged.
}

Focus_Flag :: enum c.int {
	None,     // No focus.
	Document, // Focus the document.
	Keep,     // Focus the element in the document which last had focus.
	Auto,     // Focus the first element with the 'autofocus' attribute, or else the document.
}

Scroll_Flag :: enum c.int {
	None, // Never scroll.
	Auto, // Scroll the focused element into view, if applicable.
}

Clip_Mask_Operation :: enum c.int {
	Set,         // Clip to the area of the geometry, clearing any existing mask.
	Set_Inverse, // Clip to the area outside the geometry, clearing any existing mask.
	Intersect,   // Intersect the existing mask with the area of the geometry.
}

Blend_Mode :: enum c.int {
	Blend,   // Normal alpha blending.
	Replace, // Replace the destination colours with the source.
}
