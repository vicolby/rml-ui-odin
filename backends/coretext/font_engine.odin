#+build darwin

// A Font_Engine_Interface backed by CoreText: it loads font files and data, resolves
// faces by family, style and weight, measures text and draws it with a glyph atlas
// (see glyph_atlas.odin).
package coretext

import "base:runtime"
import "core:math"
import "core:os"
import "core:strings"
import "core:unicode/utf8"

import CF "core:sys/darwin/CoreFoundation"
import CG "core:sys/darwin/CoreGraphics"
import CT "core:sys/darwin/CoreText"

import rml "../../rmlui"

@(private)
UTF8 :: CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)

// The weight a face gets when neither the caller nor the font says otherwise.
DEFAULT_WEIGHT :: 400

@(private)
Face :: struct {
	family:     string, // Owned.
	style:      rml.Font_Style,
	weight:     int,
	fallback:   bool,
	descriptor: CT.FontDescriptorRef, // Owned.
}

// A face at one pixel size. Its handle is its index plus one, so handles are stable and never 0.
@(private)
Sized_Face :: struct {
	face: int,
	size: int,
	font: CT.FontRef, // Owned.
}

/*
Loads fonts with CoreText and measures text in pixels (one CoreText point is one pixel).
Do not copy or modify a live Font_Engine. Pass &engine.interface to rml.set_font_engine_interface
and call font_engine_destroy after rml.shutdown. Calls are serial.

Font data is turned into CTFontDescriptors without registering it with the system, so loaded
fonts are private to the engine.

Glyphs are drawn into atlas pages that RmlUi turns into textures through its Texture_Source,
so the engine works with any render interface and does not depend on one.
*/
Font_Engine :: struct {
	using interface: rml.Font_Engine_Interface,
	allocator:       runtime.Allocator,
	faces:           [dynamic]Face,
	sized:           [dynamic]Sized_Face,
	atlas:           Glyph_Atlas,
}

// Prepares the font engine. Pass &engine.interface to rml.set_font_engine_interface.
font_engine_init :: proc(e: ^Font_Engine, allocator := context.allocator) {
	e^ = {}
	e.allocator = allocator
	e.faces = make([dynamic]Face, allocator)
	e.sized = make([dynamic]Sized_Face, allocator)
	atlas_init(e)
	e.user_data = e
	e.initialize = proc(_: rawptr) {}
	// RmlUi destroys its render managers right after this returns, so the atlas textures are
	// released now; the pages themselves are freed by font_engine_destroy.
	e.shutdown = proc(user_data: rawptr) {
		e := (^Font_Engine)(user_data)
		atlas_release_textures(e)
		release_faces(e)
	}
	e.load_font_face_file = load_font_face_file
	e.load_font_face_file_family = load_font_face_file_family
	e.load_font_face_memory = load_font_face_memory
	e.get_font_face_handle = get_font_face_handle
	e.get_font_metrics = get_font_metrics
	e.get_string_width = get_string_width
	e.generate_string = generate_string
	e.get_version = get_version
	e.release_font_resources = release_font_resources
}

// Releases every face and frees the engine. Call after rml.shutdown.
font_engine_destroy :: proc(e: ^Font_Engine) {
	release_faces(e)
	atlas_destroy(e)
	delete(e.faces)
	delete(e.sized)
	e^ = {}
}

// The number of faces that were loaded. For tests and leak checks.
font_engine_face_count :: proc(e: ^Font_Engine) -> int {
	return len(e.faces)
}

@(private)
cf_string_to_string :: proc(ref: CF.StringRef, allocator: runtime.Allocator) -> string {
	// A UTF-8 character takes at most 4 bytes per UTF-16 unit.
	buffer := make([]u8, 4 * CF.StringGetLength(ref) + 1, allocator)
	defer delete(buffer, allocator)
	if !CF.StringGetCString(ref, cstring(raw_data(buffer)), CF.Index(len(buffer)), UTF8) {
		return ""
	}
	return strings.clone_from_cstring(cstring(raw_data(buffer)), allocator)
}

@(private)
release_faces :: proc(e: ^Font_Engine) {
	for s in e.sized {
		CF.Release(CF.TypeRef(s.font))
	}
	clear(&e.sized)
	for f in e.faces {
		CF.Release(CF.TypeRef(f.descriptor))
		delete(f.family, e.allocator)
	}
	clear(&e.faces)
}

