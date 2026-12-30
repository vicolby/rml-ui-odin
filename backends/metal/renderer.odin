#+build darwin

package metal

import "base:runtime"
import "core:c"
import "core:mem"

import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

import rml "../../rmlui"

// MSL compiled from source when the renderer is created. Vertices are read straight
// from the buffer RmlUi's rml.Vertex layout was copied into (20 bytes: float2 position,
// 4 bytes colour, float2 tex_coord), so no vertex descriptor is needed. Pixel
// coordinates (origin top left, y down) become clip space here. Colours are
// premultiplied by RmlUi and written as is; the blend state does the compositing.
// Textured draws multiply the colour by the texel: both are premultiplied, so the
// product is too.
@(private)
SHADER_SOURCE :: `
#include <metal_stdlib>
using namespace metal;

struct Vertex {
	packed_float2 position;
	packed_uchar4 colour;
	packed_float2 tex_coord;
};

struct Uniforms {
	float2 viewport;
	float2 translation;
	float4x4 transform;
};

struct Fragment_Input {
	float4 position [[position]];
	float4 colour;
	float2 tex_coord;
};

vertex Fragment_Input vertex_main(uint id [[vertex_id]],
                                  const device Vertex *vertices [[buffer(0)]],
                                  constant Uniforms &u [[buffer(1)]]) {
	Vertex v = vertices[id];
	float2 p = float2(v.position) + u.translation;
	// RmlUi's transform maps translated pixel positions to pixel positions. The pixel
	// to clip space step is affine, so applying it to the homogeneous result keeps
	// perspective transforms correct: x_clip = 2 x / width - w, y_clip = w - 2 y / height.
	float4 q = u.transform * float4(p, 0.0, 1.0);
	Fragment_Input out;
	out.position = float4(q.x / u.viewport.x * 2.0 - q.w, q.w - q.y / u.viewport.y * 2.0, 0.0, q.w);
	out.colour = float4(uchar4(v.colour)) / 255.0;
	out.tex_coord = float2(v.tex_coord);
	return out;
}

// One oversized triangle that covers the whole target, to rewrite the stencil buffer.
vertex Fragment_Input vertex_fullscreen(uint id [[vertex_id]]) {
	float2 p = float2((id << 1) & 2, id & 2) * 2.0 - 1.0;
	Fragment_Input out;
	out.position = float4(p, 0.0, 1.0);
	out.colour = float4(0.0);
	out.tex_coord = float2(0.0);
	return out;
}

fragment float4 fragment_main(Fragment_Input in [[stage_in]]) {
	return in.colour;
}

// RmlUi tex coords are in [0, 1] with the origin at the top left, as in Metal.
fragment float4 fragment_textured(Fragment_Input in [[stage_in]],
                                  texture2d<float> image [[texture(0)]]) {
	constexpr sampler image_sampler(filter::linear, address::clamp_to_edge);
	return in.colour * image.sample(image_sampler, in.tex_coord);
}
`

#assert(size_of(rml.Vertex) == 20)

@(private)
Uniforms :: struct {
	viewport:    [2]f32,
	translation: [2]f32,
	transform:   rml.Matrix4f,
}

// Matches the MSL struct: two float2 then a float4x4 at offset 16.
#assert(size_of(Uniforms) == 80 && offset_of(Uniforms, transform) == 16)

// How a draw treats the stencil buffer, which holds the clip mask.
@(private)
Stencil_Mode :: enum {
	// Mask disabled: every pixel passes and the buffer is untouched.
	Ignore,
	// Mask enabled: pixels pass where the buffer equals the reference value.
	Test,
	// Mask write: every covered pixel takes the reference value.
	Write,
	// Intersect: pixels equal to the reference value are incremented.
	Increment,
	// Rebase a saturated mask: clear pixels outside it, then retain only bit zero.
	Keep_Inside,
	Reduce,
}

// The per-frame render state RmlUi drives through the Render_Interface. It has
// exactly one home, here, and renderer_begin_frame resets it to RmlUi's defaults.
@(private)
State :: struct {
	scissor_enabled:     bool,
	// RmlUi pixels, origin top left; p1 exclusive. Clamped when applied.
	scissor:             rml.Rectanglei,
	mask_enabled:        bool,
	// The stencil value that lies inside the clip mask. Intersect raises it by one.
	mask_value:          u32,
	transform:           rml.Matrix4f,
}

// Rebase the current mask before an intersection would saturate the stencil.
@(private)
STENCIL_MAX :: 255

