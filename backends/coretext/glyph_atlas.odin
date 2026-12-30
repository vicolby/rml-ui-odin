#+build darwin

package coretext

import "core:fmt"
import "core:math"
import "core:strings"

import CF "core:sys/darwin/CoreFoundation"
import CG "core:sys/darwin/CoreGraphics"
import CT "core:sys/darwin/CoreText"

import rml "../../rmlui"

/*
Glyph drawing. Glyphs are rasterized once with CoreGraphics into RGBA8 premultiplied-alpha
bitmaps and shelf-packed into fixed-size atlas pages. One atlas serves every face and size:
a glyph is cached by (font, glyph id), and a font is a CTFont at one pixel size, so two faces
or sizes never share a cached bitmap.

Atlas pages are never resized. RmlUi turns a page into a texture through a Texture_Source.
Glyphs keep filling the current page after upload; adding glyphs releases its textures through
the source, so RmlUi uploads the updated pixels and rebuilds affected text geometry. A new
page is opened only when shelf packing cannot fit the next glyph. A string produces one mesh
per page it touches. CPU pixels stay available for subsequent uploads.

Coverage is rasterized in white, so a premultiplied pixel is (a, a, a, a) and RmlUi's vertex
colour tints it. Colour glyphs (emoji) keep their own colours and are drawn with white at the
text's opacity instead.
*/

// The side of an atlas page in pixels. A glyph bitmap larger than a page is not drawn.
ATLAS_SIZE :: 512

// Transparent pixels around every glyph bitmap so filtering never reads a neighbour.
@(private)
GLYPH_PADDING :: 1

// A quad of one glyph in screen space (y down) and its rectangle in an atlas page.
Glyph_Quad :: struct {
	page:     int,
	min, max: rml.Vector2f,
	uv_min:   rml.Vector2f,
	uv_max:   rml.Vector2f,
	// Colour glyphs keep their own colours: tint them with white at the text opacity.
	coloured: bool,
}

// What the glyph cache holds. For tests and leak checks.
Atlas_Stats :: struct {
	pages:      int,
	glyphs:     int, // Cached glyphs, including blank ones such as the space.
	rasterized: int, // Glyphs rasterized since the engine was initialised.
}

@(private)
Atlas_Page :: struct {
	source: rml.Texture_Source, // Does not move: pages are allocated individually.
	pixels: []u8, // ATLAS_SIZE * ATLAS_SIZE RGBA8, premultiplied, rows top to bottom.
	pen:    [2]int, // Next free pixel on the current shelf.
	shelf:  int, // Height of the current shelf.
	uploaded: bool,
}

@(private)
Raster_Font :: struct {
	font:     CT.FontRef, // Owned.
	coloured: bool,
}

@(private)
Glyph_Key :: struct {
	font:  int,
	glyph: CG.Glyph,
}

@(private)
Glyph_Entry :: struct {
	page:   int, // -1 for a glyph with nothing to draw.
	pos:    [2]int, // Pixel of the bitmap in the page.
	size:   [2]int,
	offset: [2]int, // From the glyph origin on the baseline to the bitmap's top left, y down.
}

// What the glyph cache holds: pages, glyph bitmaps and the fonts they were drawn with.
@(private)
Glyph_Atlas :: struct {
	pages:      [dynamic]^Atlas_Page,
	fonts:      [dynamic]Raster_Font,
	glyphs:     map[Glyph_Key]Glyph_Entry,
	rasterized: int,
}

@(private)
atlas_init :: proc(e: ^Font_Engine) {
	e.atlas.pages = make([dynamic]^Atlas_Page, e.allocator)
	e.atlas.fonts = make([dynamic]Raster_Font, e.allocator)
	e.atlas.glyphs = make(map[Glyph_Key]Glyph_Entry, e.allocator)
}

// Releases the textures RmlUi made of the pages. The pixels stay, so they are made again on use.
@(private)
atlas_release_textures :: proc(e: ^Font_Engine) {
	for page in e.atlas.pages {
		rml.texture_source_release_textures(&page.source)
		page.uploaded = false
	}
}

// Frees every page and cached glyph. The textures must be released first.
@(private)
atlas_clear :: proc(e: ^Font_Engine) {
	for page in e.atlas.pages {
		rml.texture_source_destroy(&page.source)
		delete(page.pixels, e.allocator)
		free(page, e.allocator)
	}
	clear(&e.atlas.pages)
	for f in e.atlas.fonts {
		CF.Release(CF.TypeRef(f.font))
	}
	clear(&e.atlas.fonts)
	clear(&e.atlas.glyphs)
}