// Loads the font file with the family, style and weight the font itself reports. file_name is a
// plain filesystem path read directly, not through a custom File_Interface; an app that serves
// assets through its own file interface can read the font itself and use load_font_face_memory.
@(private)
load_font_face_file :: proc(user_data: rawptr, file_name: string, face_index: int, fallback_face: bool, weight: rml.Font_Weight) -> bool {
	e := (^Font_Engine)(user_data)
	data, err := os.read_entire_file(file_name, e.allocator)
	defer delete(data, e.allocator)
	if err != nil {
		return false
	}
	return add_face(e, data, face_index, "", .Normal, weight, fallback_face, true)
}

// Loads the font file as the given family, style and weight. file_name is a plain filesystem
// path read directly, not through a custom File_Interface; see load_font_face_file.
@(private)
load_font_face_file_family :: proc(user_data: rawptr, file_name: string, face_index: int, family: string, style: rml.Font_Style, weight: rml.Font_Weight, fallback_face: bool) -> bool {
	e := (^Font_Engine)(user_data)
	data, err := os.read_entire_file(file_name, e.allocator)
	defer delete(data, e.allocator)
	if err != nil {
		return false
	}
	return add_face(e, data, face_index, family, style, weight, fallback_face, false)
}

@(private)
load_font_face_memory :: proc(user_data: rawptr, data: []u8, face_index: int, family: string, style: rml.Font_Style, weight: rml.Font_Weight, fallback_face: bool) -> bool {
	return add_face(
		(^Font_Engine)(user_data),
		data,
		face_index,
		family,
		style,
		weight,
		fallback_face,
		false,
	)
}

// Registers one face of the font data. With from_font set, family and style come from the
// font itself. Font_Weight.Auto takes the weight from the font. Returns false,
// without changing the engine, when the data is not a font or face_index is out of range.
@(private)
add_face :: proc(e: ^Font_Engine, data: []u8, face_index: int, family: string, style: rml.Font_Style, weight: rml.Font_Weight, fallback: bool, from_font: bool) -> bool {
	if len(data) == 0 || face_index < 0 {
		return false
	}
	cf_data := CF.DataCreate(nil, raw_data(data), CF.Index(len(data)))
	if cf_data == nil {
		return false
	}
	defer CF.Release(CF.TypeRef(cf_data))
	descriptors := CT.FontManagerCreateFontDescriptorsFromData(cf_data)
	if descriptors == nil {
		return false
	}
	defer CF.Release(CF.TypeRef(descriptors))
	if CF.Index(face_index) >= CF.ArrayGetCount(descriptors) {
		return false
	}
	// The array owns its descriptors; the engine keeps its own reference.
	descriptor := CT.FontDescriptorRef(CF.ArrayGetValueAtIndex(descriptors, CF.Index(face_index)))
	probe := CT.FontCreateWithFontDescriptor(descriptor, 12, nil)
	if probe == nil {
		return false
	}
	defer CF.Release(CF.TypeRef(probe))

	face := Face {
		style    = style,
		weight   = int(weight),
		fallback = fallback,
	}
	traits := CT.FontGetSymbolicTraits(probe)
	if from_font {
		face.style = .Italic if .Italic in traits else .Normal
	}
	if weight == .Auto {
		face.weight = font_weight(probe, traits)
	}
	if from_font || family == "" {
		name := CT.FontCopyFamilyName(probe)
		if name == nil {
			return false
		}
		defer CF.Release(CF.TypeRef(name))
		face.family = cf_string_to_string(name, e.allocator)
	} else {
		face.family = strings.clone(family, e.allocator)
	}
	face.descriptor = CT.FontDescriptorRef(CF.Retain(CF.TypeRef(descriptor)))
	append(&e.faces, face)
	return true
}

// The CSS weight of the font: its OS/2 usWeightClass, or bold or regular from its traits when
// the font has no weight class.
@(private)
font_weight :: proc(font: CT.FontRef, traits: CT.FontSymbolicTraits) -> int {
	if os2 := CT.FontCopyTable(font, CT.FontTableTag(CT.kFontTableOS2), {}); os2 != nil {
		defer CF.Release(CF.TypeRef(os2))
		if CF.DataGetLength(os2) >= 6 {
			bytes := ([^]u8)(CF.DataGetBytePtr(os2))
			if weight := int(bytes[4]) << 8 | int(bytes[5]); weight != 0 {
				return weight
			}
		}
	}
	return 700 if .Bold in traits else DEFAULT_WEIGHT
}