@(private)
Geometry :: struct {
	vertices:    ^MTL.Buffer,
	indices:     ^MTL.Buffer,
	index_count: int,
}

// A Render_Interface that draws vertex-coloured, optionally textured triangle meshes
// into a Target. Pass &renderer.interface to rml.create_context.
//
// Supported: compile_geometry, render_geometry, release_geometry, the scissor region,
// the clip mask (Set, Set_Inverse and Intersect, kept in a stencil buffer),
// set_transform and textures (load_texture for PNG files, generate_texture and
// release_texture). A non-zero texture handle is sampled at the vertex tex_coord with
// linear filtering and clamp-to-edge addressing and multiplied by the vertex colour;
// zero draws untextured. A handle that is not live draws nothing. Textures obey the
// same scissor, clip mask and transform as untextured geometry. Textures RmlUi did not
// release are released by renderer_destroy. The layer, filter and shader procedures
// are left nil. Those optional calls do nothing or return 0 through the bindings'
// defaults.
//
// Do not copy or modify a live Renderer. Calls are serial, on the thread that
// drives the Target. The Target must outlive the Renderer.
Renderer :: struct {
	using interface: rml.Render_Interface,
	target:          ^Target,
	pipeline:        ^MTL.RenderPipelineState,
	// Same colour output as pipeline, with the fragment multiplied by a texture.
	textured_pipeline: ^MTL.RenderPipelineState,
	// Same shaders as pipeline without colour writes, to fill the clip mask.
	mask_pipeline:   ^MTL.RenderPipelineState,
	// Colourless full-target triangle that rewrites the whole clip mask.
	clear_pipeline:  ^MTL.RenderPipelineState,
	stencil:         ^MTL.Texture,
	stencil_states:  [Stencil_Mode]^MTL.DepthStencilState,
	state:           State,
	allocator:       runtime.Allocator,
	geometries:      map[rml.Compiled_Geometry_Handle]Geometry,
	// Live textures. Handle values are never reused.
	textures:        map[rml.Texture_Handle]^MTL.Texture,
	next_handle:     uintptr,
	next_texture:    uintptr,
	// Count of render_geometry calls that drew since the last renderer_begin_frame.
	draw_calls:      int,
	// Present between renderer_begin_frame and renderer_end_frame.
	command:         ^MTL.CommandBuffer,
	encoder:         ^MTL.RenderCommandEncoder,
	drawable:        ^CA.MetalDrawable,
}

// Creates GPU resources for a target that is already initialised. On failure the
// renderer is zeroed and nothing leaks.
renderer_init :: proc(r: ^Renderer, target: ^Target, allocator := context.allocator) -> Error {
	r^ = {}
	if target == nil || target.device == nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	r.target = target
	r.allocator = allocator
	if !create_gpu_objects(r) {
		release_gpu_objects(r)
		r^ = {}
		return .Resource_Creation
	}
	r.geometries = make(map[rml.Compiled_Geometry_Handle]Geometry, allocator)
	r.textures = make(map[rml.Texture_Handle]^MTL.Texture, allocator)
	r.user_data = r
	r.compile_geometry = compile_geometry
	r.render_geometry = render_geometry
	r.release_geometry = release_geometry
	r.load_texture = load_texture
	r.generate_texture = generate_texture
	r.release_texture = release_texture
	r.enable_scissor_region = enable_scissor_region
	r.set_scissor_region = set_scissor_region
	r.enable_clip_mask = enable_clip_mask
	r.render_to_clip_mask = render_to_clip_mask
	r.set_transform = set_transform
	return .None
}

// Releases GPU resources and every geometry RmlUi did not release, and abandons an
// unfinished frame. Call after rml.shutdown. Safe on a zero-valued renderer.
renderer_destroy :: proc(r: ^Renderer) {
	if r.encoder != nil {
		r.encoder->endEncoding()
		r.encoder->release()
		r.command->release()
		r.drawable->release()
	}
	for _, g in r.geometries {
		release_buffers(g)
	}
	delete(r.geometries)
	for _, texture in r.textures {
		texture->release()
	}
	delete(r.textures)
	release_gpu_objects(r)
	r^ = {}
}