@(private)
atlas_destroy :: proc(e: ^Font_Engine) {
	atlas_release_textures(e)
	atlas_clear(e)
	delete(e.atlas.pages)
	delete(e.atlas.fonts)
	delete(e.atlas.glyphs)
}

// What the glyph cache holds right now.
font_engine_atlas_stats :: proc(e: ^Font_Engine) -> Atlas_Stats {
	return {pages = len(e.atlas.pages), glyphs = len(e.atlas.glyphs), rasterized = e.atlas.rasterized}
}

// The RGBA8 premultiplied pixels of an atlas page, ATLAS_SIZE by ATLAS_SIZE, rows top to
// bottom, or nil for a page that does not exist. For tests.
font_engine_atlas_pixels :: proc(e: ^Font_Engine, page: int) -> []u8 {
	if page < 0 || page >= len(e.atlas.pages) {
		return nil
	}
	return e.atlas.pages[page].pixels
}

@(private)
atlas_generate_texture :: proc(user_data: rawptr, texture: ^rml.Callback_Texture) -> bool {
	page := (^Atlas_Page)(user_data)
	page.uploaded = true
	return rml.callback_texture_generate(texture, page.pixels, {ATLAS_SIZE, ATLAS_SIZE})
}

// Reserves a rectangle on the current page, invalidating uploaded textures when it fits;
// opens a new page only when shelf packing cannot fit the rectangle.
@(private)
atlas_allocate :: proc(e: ^Font_Engine, size: [2]int, render_manager: ^rml.Render_Manager, meshes: ^rml.Mesh_List) -> (page: int, pos: [2]int) {
	if n := len(e.atlas.pages); n > 0 {
		p := e.atlas.pages[n - 1]
		if open, ok := page_allocate(p, size); ok {
			if p.uploaded {
				rml.texture_source_release_textures(&p.source, render_manager, meshes)
				p.uploaded = false
			}
			return n - 1, open
		}
	}
	p := new(Atlas_Page, e.allocator)
	p.pixels = make([]u8, 4 * ATLAS_SIZE * ATLAS_SIZE, e.allocator)
	p.source.user_data = p
	p.source.generate = atlas_generate_texture
	rml.texture_source_init(&p.source)
	append(&e.atlas.pages, p)
	pos, _ = page_allocate(p, size)
	return len(e.atlas.pages) - 1, pos
}

// Shelf packing: glyphs go left to right on a shelf as high as its tallest glyph, and a new
// shelf starts below when one is full.
@(private)
page_allocate :: proc(p: ^Atlas_Page, size: [2]int) -> (pos: [2]int, ok: bool) {
	if p.pen.x + size.x > ATLAS_SIZE {
		p.pen = {0, p.pen.y + p.shelf}
		p.shelf = 0
	}
	if p.pen.y + size.y > ATLAS_SIZE {
		return {}, false
	}
	pos = p.pen
	p.pen.x += size.x
	p.shelf = max(p.shelf, size.y)
	return pos, true
}

// The index of the font in the atlas, which keeps its own reference to the font.
@(private)
atlas_font :: proc(e: ^Font_Engine, font: CT.FontRef) -> int {
	for f, i in e.atlas.fonts {
		if f.font == font || CF.Equal(CF.TypeRef(f.font), CF.TypeRef(font)) {
			return i
		}
	}
	append(&e.atlas.fonts, Raster_Font{CT.FontRef(CF.Retain(CF.TypeRef(font))), .ColorGlyphs in CT.FontGetSymbolicTraits(font)})
	return len(e.atlas.fonts) - 1
}

// The cached glyph, rasterized on first use. Glyphs with nothing to draw (the space), and
// glyphs larger than a page, come back with page -1 and draw nothing.
@(private)
atlas_glyph :: proc(e: ^Font_Engine, font: int, glyph: CG.Glyph, render_manager: ^rml.Render_Manager, meshes: ^rml.Mesh_List) -> Glyph_Entry {
	key := Glyph_Key{font, glyph}
	if entry, ok := e.atlas.glyphs[key]; ok {
		return entry
	}
	entry := rasterize_glyph(e, e.atlas.fonts[font], glyph, render_manager, meshes)
	e.atlas.glyphs[key] = entry
	e.atlas.rasterized += 1
	return entry
}