// The best face for the request, or -1. A style mismatch weighs more than any weight
// difference. Faces loaded with fallback_face set are recorded but not yet used, neither for
// family lookup nor for measuring: glyphs a face lacks fall back to CoreText's own cascade.
// How fallback faces are used is decided with glyph drawing, so measuring and drawing agree.
@(private)
find_face :: proc(e: ^Font_Engine, family: string, style: rml.Font_Style, weight: rml.Font_Weight) -> int {
	wanted := DEFAULT_WEIGHT if weight == .Auto else int(weight)
	best, best_score := -1, max(int)
	for f, i in e.faces {
		if f.fallback || !strings.equal_fold(f.family, family) {
			continue
		}
		score := abs(f.weight - wanted)
		if f.style != style {
			score += 10_000
		}
		if score < best_score {
			best, best_score = i, score
		}
	}
	return best
}

@(private)
get_font_face_handle :: proc(user_data: rawptr, family: string, style: rml.Font_Style, weight: rml.Font_Weight, size: int) -> rml.Font_Face_Handle {
	e := (^Font_Engine)(user_data)
	if size <= 0 {
		return 0
	}
	face := find_face(e, family, style, weight)
	if face < 0 {
		return 0
	}
	for s, i in e.sized {
		if s.face == face && s.size == size {
			return rml.Font_Face_Handle(i + 1)
		}
	}
	font := CT.FontCreateWithFontDescriptor(e.faces[face].descriptor, CG.Float(size), nil)
	if font == nil {
		return 0
	}
	append(&e.sized, Sized_Face{face, size, font})
	return rml.Font_Face_Handle(len(e.sized))
}

@(private)
sized_font :: proc(e: ^Font_Engine, handle: rml.Font_Face_Handle) -> (CT.FontRef, bool) {
	if handle == 0 || int(handle) > len(e.sized) {
		return nil, false
	}
	return e.sized[int(handle) - 1].font, true
}

// Metrics in pixels. Ascent and descent are both positive distances from the baseline
// (up and down); line_spacing is ascent + descent + the font's line gap.
@(private)
get_font_metrics :: proc(user_data: rawptr, face: rml.Font_Face_Handle) -> rml.Font_Metrics {
	e := (^Font_Engine)(user_data)
	font, ok := sized_font(e, face)
	if !ok {
		return {}
	}
	ascent, descent := f32(CT.FontGetAscent(font)), f32(CT.FontGetDescent(font))
	ellipsis := CF.UniChar(0x2026)
	glyph: CG.Glyph
	return {
		size = i32(e.sized[int(face) - 1].size),
		ascent = ascent,
		descent = descent,
		line_spacing = ascent + descent + f32(CT.FontGetLeading(font)),
		x_height = f32(CT.FontGetXHeight(font)),
		// CoreText reports the underline position negative below the baseline; RmlUi wants positive down.
		underline_position = -f32(CT.FontGetUnderlinePosition(font)),
		underline_thickness = f32(CT.FontGetUnderlineThickness(font)),
		has_ellipsis = bool(CT.FontGetGlyphsForCharacters(font, &ellipsis, &glyph, 1)),
	}
}

// The width of text in whole pixels, with kerning unless shaping.font_kerning is .None.
// A non-zero prior_character is the last character of the preceding text segment: the
// result is the extra width the text adds after it, so a kerning pair across the two
// segments is accounted for. Invalid UTF-8 is measured as U+FFFD.
@(private)
get_string_width :: proc(user_data: rawptr, face: rml.Font_Face_Handle, text: string, shaping: rml.Text_Shaping_Context, prior_character: rune) -> int {
	e := (^Font_Engine)(user_data)
	font, ok := sized_font(e, face)
	if !ok || len(text) == 0 {
		return 0
	}
	kerning := shaping.font_kerning != .None
	width: f64
	if prior_character != 0 && prior_character != utf8.RUNE_ERROR {
		prior, prior_size := utf8.encode_rune(prior_character)
		joined := strings.concatenate({string(prior[:prior_size]), text}, e.allocator)
		defer delete(joined, e.allocator)
		width = line_width(e, font, joined, kerning) - line_width(e, font, string(prior[:prior_size]), kerning)
	} else {
		width = line_width(e, font, text, kerning)
	}
	width += f64(utf8.rune_count(text)) * f64(shaping.letter_spacing)
	return max(int(math.round(width)), 0)
}