// Starts a frame by clearing the target to rgba, which is stored as given: RmlUi
// output is premultiplied, so pass premultiplied components (or opaque or zero).
// View targets acquire their drawable here, so call on the main thread; No_Drawable
// means the view is unavailable and the caller may retry. Call rml.context_render
// between this and renderer_end_frame.
renderer_begin_frame :: proc(r: ^Renderer, rgba: [4]f64) -> Error {
	if r.pipeline == nil || r.encoder != nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	t := r.target
	texture := t.texture
	drawable: ^CA.MetalDrawable
	if t.layer != nil {
		t.layer->setFrame(t.view->bounds())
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
	if command == nil {
		return .Resource_Creation
	}
	stencil := pass->stencilAttachment()
	stencil->setTexture(r.stencil)
	stencil->setLoadAction(.Clear)
	stencil->setStoreAction(.DontCare)
	stencil->setClearStencil(0)
	encoder := command->renderCommandEncoderWithDescriptor(pass)
	if encoder == nil {
		return .Resource_Creation
	}
	encoder->setCullMode(.None)
	encoder->setViewport({0, 0, f64(t.width), f64(t.height), 0, 1})
	// Objects from the pool above must outlive the call.
	command->retain()
	encoder->retain()
	if drawable != nil {
		drawable->retain()
	}
	r.command, r.encoder, r.drawable = command, encoder, drawable
	r.draw_calls = 0
	r.state = {
		transform = IDENTITY,
	}
	return .None
}

// Submits the frame and waits for the GPU. View targets also present their drawable.
// The frame is over afterwards even when this fails.
renderer_end_frame :: proc(r: ^Renderer) -> Error {
	if r.encoder == nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	r.encoder->endEncoding()
	if r.drawable != nil {
		r.command->presentDrawable(r.drawable)
	}
	r.command->commit()
	r.command->waitUntilCompleted()
	status := r.command->status()
	r.encoder->release()
	r.command->release()
	r.drawable->release()
	r.encoder, r.command, r.drawable = nil, nil, nil
	return .None if status == .Completed else .Command_Failed
}

@(private)
IDENTITY :: rml.Matrix4f(1)

// Creates the pipelines, the stencil texture and the stencil states. On failure some
// may already exist; release_gpu_objects handles any mix.
@(private)
create_gpu_objects :: proc(r: ^Renderer) -> bool {
	device := r.target.device
	options := MTL.CompileOptions.alloc()->init()
	defer options->release()
	library, _ := device->newLibraryWithSource(NS.AT(SHADER_SOURCE), options)
	if library == nil {
		return false
	}
	defer library->release()
	r.pipeline = create_pipeline(device, library, NS.AT("vertex_main"), NS.AT("fragment_main"), MTL.ColorWriteMasks_All)
	r.textured_pipeline = create_pipeline(device, library, NS.AT("vertex_main"), NS.AT("fragment_textured"), MTL.ColorWriteMasks_All)
	r.mask_pipeline = create_pipeline(device, library, NS.AT("vertex_main"), NS.AT("fragment_main"), {})
	r.clear_pipeline = create_pipeline(device, library, NS.AT("vertex_fullscreen"), NS.AT("fragment_main"), {})
	if r.pipeline == nil || r.textured_pipeline == nil || r.mask_pipeline == nil || r.clear_pipeline == nil {
		return false
	}

	desc := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(.Stencil8, NS.UInteger(r.target.width), NS.UInteger(r.target.height), false)
	desc->setStorageMode(.Private)
	desc->setUsage({.RenderTarget})
	r.stencil = device->newTextureWithDescriptor(desc)
	if r.stencil == nil {
		return false
	}

	operations := [Stencil_Mode]struct {
		compare:   MTL.CompareFunction,
		operation: MTL.StencilOperation,
	} {
		.Ignore    = {.Always, .Keep},
		.Test      = {.Equal, .Keep},
		.Write     = {.Always, .Replace},
		.Increment = {.Equal, .IncrementClamp},
		.Keep_Inside = {.Equal, .Keep},
		.Reduce = {.Always, .Zero},
	}
	for mode in Stencil_Mode {
		stencil := MTL.StencilDescriptor.alloc()->init()
		defer stencil->release()
		stencil->setStencilCompareFunction(operations[mode].compare)
		stencil->setDepthStencilPassOperation(operations[mode].operation)
		if mode == .Keep_Inside {
			stencil->setStencilFailureOperation(.Zero)
		} else if mode == .Reduce {
			stencil->setWriteMask(STENCIL_MAX - 1)
		}
		state := MTL.DepthStencilDescriptor.alloc()->init()
		defer state->release()
		// Both faces, because triangle winding is not defined by RmlUi.
		state->setFrontFaceStencil(stencil)
		state->setBackFaceStencil(stencil)
		r.stencil_states[mode] = device->newDepthStencilStateWithDescriptor(state)
		if r.stencil_states[mode] == nil {
			return false
		}
	}
	return true
}

@(private)
release_gpu_objects :: proc(r: ^Renderer) {
	for state in r.stencil_states {
		state->release()
	}
	r.stencil->release()
	r.clear_pipeline->release()
	r.mask_pipeline->release()
	r.textured_pipeline->release()
	r.pipeline->release()
}

@(private)
create_pipeline :: proc(device: ^MTL.Device, library: ^MTL.Library, vertex_name, fragment_name: ^NS.String, write_mask: MTL.ColorWriteMasks) -> ^MTL.RenderPipelineState {
	vertex_function := library->newFunctionWithName(vertex_name)
	fragment_function := library->newFunctionWithName(fragment_name)
	defer vertex_function->release()
	defer fragment_function->release()
	if vertex_function == nil || fragment_function == nil {
		return nil
	}
	desc := MTL.RenderPipelineDescriptor.alloc()->init()
	defer desc->release()
	desc->setVertexFunction(vertex_function)
	desc->setFragmentFunction(fragment_function)
	desc->setStencilAttachmentPixelFormat(.Stencil8)
	attachment := desc->colorAttachments()->object(0)
	attachment->setPixelFormat(.BGRA8Unorm)
	attachment->setWriteMask(write_mask)
	// Premultiplied "source over", the same as the headless renderer's blend.
	attachment->setBlendingEnabled(true)
	attachment->setSourceRGBBlendFactor(.One)
	attachment->setDestinationRGBBlendFactor(.OneMinusSourceAlpha)
	attachment->setSourceAlphaBlendFactor(.One)
	attachment->setDestinationAlphaBlendFactor(.OneMinusSourceAlpha)
	pipeline, _ := device->newRenderPipelineStateWithDescriptor(desc)
	return pipeline
}

@(private)
release_buffers :: proc(g: Geometry) {
	g.vertices->release()
	g.indices->release()
}

@(private)
compile_geometry :: proc(user_data: rawptr, vertices: []rml.Vertex, indices: []c.int) -> rml.Compiled_Geometry_Handle {
	r := (^Renderer)(user_data)
	// Reject what the GPU would read out of bounds.
	for index in indices {
		if index < 0 || int(index) >= len(vertices) {
			return 0
		}
	}
	g: Geometry
	// Metal rejects empty buffers; such a mesh is valid and draws nothing.
	if len(vertices) > 0 && len(indices) > 0 {
		NS.scoped_autoreleasepool()
		g.vertices = r.target.device->newBufferWithSlice(vertices, {})
		g.indices = r.target.device->newBufferWithSlice(indices, {})
		if g.vertices == nil || g.indices == nil {
			release_buffers(g)
			return 0
		}
		g.index_count = len(indices)
	}
	r.next_handle += 1
	handle := rml.Compiled_Geometry_Handle(r.next_handle)
	r.geometries[handle] = g
	return handle
}

@(private)
release_geometry :: proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle) {
	r := (^Renderer)(user_data)
	if g, ok := r.geometries[geometry]; ok {
		release_buffers(g)
		delete_key(&r.geometries, geometry)
	}
}

