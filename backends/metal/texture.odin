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
	header, header_err := png.load_from_bytes(file, {.return_header})
	defer image.destroy(header)
	if header_err != nil || header.width <= 0 || header.height <= 0 || header.width > MAX_TEXTURE_SIZE || header.height > MAX_TEXTURE_SIZE {
		return 0, {}
	}
	// The loader premultiplies, adds an opaque alpha channel where there is none, and
	// expands grayscale and palettes to RGBA.
	img, err := png.load_from_bytes(file, {.alpha_add_if_missing, .alpha_premultiply})
	if err != nil {
		// A failed load frees what it allocated, except for a partially built image.
		image.destroy(img)
		return 0, {}
	}
	defer image.destroy(img)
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
		narrow = make([]u8, len(samples), context.allocator)
		for sample, i in samples {
			narrow[i] = u8(sample >> 8)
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
