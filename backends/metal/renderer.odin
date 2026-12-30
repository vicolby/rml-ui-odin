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
};

struct Fragment_Input {
	float4 position [[position]];
	float4 colour;
};

vertex Fragment_Input vertex_main(uint id [[vertex_id]],
                                  const device Vertex *vertices [[buffer(0)]],
                                  constant Uniforms &u [[buffer(1)]]) {
	Vertex v = vertices[id];
	float2 p = float2(v.position) + u.translation;
	Fragment_Input out;
	out.position = float4(p.x / u.viewport.x * 2.0 - 1.0, 1.0 - p.y / u.viewport.y * 2.0, 0.0, 1.0);
	out.colour = float4(uchar4(v.colour)) / 255.0;
	return out;
}

fragment float4 fragment_main(Fragment_Input in [[stage_in]]) {
	return in.colour;
}
`

#assert(size_of(rml.Vertex) == 20)

@(private)
Uniforms :: struct {
	viewport:    [2]f32,
	translation: [2]f32,
}

@(private)
Geometry :: struct {
	vertices:    ^MTL.Buffer,
	indices:     ^MTL.Buffer,
	index_count: int,
}

// A Render_Interface that draws untextured, vertex-coloured triangle meshes into a
// Target. Pass &renderer.interface to rml.create_context.
//
// Supported: compile_geometry, render_geometry, release_geometry. The geometry's
// texture handle and tex_coord are ignored. Everything else RmlUi can ask for is
// outside this slice and does not crash: textures never load (load_texture and
// generate_texture return 0), scissor regions are accepted but not applied, and the
// optional clip mask, transform, layer, filter and shader procedures are left nil, so
// RmlUi reports them as unsupported.
//
// Do not copy or modify a live Renderer. Calls are serial, on the thread that
// drives the Target. The Target must outlive the Renderer.
Renderer :: struct {
	using interface: rml.Render_Interface,
	target:          ^Target,
	pipeline:        ^MTL.RenderPipelineState,
	allocator:       runtime.Allocator,
	geometries:      map[rml.Compiled_Geometry_Handle]Geometry,
	next_handle:     uintptr,
	// Count of render_geometry calls that drew since the last renderer_begin_frame.
	draw_calls:      int,
	// Present between renderer_begin_frame and renderer_end_frame.
	command:         ^MTL.CommandBuffer,
	encoder:         ^MTL.RenderCommandEncoder,
	drawable:        ^CA.MetalDrawable,
}

// Builds the pipeline for a target that is already initialised. On failure the
// renderer is zeroed and nothing leaks.
renderer_init :: proc(r: ^Renderer, target: ^Target, allocator := context.allocator) -> Error {
	r^ = {}
	if target == nil || target.device == nil {
		return .Invalid_Argument
	}
	NS.scoped_autoreleasepool()
	r.target = target
	r.allocator = allocator
	r.pipeline = create_pipeline(target.device)
	if r.pipeline == nil {
		r^ = {}
		return .Resource_Creation
	}
	r.geometries = make(map[rml.Compiled_Geometry_Handle]Geometry, allocator)
	r.user_data = r
	r.compile_geometry = compile_geometry
	r.render_geometry = render_geometry
	r.release_geometry = release_geometry
	r.load_texture = load_texture
	r.generate_texture = generate_texture
	r.release_texture = release_texture
	r.enable_scissor_region = enable_scissor_region
	r.set_scissor_region = set_scissor_region
	return .None
}

// Releases the pipeline and every geometry RmlUi did not release, and abandons an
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
	r.pipeline->release()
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
	encoder := command->renderCommandEncoderWithDescriptor(pass)
	if encoder == nil {
		return .Resource_Creation
	}
	encoder->setRenderPipelineState(r.pipeline)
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
create_pipeline :: proc(device: ^MTL.Device) -> ^MTL.RenderPipelineState {
	options := MTL.CompileOptions.alloc()->init()
	defer options->release()
	library, _ := device->newLibraryWithSource(NS.AT(SHADER_SOURCE), options)
	if library == nil {
		return nil
	}
	defer library->release()
	vertex_function := library->newFunctionWithName(NS.AT("vertex_main"))
	fragment_function := library->newFunctionWithName(NS.AT("fragment_main"))
	defer vertex_function->release()
	defer fragment_function->release()
	if vertex_function == nil || fragment_function == nil {
		return nil
	}
	desc := MTL.RenderPipelineDescriptor.alloc()->init()
	defer desc->release()
	desc->setVertexFunction(vertex_function)
	desc->setFragmentFunction(fragment_function)
	attachment := desc->colorAttachments()->object(0)
	attachment->setPixelFormat(.BGRA8Unorm)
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
	r.draw_calls += 1
	uniforms := Uniforms {
		viewport    = {f32(r.target.width), f32(r.target.height)},
		translation = translation,
	}
	r.encoder->setVertexBuffer(g.vertices, 0, 0)
	r.encoder->setVertexBytes(mem.ptr_to_bytes(&uniforms), 1)
	r.encoder->drawIndexedPrimitives(.Triangle, NS.UInteger(g.index_count), .UInt32, g.indices, 0)
}

// No image decoder yet: image elements render as untextured boxes.
@(private)
load_texture :: proc(user_data: rawptr, source: string) -> (rml.Texture_Handle, rml.Vector2i) {
	return 0, {}
}

@(private)
generate_texture :: proc(user_data: rawptr, source: []u8, dimensions: rml.Vector2i) -> rml.Texture_Handle {
	return 0
}

@(private)
release_texture :: proc(user_data: rawptr, texture: rml.Texture_Handle) {}

// Scissoring is outside this slice: geometry is drawn unclipped.
@(private)
enable_scissor_region :: proc(user_data: rawptr, enable: bool) {}

@(private)
set_scissor_region :: proc(user_data: rawptr, region: rml.Rectanglei) {}
