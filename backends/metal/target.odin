#+build darwin

// A synchronous Metal render target (offscreen or view-backed) and a Render_Interface
// that draws filled and textured geometry into it.
package metal

import NS "core:sys/darwin/Foundation"
import AppKit "vendor:darwin/AppKit"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

Error :: enum {
	None,
	No_Device,
	Invalid_Argument,
	Resource_Creation,
	No_Drawable,
	Command_Failed,
}

// Owns its Metal resources. Do not copy or modify a live Target. Initialise a
// zero-valued Target once, then destroy it before reusing it. Calls are serial.
Target :: struct {
	device:  ^MTL.Device,
	queue:   ^MTL.CommandQueue,
	texture: ^MTL.Texture,
	layer:   ^CA.MetalLayer,
	view:    ^AppKit.View,
	width, height: int,
}

// Dimensions are pixels. Offscreen storage is linear BGRA8Unorm, not sRGB.
target_init_offscreen :: proc(t: ^Target, width, height: int) -> Error {
	NS.scoped_autoreleasepool()
	if err := target_init(t, width, height); err != .None {
		return err
	}
	desc := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(.BGRA8Unorm, NS.UInteger(width), NS.UInteger(height), false)
	desc->setStorageMode(.Private)
	desc->setUsage({.RenderTarget})
	t.texture = t.device->newTextureWithDescriptor(desc)
	if t.texture == nil {
		target_destroy(t)
		return .Resource_Creation
	}
	return .None
}

// Attach to a dedicated NSView, e.g. window->contentView(). Call on the main
// thread. The view is retained and its layer belongs to this target until destroy.
// The view may sit anywhere in its parent: the layer is the view's backing layer, so it is
// placed at the view's frame (superlayer coordinates), not its bounds, before every frame.
// Dimensions are fixed drawable pixels; recreate the target to resize it.
target_init_view :: proc(t: ^Target, view: ^AppKit.View, width, height: int) -> Error {
	if view == nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	if err := target_init(t, width, height); err != .None {
		return err
	}
	t.layer = CA.MetalLayer.layer()
	if t.layer == nil {
		target_destroy(t)
		return .Resource_Creation
	}
	t.layer->retain()
	t.layer->setDevice(t.device)
	t.layer->setPixelFormat(.BGRA8Unorm)
	t.layer->setFramebufferOnly(true)
	t.layer->setDrawableSize({NS.Float(width), NS.Float(height)})
	t.view = view
	view->retain()
	view->setLayer(t.layer)
	view->setWantsLayer(true)
	target_place_layer(t)
	return .None
}

// The frame of a view's own backing layer, in the coordinates of the view's superlayer:
// the view's frame origin and size. The layer is not placed from bounds, which is in the
// view's own space and ignores where the view sits in its parent.
layer_frame :: proc "contextless" (view_frame: NS.Rect) -> NS.Rect {
	return view_frame
}

// Applies layer_frame to the view's backing layer. Main thread only.
target_place_layer :: proc(t: ^Target) {
	t.layer->setFrame(layer_frame(t.view->frame()))
}

@(private)
target_init :: proc(t: ^Target, width, height: int) -> Error {
	// Bound dimensions to Metal's maximum 2D size, also keeping readback arithmetic safe.
	if width <= 0 || height <= 0 || width > 16384 || height > 16384 {
		return .Invalid_Argument
	}
	t.device = MTL.CreateSystemDefaultDevice()
	if t.device == nil {
		return .No_Device
	}
	t.queue = t.device->newCommandQueue()
	if t.queue == nil {
		target_destroy(t)
		return .Resource_Creation
	}
	t.width, t.height = width, height
	return .None
}

// Safe after failed initialisation and on a zero-valued target. View targets
// must be destroyed on the main thread; their layer is detached from the view.
target_destroy :: proc(t: ^Target) {
	if t.view != nil && t.view->layer() == (^CA.Layer)(t.layer) {
		t.view->setLayer(nil)
	}
	t.view->release()
	t.layer->release()
	t.texture->release()
	t.queue->release()
	t.device->release()
	t^ = {}
}

// Clear with linear, unpremultiplied RGBA components in [0, 1]. Waits for GPU
// completion before returning. Clear view targets on the main thread.
// View targets also schedule drawable presentation; No_Drawable means the view
// is currently unavailable and the caller may retry.
target_clear :: proc(t: ^Target, rgba: [4]f64) -> Error {
	if t.queue == nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	texture := t.texture
	drawable: ^CA.MetalDrawable
	if t.layer != nil {
		target_place_layer(t)
		drawable = t.layer->nextDrawable()
		if drawable == nil {
			return .No_Drawable
		}
		texture = drawable->texture()
	}
	pass := MTL.RenderPassDescriptor.renderPassDescriptor()
	if pass == nil {
		return .Resource_Creation
	}
	attachment := pass->colorAttachments()->object(0)
	attachment->setTexture(texture)
	attachment->setLoadAction(.Clear)
	attachment->setStoreAction(.Store)
	attachment->setClearColor({rgba[0], rgba[1], rgba[2], rgba[3]})
	command := t.queue->commandBuffer()
	encoder := command->renderCommandEncoderWithDescriptor(pass)
	if command == nil || encoder == nil {
		return .Resource_Creation
	}
	encoder->endEncoding()
	if drawable != nil {
		command->presentDrawable(drawable)
	}
	command->commit()
	command->waitUntilCompleted()
	if command->status() != .Completed {
		return .Command_Failed
	}
	return .None
}

// Read an offscreen target after target_clear or renderer_end_frame, into exactly
// width*height caller-owned RGBA pixels in row order. No sRGB conversion or alpha
// premultiplication; renderer output retains its premultiplied alpha.
target_read_pixels :: proc(t: ^Target, pixels: [][4]u8) -> Error {
	if t.texture == nil || len(pixels) != t.width * t.height {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	// A padded staging buffer works on both unified and discrete-memory Macs.
	row_bytes := (t.width * 4 + 255) & ~int(255)
	buffer := t.device->newBufferWithLength(NS.UInteger(row_bytes * t.height), {})
	if buffer == nil {
		return .Resource_Creation
	}
	defer buffer->release()
	command := t.queue->commandBuffer()
	encoder := command->blitCommandEncoder()
	if command == nil || encoder == nil {
		return .Resource_Creation
	}
	encoder->copyFromTexture(
		t.texture, 0, 0, {},
		MTL.Size{NS.UInteger(t.width), NS.UInteger(t.height), 1},
		buffer, 0, NS.UInteger(row_bytes), NS.UInteger(row_bytes * t.height),
	)
	encoder->endEncoding()
	command->commit()
	command->waitUntilCompleted()
	if command->status() != .Completed {
		return .Command_Failed
	}
	bytes := buffer->contentsAsSlice([]u8)
	for y in 0 ..< t.height {
		for x in 0 ..< t.width {
			i := y * row_bytes + x * 4
			pixels[y * t.width + x] = {bytes[i + 2], bytes[i + 1], bytes[i], bytes[i + 3]}
		}
	}
	return .None
}