@(private)
rasterize_glyph :: proc(e: ^Font_Engine, f: Raster_Font, glyph: CG.Glyph, render_manager: ^rml.Render_Manager, meshes: ^rml.Mesh_List) -> Glyph_Entry {
	glyph := glyph
	blank := Glyph_Entry{page = -1}
	bounds: CG.Rect
	CT.FontGetBoundingRectsForGlyphs(f.font, .Horizontal, &glyph, &bounds, 1)
	if bounds.size.width <= 0 || bounds.size.height <= 0 {
		return blank
	}
	// The pixel box around the glyph, y up, with room for anti-aliased edges.
	x0 := int(math.floor(bounds.origin.x)) - GLYPH_PADDING
	y0 := int(math.floor(bounds.origin.y)) - GLYPH_PADDING
	x1 := int(math.ceil(bounds.origin.x + bounds.size.width)) + GLYPH_PADDING
	y1 := int(math.ceil(bounds.origin.y + bounds.size.height)) + GLYPH_PADDING
	size := [2]int{x1 - x0, y1 - y0}
	// Bitmaps exceeding 512 pixels in either dimension, including padding, are unsupported.
	if size.x > ATLAS_SIZE || size.y > ATLAS_SIZE {
		buffer: [256]u8
		rml.log_message(.Warning, fmt.bprintf(buffer[:], "CoreText glyph %v at %vpx: bitmap %vx%v exceeds the %vx%v limit including padding; glyph not drawn", glyph, CT.FontGetSize(f.font), size.x, size.y, ATLAS_SIZE, ATLAS_SIZE))
		return blank
	}

	bitmap := make([]u8, 4 * size.x * size.y, e.allocator)
	defer delete(bitmap, e.allocator)
	space := CG.ColorSpaceCreateDeviceRGB()
	defer CG.ColorSpaceRelease(space)
	// Premultiplied alpha, RGBA byte order (kCGImageAlphaPremultipliedLast).
	ctx := CG.BitmapContextCreate(raw_data(bitmap), uint(size.x), uint(size.y), 8, uint(4 * size.x), space, CG.BitmapInfo(CG.ImageAlphaInfo.PremultipliedLast))
	if ctx == nil {
		return blank
	}
	defer CG.ContextRelease(ctx)
	// Glyphs sit at whole pixels and are anti-aliased in grayscale, so a bitmap does not
	// depend on where the glyph lands or on the display.
	CG.ContextSetShouldAntialias(ctx, true)
	CG.ContextSetShouldSmoothFonts(ctx, false)
	CG.ContextSetShouldSubpixelPositionFonts(ctx, false)
	CG.ContextSetRGBFillColor(ctx, 1, 1, 1, 1)
	origin := CG.Point{CG.Float(-x0), CG.Float(-y0)}
	CT.FontDrawGlyphs(f.font, &glyph, &origin, 1, ctx)

	page, pos := atlas_allocate(e, size, render_manager, meshes)
	pixels := e.atlas.pages[page].pixels
	for row in 0 ..< size.y {
		copy(pixels[4 * ((pos.y + row) * ATLAS_SIZE + pos.x):][:4 * size.x], bitmap[4 * row * size.x:][:4 * size.x])
	}
	return {page = page, pos = pos, size = size, offset = {x0, -y1}}
}