// The text itself when it is valid UTF-8, otherwise a copy in builder with every invalid
// byte replaced by U+FFFD.
@(private)
valid_text :: proc(e: ^Font_Engine, text: string, builder: ^strings.Builder) -> string {
	if utf8.valid_string(text) {
		return text
	}
	builder^ = strings.builder_make(e.allocator)
	for r in text {
		strings.write_rune(builder, r)
	}
	return strings.to_string(builder^)
}

// A CTLine of non-empty, valid UTF-8 text laid out in one line with font fallback, or nil.
// The caller releases it.
@(private)
create_line :: proc(e: ^Font_Engine, font: CT.FontRef, text: string, kerning: bool) -> CT.LineRef {
	string_ref := CF.StringCreateWithBytes(nil, raw_data(text), CF.Index(len(text)), UTF8, false)
	if string_ref == nil {
		return nil
	}
	defer CF.Release(CF.TypeRef(string_ref))

	// A kern of 0 turns kerning off; without the attribute CoreText kerns by default.
	zero := f64(0)
	no_kern := CF.NumberCreate(nil, .Float64Type, &zero)
	defer CF.Release(CF.TypeRef(no_kern))
	keys := [2]rawptr{rawptr(CT.kFontAttributeName), rawptr(CT.kKernAttributeName)}
	values := [2]rawptr{rawptr(font), rawptr(no_kern)}
	attributes := CF.DictionaryCreate(nil, &keys[0], &values[0], 1 if kerning else 2, &CF.kTypeDictionaryKeyCallBacks, &CF.kTypeDictionaryValueCallBacks)
	if attributes == nil {
		return nil
	}
	defer CF.Release(CF.TypeRef(attributes))
	attributed := CF.AttributedStringCreate(nil, string_ref, attributes)
	if attributed == nil {
		return nil
	}
	defer CF.Release(CF.TypeRef(attributed))
	// Explicit shaping.text_direction is not honored yet; CoreText uses natural direction.
	return CT.LineCreateWithAttributedString(attributed)
}

// The typographic width of text in points, laid out as one line with font fallback.
@(private)
line_width :: proc(e: ^Font_Engine, font: CT.FontRef, text: string, kerning: bool) -> f64 {
	builder: strings.Builder
	defer strings.builder_destroy(&builder)
	text := text
	text = valid_text(e, text, &builder)
	if len(text) == 0 {
		return 0
	}
	line := create_line(e, font, text, kerning)
	if line == nil {
		return 0
	}
	defer CF.Release(CF.TypeRef(line))
	return f64(CT.LineGetTypographicBounds(line, nil, nil, nil))
}

/*
Draws text with its baseline origin at position and returns the width, which is the width
get_string_width reports. Glyphs come from the atlas (see font_engine_layout_string) and are
added as one mesh per atlas page; colour tints them. With a nil mesh_list nothing is added.
Empty text, spaces and glyphs nothing can draw add no geometry.
*/
@(private)
generate_string :: proc(
	user_data: rawptr,
	render_manager: ^rml.Render_Manager,
	face: rml.Font_Face_Handle,
	effects: rml.Font_Effects_Handle,
	text: string,
	position: rml.Vector2f,
	colour: rml.Colourb,
	opacity: f32,
	shaping: rml.Text_Shaping_Context,
	mesh_list: ^rml.Mesh_List,
) -> int {
	e := (^Font_Engine)(user_data)
	quads := make([dynamic]Glyph_Quad, e.allocator)
	defer delete(quads)
	width := font_engine_layout_string(e, face, text, position, shaping, &quads, render_manager, mesh_list)
	if mesh_list != nil && len(quads) > 0 {
		add_meshes(e, render_manager, quads[:], colour, mesh_list)
	}
	return width
}

// Constant: a glyph never changes once drawn, and release_font_resources invalidates the
// handles RmlUi caches geometry against.
@(private)
get_version :: proc(user_data: rawptr, face: rml.Font_Face_Handle) -> int {
	return 0
}

// Frees the glyph atlas: RmlUi has dirtied its text and asks for new geometry, which draws
// the glyphs again. Faces and their handles stay valid until shutdown.
@(private)
release_font_resources :: proc(user_data: rawptr) {
	e := (^Font_Engine)(user_data)
	atlas_release_textures(e)
	atlas_clear(e)
}