@(private)
render_geometry :: proc(user_data: rawptr, geometry: rml.Compiled_Geometry_Handle, translation: rml.Vector2f, texture: rml.Texture_Handle) {
	r := (^Renderer)(user_data)
	g, ok := r.geometries[geometry]
	if !ok || r.encoder == nil || g.index_count == 0 {
		return
	}
	pipeline := r.pipeline
	if texture != 0 {
		image, live := r.textures[texture]
		if !live {
			return
		}
		pipeline = r.textured_pipeline
		r.encoder->setFragmentTexture(image, 0)
	}
	if !apply_scissor(r) {
		return
	}
	r.draw_calls += 1
	if r.state.mask_enabled {
		set_stencil(r, pipeline, .Test, r.state.mask_value)
	} else {
		set_stencil(r, pipeline, .Ignore, 0)
	}
	draw_geometry(r, g, translation)
}

@(private)
draw_geometry :: proc(r: ^Renderer, g: Geometry, translation: rml.Vector2f) {
	uniforms := Uniforms {
		viewport    = {f32(r.target.width), f32(r.target.height)},
		translation = translation,
		transform   = r.state.transform,
	}
	r.encoder->setVertexBuffer(g.vertices, 0, 0)
	r.encoder->setVertexBytes(mem.ptr_to_bytes(&uniforms), 1)
	r.encoder->drawIndexedPrimitives(.Triangle, NS.UInteger(g.index_count), .UInt32, g.indices, 0)
}