// Lays out text as one line at a baseline position and appends one quad per visible glyph.
// Returns the width, which is get_string_width's, so drawn and measured text agree. Pen
// positions are rounded to whole pixels. Characters the face lacks are drawn from the system
// font CoreText picks for them, as they are measured; if no font has one, the face's .notdef
// glyph is drawn. Fallback faces loaded by the application are not consulted.
font_engine_layout_string :: proc(e: ^Font_Engine, face: rml.Font_Face_Handle, text: string, position: rml.Vector2f, shaping: rml.Text_Shaping_Context, quads: ^[dynamic]Glyph_Quad, render_manager: ^rml.Render_Manager = nil, meshes: ^rml.Mesh_List = nil) -> int {
	font, ok := sized_font(e, face)
	width := get_string_width(e, face, text, shaping, 0)
	if !ok || len(text) == 0 {
		return width
	}
	builder: strings.Builder
	defer strings.builder_destroy(&builder)
	text := text
	text = valid_text(e, text, &builder)
	line := create_line(e, font, text, shaping.font_kerning != .None)
	if line == nil {
		return width
	}
	defer CF.Release(CF.TypeRef(line))

	// Letter spacing follows each character, and glyphs refer to the text by UTF-16 index.
	rune_of: []int
	defer delete(rune_of, e.allocator)
	if shaping.letter_spacing != 0 {
		rune_of = make([]int, 2 * len(text) + 1, e.allocator)
		unit, index := 0, 0
		for r in text {
			rune_of[unit] = index
			if r >= 0x10000 {
				rune_of[unit + 1] = index
				unit += 1
			}
			unit += 1
			index += 1
		}
		rune_of[unit] = index
	}

	baseline := math.round(position.y)
	runs := CT.LineGetGlyphRuns(line)
	visual_run_start := 0
	for i in 0 ..< CF.ArrayGetCount(runs) {
		run := CT.RunRef(CF.ArrayGetValueAtIndex(runs, i))
		run_start, run_end := 0, 0
		right_to_left := false
		if rune_of != nil {
			range := CT.RunGetStringRange(run)
			run_start = rune_of[range.location]
			run_end = rune_of[range.location + range.length]
			right_to_left = .RightToLeft in CT.RunGetStatus(run)
		}
		run_font := font
		if value := CF.DictionaryGetValue(CT.RunGetAttributes(run), rawptr(CT.kFontAttributeName)); value != nil {
			run_font = CT.FontRef(value)
		}
		font_index := atlas_font(e, run_font)
		count := int(CT.RunGetGlyphCount(run))
		glyphs := make([]CG.Glyph, count, e.allocator)
		positions := make([]CG.Point, count, e.allocator)
		indices := make([]CF.Index, count, e.allocator)
		defer delete(glyphs, e.allocator)
		defer delete(positions, e.allocator)
		defer delete(indices, e.allocator)
		CT.RunGetGlyphs(run, {}, raw_data(glyphs))
		CT.RunGetPositions(run, {}, raw_data(positions))
		CT.RunGetStringIndices(run, {}, raw_data(indices))

		cluster_ends: []int
		defer delete(cluster_ends, e.allocator)
		if rune_of != nil && right_to_left {
			cluster_ends = make([]int, run_end - run_start, e.allocator)
			for index in indices {
				cluster_ends[rune_of[index] - run_start] = 1
			}
			end := run_end
			for index := len(cluster_ends) - 1; index >= 0; index -= 1 {
				if cluster_ends[index] != 0 {
					cluster_ends[index] = end
					end = run_start + index
				}
			}
		}

		for k in 0 ..< count {
			entry := atlas_glyph(e, font_index, glyphs[k], render_manager, meshes)
			if entry.page < 0 {
				continue
			}
			pen := f32(positions[k].x)
			if rune_of != nil {
				index := rune_of[indices[k]] - run_start
				if right_to_left {
					index = run_end - cluster_ends[index]
				}
				pen += f32(visual_run_start + index) * shaping.letter_spacing
			}
			origin := rml.Vector2f{math.round(position.x + pen), baseline}
			top_left := origin + {f32(entry.offset.x), f32(entry.offset.y)}
			size := rml.Vector2f{f32(entry.size.x), f32(entry.size.y)}
			uv := rml.Vector2f{f32(entry.pos.x), f32(entry.pos.y)} / ATLAS_SIZE
			append(quads, Glyph_Quad {
				page = entry.page,
				min = top_left,
				max = top_left + size,
				uv_min = uv,
				uv_max = uv + size / ATLAS_SIZE,
				coloured = e.atlas.fonts[font_index].coloured,
			})
		}
		visual_run_start += run_end - run_start
	}
	return width
}

// Appends the quads as one mesh per atlas page they use.
@(private)
add_meshes :: proc(e: ^Font_Engine, render_manager: ^rml.Render_Manager, quads: []Glyph_Quad, colour: rml.Colourb, mesh_list: ^rml.Mesh_List) {
	vertices := make([dynamic]rml.Vertex, e.allocator)
	indices := make([dynamic]i32, e.allocator)
	defer delete(vertices)
	defer delete(indices)
	for page in 0 ..< len(e.atlas.pages) {
		clear(&vertices)
		clear(&indices)
		for q in quads {
			if q.page != page {
				continue
			}
			c := colour
			if q.coloured {
				c = {colour.a, colour.a, colour.a, colour.a}
			}
			base := i32(len(vertices))
			append(&vertices,
				rml.Vertex{q.min, c, q.uv_min},
				rml.Vertex{{q.max.x, q.min.y}, c, {q.uv_max.x, q.uv_min.y}},
				rml.Vertex{q.max, c, q.uv_max},
				rml.Vertex{{q.min.x, q.max.y}, c, {q.uv_min.x, q.uv_max.y}},
			)
			append(&indices, base, base + 1, base + 2, base, base + 2, base + 3)
		}
		if len(indices) > 0 {
			rml.mesh_list_add(mesh_list, render_manager, &e.atlas.pages[page].source, vertices[:], indices[:])
		}
	}
}
