#+build darwin

package metal

import "core:image"
import "core:image/png"
import "core:mem"
import "core:os"

import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

import rml "../../rmlui"

// Metal's maximum 2D texture size, also the largest target (see target_init).
@(private)
MAX_TEXTURE_SIZE :: 16384

// The number of textures that are alive: created by load_texture or generate_texture
// and not yet released. For tests and leak checks.
renderer_live_textures :: proc(r: ^Renderer) -> int {
	return len(r.textures)
}

// Loads the PNG file at source into a texture. Returns handle 0 and zero dimensions
// when the file is missing, is not a decodable PNG or is too large; never panics.
@(private)
load_texture :: proc(user_data: rawptr, source: string) -> (rml.Texture_Handle, rml.Vector2i) {
	file, read_err := os.read_entire_file(source, context.allocator)
	defer delete(file)
	if read_err != nil {
		return 0, {}
	}
	arena: mem.Dynamic_Arena
	mem.dynamic_arena_init(&arena)
	defer mem.dynamic_arena_destroy(&arena)
	decode_allocator := mem.dynamic_arena_allocator(&arena)
	header, header_err := png.load_from_bytes(file, {.return_header}, decode_allocator)
	if header_err != nil || header.width <= 0 || header.height <= 0 || header.width > MAX_TEXTURE_SIZE || header.height > MAX_TEXTURE_SIZE {
		return 0, {}
	}
	options: png.Options = {.alpha_add_if_missing, .alpha_premultiply}
	if header.depth == 16 {
		options -= {.alpha_premultiply}
		options += {.return_metadata}
	}
	img, err := png.load_from_bytes(file, options, decode_allocator)
	if err != nil {
		return 0, {}
	}
	if img.channels != 4 || img.width <= 0 || img.height <= 0 || img.width > MAX_TEXTURE_SIZE || img.height > MAX_TEXTURE_SIZE {
		return 0, {}
	}
	pixels := img.pixels[:]
	narrow: []u8
	defer delete(narrow)
	switch img.depth {
	case 8:
		if len(pixels) != img.width * img.height * 4 {
			return 0, {}
		}
	case 16:
		// 16-bit samples are native-endian u16; keep the high byte.
		if len(pixels) != img.width * img.height * 8 {
			return 0, {}
		}
		samples := mem.slice_data_cast([]u16, pixels)
		key: [3]u16
		has_key := false
		info := img.metadata.(^image.PNG_Info)
		for chunk in info.chunks {
			if chunk.header.type == .tRNS {
				values := mem.slice_data_cast([]u16be, chunk.data)
				key = {u16(values[0]), u16(values[0]), u16(values[0])}
				if len(values) == 3 {
					key = {u16(values[0]), u16(values[1]), u16(values[2])}
				}
				has_key = true
			}
		}
		narrow = make([]u8, len(samples), context.allocator)
		for i := 0; i < len(samples); i += 4 {
			alpha := u32(samples[i + 3])
			if has_key {
				rgb := [3]u16{samples[i], samples[i + 1], samples[i + 2]}
				alpha = 0 if rgb == key else 65535
			}
			for k in 0 ..< 3 {
				narrow[i + k] = u8((u32(samples[i + k]) * alpha / 65535) >> 8)
			}
			narrow[i + 3] = u8(alpha >> 8)
		}
		pixels = narrow
	case:
		return 0, {}
	}
	dimensions := rml.Vector2i{i32(img.width), i32(img.height)}
	handle := generate_texture(user_data, pixels, dimensions)
	if handle == 0 {
		return 0, {}
	}
	return handle, dimensions
}

// source is RGBA8 with premultiplied alpha, rows top to bottom. Returns 0 when the
// dimensions or the data size are invalid or the GPU allocation fails.
@(private)
generate_texture :: proc(user_data: rawptr, source: []u8, dimensions: rml.Vector2i) -> rml.Texture_Handle {
	r := (^Renderer)(user_data)
	width, height := int(dimensions.x), int(dimensions.y)
	if width <= 0 || height <= 0 || width > MAX_TEXTURE_SIZE || height > MAX_TEXTURE_SIZE || len(source) != width * height * 4 {
		return 0
	}
	NS.scoped_autoreleasepool()
	desc := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(.RGBA8Unorm, NS.UInteger(width), NS.UInteger(height), false)
	desc->setUsage({.ShaderRead})
	texture := r.target.device->newTextureWithDescriptor(desc)
	if texture == nil {
		return 0
	}
	region := MTL.Region{size = {NS.UInteger(width), NS.UInteger(height), 1}}
	texture->replaceRegion(region, 0, raw_data(source), NS.UInteger(width * 4))
	r.next_texture += 1
	handle := rml.Texture_Handle(r.next_texture)
	r.textures[handle] = texture
	return handle
}

// Unknown and already released handles are ignored.
@(private)
release_texture :: proc(user_data: rawptr, texture: rml.Texture_Handle) {
	r := (^Renderer)(user_data)
	if image, ok := r.textures[texture]; ok {
		image->release()
		delete_key(&r.textures, texture)
	}
}