@(private)
set_stencil :: proc(r: ^Renderer, pipeline: ^MTL.RenderPipelineState, mode: Stencil_Mode, reference: u32) {
	r.encoder->setRenderPipelineState(pipeline)
	r.encoder->setDepthStencilState(r.stencil_states[mode])
	r.encoder->setStencilReferenceValue(reference)
}

@(private)
enable_scissor_region :: proc(user_data: rawptr, enable: bool) {
	(^Renderer)(user_data).state.scissor_enabled = enable
}

@(private)
set_scissor_region :: proc(user_data: rawptr, region: rml.Rectanglei) {
	(^Renderer)(user_data).state.scissor = region
}

// Sets the encoder's scissor rectangle from the state, clamped to the target so that
// Metal never sees a rectangle outside it. Returns false when nothing can be drawn
// because the region is empty or lies entirely outside the target.
@(private)
apply_scissor :: proc(r: ^Renderer) -> bool {
	x0, y0, x1, y1 := 0, 0, r.target.width, r.target.height
	if r.state.scissor_enabled {
		p0, p1 := r.state.scissor.p0, r.state.scissor.p1
		x0, y0 = clamp(int(p0.x), x0, x1), clamp(int(p0.y), y0, y1)
		x1, y1 = clamp(int(p1.x), x0, x1), clamp(int(p1.y), y0, y1)
	}
	if x1 <= x0 || y1 <= y0 {
		return false
	}
	r.encoder->setScissorRect({NS.UInteger(x0), NS.UInteger(y0), NS.UInteger(x1 - x0), NS.UInteger(y1 - y0)})
	return true
}

@(private)
enable_clip_mask :: proc(user_data: rawptr, enable: bool) {
	(^Renderer)(user_data).state.mask_enabled = enable
}

// Set and Set_Inverse start from a fully rewritten mask: inside is stencil value 1 for
// Set and 0 for Set_Inverse, whose outside is 1, so both test for 1. Intersect adds one
// to the stencil value inside both the old mask and the geometry, which becomes the
// new value to test for. The geometry is drawn with the current transform.
// Masks cover the full target regardless of scissor: RmlUi caches them independently
// of scissor changes. Only content draws apply the scissor region.
@(private)
render_to_clip_mask :: proc(user_data: rawptr, operation: rml.Clip_Mask_Operation, geometry: rml.Compiled_Geometry_Handle, translation: rml.Vector2f) {
	r := (^Renderer)(user_data)
	g, ok := r.geometries[geometry]
	if !ok || r.encoder == nil {
		return
	}
	mode: Stencil_Mode = .Write
	write_value: u32 = 1
	switch operation {
	case .Set, .Set_Inverse:
		clear_mask(r, 0 if operation == .Set else 1)
		r.state.mask_value = 1
		write_value = 1 if operation == .Set else 0
	case .Intersect:
		if r.state.mask_value >= STENCIL_MAX {
			// Preserve precisely the current mask as value 1, making room for more
			// intersections. Clear older values before retaining the low bit so
			// previously excluded pixels cannot become part of the mask again.
			r.encoder->setScissorRect({0, 0, NS.UInteger(r.target.width), NS.UInteger(r.target.height)})
			set_stencil(r, r.clear_pipeline, .Keep_Inside, STENCIL_MAX)
			r.encoder->drawPrimitives(.Triangle, 0, 3)
			set_stencil(r, r.clear_pipeline, .Reduce, 0)
			r.encoder->drawPrimitives(.Triangle, 0, 3)
			r.state.mask_value = 1
		}
		mode = .Increment
		write_value = r.state.mask_value
		r.state.mask_value += 1
	}
	if g.index_count == 0 {
		return
	}
	r.encoder->setScissorRect({0, 0, NS.UInteger(r.target.width), NS.UInteger(r.target.height)})
	set_stencil(r, r.mask_pipeline, mode, write_value)
	draw_geometry(r, g, translation)
}

// Writes value into the whole mask, ignoring the scissor region.
@(private)
clear_mask :: proc(r: ^Renderer, value: u32) {
	r.encoder->setScissorRect({0, 0, NS.UInteger(r.target.width), NS.UInteger(r.target.height)})
	set_stencil(r, r.clear_pipeline, .Write, value)
	r.encoder->drawPrimitives(.Triangle, 0, 3)
}

// nil is the identity. RmlUi's matrix is column-major, as are Odin matrices and MSL's.
@(private)
set_transform :: proc(user_data: rawptr, transform: ^rml.Matrix4f) {
	(^Renderer)(user_data).state.transform = IDENTITY if transform == nil else transform^
}
