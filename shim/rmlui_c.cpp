// Implementation of rmlui_c.h. See the header for the conventions.

#include "rmlui_c.h"

#include <RmlUi/Core.h>
#include <RmlUi/Core/CallbackTexture.h>
#include <RmlUi/Core/FontEngineInterface.h>
#include <RmlUi/Core/Log.h>
#include <RmlUi/Core/Mesh.h>
#include <RmlUi/Core/RenderManager.h>
#include <RmlUi/Core/TextShapingContext.h>

#include <algorithm>
#include <cstring>
#include <memory>
#include <unordered_map>
#include <vector>

static_assert(sizeof(rml_vertex) == sizeof(Rml::Vertex), "rml_vertex must match Rml::Vertex");
static_assert(offsetof(rml_vertex, colour) == offsetof(Rml::Vertex, colour), "rml_vertex must match Rml::Vertex");
static_assert(offsetof(rml_vertex, tex_coord) == offsetof(Rml::Vertex, tex_coord), "rml_vertex must match Rml::Vertex");
static_assert(sizeof(Rml::Matrix4f) == 16 * sizeof(float), "Matrix4f must be 16 floats");

namespace {

// ---- Conversions --------------------------------------------------------

Rml::String str(rml_string s)
{
	return s.len > 0 ? Rml::String(s.data, (size_t)s.len) : Rml::String();
}

rml_string view(const Rml::String& s)
{
	return rml_string{s.data(), (ptrdiff_t)s.size()};
}

rml_string view(Rml::StringView s)
{
	return rml_string{s.begin(), (ptrdiff_t)s.size()};
}

void sink_string(rml_string_sink sink, void* user, const Rml::String& s)
{
	if (sink)
		sink(user, view(s));
}

void sink_elements(rml_element_sink sink, void* user, const Rml::ElementList& elements)
{
	if (sink)
		sink(user, reinterpret_cast<rml_element* const*>(elements.data()), (ptrdiff_t)elements.size());
}

rml_vector2f vec(Rml::Vector2f v)
{
	return rml_vector2f{v.x, v.y};
}

rml_vector2i vec(Rml::Vector2i v)
{
	return rml_vector2i{v.x, v.y};
}

Rml::Vector2f vec(rml_vector2f v)
{
	return Rml::Vector2f(v.x, v.y);
}

Rml::Vector2i vec(rml_vector2i v)
{
	return Rml::Vector2i(v.x, v.y);
}

Rml::Context* ctx(rml_context* c)
{
	return reinterpret_cast<Rml::Context*>(c);
}

Rml::Element* el(rml_element* e)
{
	return reinterpret_cast<Rml::Element*>(e);
}

rml_element* el(Rml::Element* e)
{
	return reinterpret_cast<rml_element*>(e);
}

Rml::ElementDocument* doc(rml_document* d)
{
	return reinterpret_cast<Rml::ElementDocument*>(d);
}

rml_document* doc(Rml::ElementDocument* d)
{
	return reinterpret_cast<rml_document*>(d);
}

Rml::Event* event(rml_event* e)
{
	return reinterpret_cast<Rml::Event*>(e);
}

const Rml::Dictionary* dict(const rml_dictionary* d)
{
	return reinterpret_cast<const Rml::Dictionary*>(d);
}

const Rml::Variant* find(const Rml::Dictionary& dictionary, rml_string key)
{
	auto it = dictionary.find(str(key));
	return it == dictionary.end() ? nullptr : &it->second;
}

rml_text_shaping_context shaping(const Rml::TextShapingContext& c)
{
	return rml_text_shaping_context{view(c.language), (int)c.text_direction, (int)c.font_kerning, c.letter_spacing};
}

// ---- Interface adapters ---------------------------------------------------

class SystemAdapter final : public Rml::SystemInterface {
public:
	explicit SystemAdapter(const rml_system_interface& t) : t(t) {}

	double GetElapsedTime() override { return t.get_elapsed_time ? t.get_elapsed_time(t.user) : SystemInterface::GetElapsedTime(); }

	int TranslateString(Rml::String& translated, const Rml::String& input) override
	{
		if (!t.translate_string)
			return SystemInterface::TranslateString(translated, input);
		rml_string out = view(input);
		int count = t.translate_string(t.user, view(input), &out);
		translated = str(out);
		return count;
	}

	void JoinPath(Rml::String& translated_path, const Rml::String& document_path, const Rml::String& path) override
	{
		if (!t.join_path)
			return SystemInterface::JoinPath(translated_path, document_path, path);
		rml_string out = {};
		t.join_path(t.user, view(document_path), view(path), &out);
		translated_path = str(out);
	}

	bool LogMessage(Rml::Log::Type type, const Rml::String& message) override
	{
		return t.log_message ? t.log_message(t.user, (int)type, view(message)) : SystemInterface::LogMessage(type, message);
	}

	void SetMouseCursor(const Rml::String& cursor_name) override
	{
		if (t.set_mouse_cursor)
			t.set_mouse_cursor(t.user, view(cursor_name));
	}

	void SetClipboardText(const Rml::String& text) override
	{
		if (t.set_clipboard_text)
			t.set_clipboard_text(t.user, view(text));
		else
			SystemInterface::SetClipboardText(text);
	}

	void GetClipboardText(Rml::String& text) override
	{
		if (!t.get_clipboard_text)
			return SystemInterface::GetClipboardText(text);
		rml_string out = {};
		t.get_clipboard_text(t.user, &out);
		text = str(out);
	}

	void ActivateKeyboard(Rml::Vector2f caret_position, float line_height) override
	{
		if (t.activate_keyboard)
			t.activate_keyboard(t.user, vec(caret_position), line_height);
	}

	void DeactivateKeyboard() override
	{
		if (t.deactivate_keyboard)
			t.deactivate_keyboard(t.user);
	}

private:
	rml_system_interface t;
};

class FileAdapter final : public Rml::FileInterface {
public:
	explicit FileAdapter(const rml_file_interface& t) : t(t) {}

	Rml::FileHandle Open(const Rml::String& path) override { return t.open ? t.open(t.user, view(path)) : 0; }
	void Close(Rml::FileHandle file) override
	{
		if (t.close)
			t.close(t.user, file);
	}
	size_t Read(void* buffer, size_t size, Rml::FileHandle file) override { return t.read ? t.read(t.user, buffer, size, file) : 0; }
	bool Seek(Rml::FileHandle file, long offset, int origin) override { return t.seek ? t.seek(t.user, file, offset, origin) : false; }
	size_t Tell(Rml::FileHandle file) override { return t.tell ? t.tell(t.user, file) : 0; }
	size_t Length(Rml::FileHandle file) override { return t.length ? t.length(t.user, file) : FileInterface::Length(file); }

private:
	rml_file_interface t;
};

class RenderAdapter final : public Rml::RenderInterface {
public:
	explicit RenderAdapter(const rml_render_interface& t) : t(t) {}

	bool Matches(const rml_render_interface& other) const { return std::memcmp(&t, &other, sizeof(t)) == 0; }

	Rml::CompiledGeometryHandle CompileGeometry(Rml::Span<const Rml::Vertex> vertices, Rml::Span<const int> indices) override
	{
		if (!t.compile_geometry)
			return 0;
		rml_vertex_span v = {reinterpret_cast<const rml_vertex*>(vertices.data()), (ptrdiff_t)vertices.size()};
		rml_int_span i = {indices.data(), (ptrdiff_t)indices.size()};
		return t.compile_geometry(t.user, v, i);
	}

	void RenderGeometry(Rml::CompiledGeometryHandle geometry, Rml::Vector2f translation, Rml::TextureHandle texture) override
	{
		if (t.render_geometry)
			t.render_geometry(t.user, geometry, vec(translation), texture);
	}

	void ReleaseGeometry(Rml::CompiledGeometryHandle geometry) override
	{
		if (t.release_geometry)
			t.release_geometry(t.user, geometry);
	}

	Rml::TextureHandle LoadTexture(Rml::Vector2i& texture_dimensions, const Rml::String& source) override
	{
		if (!t.load_texture)
			return 0;
		rml_vector2i dimensions = vec(texture_dimensions);
		Rml::TextureHandle handle = t.load_texture(t.user, &dimensions, view(source));
		texture_dimensions = vec(dimensions);
		return handle;
	}

	Rml::TextureHandle GenerateTexture(Rml::Span<const Rml::byte> source, Rml::Vector2i source_dimensions) override
	{
		if (!t.generate_texture)
			return 0;
		return t.generate_texture(t.user, rml_byte_span{source.data(), (ptrdiff_t)source.size()}, vec(source_dimensions));
	}

	void ReleaseTexture(Rml::TextureHandle texture) override
	{
		if (t.release_texture)
			t.release_texture(t.user, texture);
	}

	void EnableScissorRegion(bool enable) override
	{
		if (t.enable_scissor_region)
			t.enable_scissor_region(t.user, enable);
	}

	void SetScissorRegion(Rml::Rectanglei region) override
	{
		if (t.set_scissor_region)
			t.set_scissor_region(t.user, rml_rectanglei{vec(region.p0), vec(region.p1)});
	}

	void EnableClipMask(bool enable) override
	{
		if (t.enable_clip_mask)
			t.enable_clip_mask(t.user, enable);
	}

	void RenderToClipMask(Rml::ClipMaskOperation operation, Rml::CompiledGeometryHandle geometry, Rml::Vector2f translation) override
	{
		if (t.render_to_clip_mask)
			t.render_to_clip_mask(t.user, (int)operation, geometry, vec(translation));
	}

	void SetTransform(const Rml::Matrix4f* transform) override
	{
		if (t.set_transform)
			t.set_transform(t.user, transform ? transform->data() : nullptr);
	}

	Rml::LayerHandle PushLayer() override { return t.push_layer ? t.push_layer(t.user) : RenderInterface::PushLayer(); }

	void CompositeLayers(Rml::LayerHandle source, Rml::LayerHandle destination, Rml::BlendMode blend_mode,
		Rml::Span<const Rml::CompiledFilterHandle> filters) override
	{
		if (t.composite_layers)
			t.composite_layers(t.user, source, destination, (int)blend_mode, rml_handle_span{filters.data(), (ptrdiff_t)filters.size()});
	}

	void PopLayer() override
	{
		if (t.pop_layer)
			t.pop_layer(t.user);
	}

	Rml::TextureHandle SaveLayerAsTexture() override
	{
		return t.save_layer_as_texture ? t.save_layer_as_texture(t.user) : RenderInterface::SaveLayerAsTexture();
	}

	Rml::CompiledFilterHandle SaveLayerAsMaskImage() override
	{
		return t.save_layer_as_mask_image ? t.save_layer_as_mask_image(t.user) : RenderInterface::SaveLayerAsMaskImage();
	}

	Rml::CompiledFilterHandle CompileFilter(const Rml::String& name, const Rml::Dictionary& parameters) override
	{
		if (!t.compile_filter)
			return RenderInterface::CompileFilter(name, parameters);
		return t.compile_filter(t.user, view(name), reinterpret_cast<const rml_dictionary*>(&parameters));
	}

	void ReleaseFilter(Rml::CompiledFilterHandle filter) override
	{
		if (t.release_filter)
			t.release_filter(t.user, filter);
	}

	Rml::CompiledShaderHandle CompileShader(const Rml::String& name, const Rml::Dictionary& parameters) override
	{
		if (!t.compile_shader)
			return RenderInterface::CompileShader(name, parameters);
		return t.compile_shader(t.user, view(name), reinterpret_cast<const rml_dictionary*>(&parameters));
	}

	void RenderShader(Rml::CompiledShaderHandle shader, Rml::CompiledGeometryHandle geometry, Rml::Vector2f translation,
		Rml::TextureHandle texture) override
	{
		if (t.render_shader)
			t.render_shader(t.user, shader, geometry, vec(translation), texture);
	}

	void ReleaseShader(Rml::CompiledShaderHandle shader) override
	{
		if (t.release_shader)
			t.release_shader(t.user, shader);
	}

private:
	rml_render_interface t;
};

class FontEngineAdapter final : public Rml::FontEngineInterface {
public:
	explicit FontEngineAdapter(const rml_font_engine_interface& t) : t(t) {}

	void Initialize() override
	{
		if (t.initialize)
			t.initialize(t.user);
	}

	void Shutdown() override
	{
		if (t.shutdown)
			t.shutdown(t.user);
	}

	bool LoadFontFace(const Rml::String& file_name, int face_index, bool fallback_face, Rml::Style::FontWeight weight) override
	{
		return t.load_font_face_file ? t.load_font_face_file(t.user, view(file_name), face_index, fallback_face, (int)weight) : false;
	}

	bool LoadFontFace(const Rml::String& file_name, int face_index, const Rml::String& family, Rml::Style::FontStyle style,
		Rml::Style::FontWeight weight, bool fallback_face) override
	{
		if (!t.load_font_face_file_family)
			return false;
		return t.load_font_face_file_family(t.user, view(file_name), face_index, view(family), (int)style, (int)weight, fallback_face);
	}

	bool LoadFontFace(Rml::Span<const Rml::byte> data, int face_index, const Rml::String& family, Rml::Style::FontStyle style,
		Rml::Style::FontWeight weight, bool fallback_face) override
	{
		if (!t.load_font_face_memory)
			return false;
		rml_byte_span bytes = {data.data(), (ptrdiff_t)data.size()};
		return t.load_font_face_memory(t.user, bytes, face_index, view(family), (int)style, (int)weight, fallback_face);
	}

	Rml::FontFaceHandle GetFontFaceHandle(const Rml::String& family, Rml::Style::FontStyle style, Rml::Style::FontWeight weight,
		int size) override
	{
		return t.get_font_face_handle ? t.get_font_face_handle(t.user, view(family), (int)style, (int)weight, size) : 0;
	}

	const Rml::FontMetrics& GetFontMetrics(Rml::FontFaceHandle handle) override
	{
		rml_font_metrics m = {};
		if (t.get_font_metrics)
			t.get_font_metrics(t.user, handle, &m);
		// RmlUi may hold the returned reference across calls, so each face keeps its own stable slot.
		Rml::FontMetrics& slot = faces[handle].metrics;
		slot = Rml::FontMetrics{m.size, m.ascent, m.descent, m.line_spacing, m.x_height, m.underline_position, m.underline_thickness,
			m.has_ellipsis};
		return slot;
	}

	int GetStringWidth(Rml::FontFaceHandle handle, Rml::StringView string, const Rml::TextShapingContext& text_shaping_context,
		Rml::Character prior_character) override
	{
		if (!t.get_string_width)
			return 0;
		rml_text_shaping_context s = shaping(text_shaping_context);
		return t.get_string_width(t.user, handle, view(string), &s, (uint32_t)prior_character);
	}

	int GenerateString(Rml::RenderManager& render_manager, Rml::FontFaceHandle face_handle, Rml::FontEffectsHandle font_effects_handle,
		Rml::StringView string, Rml::Vector2f position, Rml::ColourbPremultiplied colour, float opacity,
		const Rml::TextShapingContext& text_shaping_context, Rml::TexturedMeshList& mesh_list) override
	{
		if (!t.generate_string)
			return 0;
		rml_text_shaping_context s = shaping(text_shaping_context);
		return t.generate_string(t.user, reinterpret_cast<rml_render_manager*>(&render_manager), face_handle, font_effects_handle, view(string),
			vec(position), rml_colourb{colour.red, colour.green, colour.blue, colour.alpha}, opacity, &s,
			reinterpret_cast<rml_mesh_list*>(&mesh_list));
	}

	int GetVersion(Rml::FontFaceHandle handle) override
	{
		const int version = t.get_version ? t.get_version(t.user, handle) : 0;
		auto& face = faces[handle];
		if (face.user_version != version)
		{
			face.user_version = version;
			++face.geometry_version;
		}
		return static_cast<int>(face.geometry_version);
	}

	void InvalidateGeometry()
	{
		for (auto& face : faces)
			++face.second.geometry_version;
	}

	void ReleaseFontResources() override
	{
		if (t.release_font_resources)
			t.release_font_resources(t.user);
	}

private:
	struct FontFace {
		Rml::FontMetrics metrics;
		int user_version = 0;
		unsigned int geometry_version = 0;
	};

	rml_font_engine_interface t;
	std::unordered_map<Rml::FontFaceHandle, FontFace> faces;
};

class EventListenerAdapter;

int listener_call_depth = 0;
std::vector<EventListenerAdapter*> deferred_listener_deletions;

void DeleteDeferredListeners();

struct ListenerCallScope {
	ListenerCallScope() { ++listener_call_depth; }
	~ListenerCallScope()
	{
		--listener_call_depth;
		DeleteDeferredListeners();
	}
};

// Tracks where it is attached, so that destroying it detaches it from every element first.
class EventListenerAdapter final : public Rml::EventListener {
public:
	explicit EventListenerAdapter(const rml_event_listener_callbacks& t) : t(t) {}

	~EventListenerAdapter()
	{
		while (!attachments.empty())
		{
			Attachment a = attachments.back();
			if (Rml::Element* element = a.element.get())
				Remove(element, a.event, a.in_capture_phase);
			else
				attachments.pop_back();
		}
	}

	void Destroy()
	{
		if (destroyed)
			return;
		destroyed = true;
		if (listener_call_depth > 1)
		{
			t = {};
			deferred_listener_deletions.push_back(this);
		}
		else
			delete this;
	}

	void Add(Rml::Element* element, const Rml::String& event, bool in_capture_phase)
	{
		for (const Attachment& a : attachments)
			if (a.element == element && a.event == event && a.in_capture_phase == in_capture_phase)
				return;
		attachments.push_back(Attachment{element->GetObserverPtr(), event, in_capture_phase});
		element->AddEventListener(event, this, in_capture_phase);
	}

	void Remove(Rml::Element* element, const Rml::String& event, bool in_capture_phase)
	{
		for (auto it = attachments.begin(); it != attachments.end(); ++it)
		{
			if (it->element == element && it->event == event && it->in_capture_phase == in_capture_phase)
			{
				attachments.erase(it);
				removing = true;
				element->RemoveEventListener(event, this, in_capture_phase);
				removing = false;
				NotifyDetach(element);
				return;
			}
		}
	}

	void ProcessEvent(Rml::Event& e) override
	{
		if (t.process_event)
			t.process_event(t.user, reinterpret_cast<rml_event*>(&e));
	}

	void OnAttach(Rml::Element* element) override
	{
		if (t.on_attach)
			t.on_attach(t.user, el(element));
	}

	void OnDetach(Rml::Element* element) override
	{
		if (removing)
			return;

		auto it = std::find_if(attachments.begin(), attachments.end(),
			[element](const Attachment& a) { return a.element == element; });
		if (it == attachments.end())
			return;
		attachments.erase(it);
		NotifyDetach(element);
	}

private:
	void NotifyDetach(Rml::Element* element)
	{
		if (t.on_detach)
			t.on_detach(t.user, el(element));
	}

	struct Attachment {
		Rml::ObserverPtr<Rml::Element> element;
		Rml::String event;
		bool in_capture_phase;
	};

	rml_event_listener_callbacks t;
	std::vector<Attachment> attachments;
	bool removing = false;
	bool destroyed = false;
};

void DeleteDeferredListeners()
{
	if (listener_call_depth > 0 || deferred_listener_deletions.empty())
		return;
	ListenerCallScope scope;
	while (!deferred_listener_deletions.empty())
	{
		EventListenerAdapter* listener = deferred_listener_deletions.back();
		deferred_listener_deletions.pop_back();
		delete listener;
	}
}

EventListenerAdapter* listener_adapter(rml_event_listener* listener)
{
	return reinterpret_cast<EventListenerAdapter*>(listener);
}

// A callback texture source that can drop the textures it generated, which RmlUi requires
// before its render managers are destroyed in Rml::Shutdown().
class TextureSourceAdapter {
public:
	TextureSourceAdapter(rml_texture_callback callback, void* user) : callback(callback), user(user), source(MakeFunction()) {}

	Rml::Texture GetTexture(Rml::RenderManager& render_manager) const { return source.GetTexture(render_manager); }

	void ReleaseTextures(Rml::RenderManager* render_manager, Rml::TexturedMeshList* meshes)
	{
		if (auto* font_engine = dynamic_cast<FontEngineAdapter*>(Rml::GetFontEngineInterface()))
			font_engine->InvalidateGeometry();
		Rml::CallbackTextureSource previous(std::move(source));
		source = Rml::CallbackTextureSource(MakeFunction());
		if (render_manager && meshes && !meshes->empty())
		{
			const Rml::Texture previous_texture = previous.GetTexture(*render_manager);
			for (auto& mesh : *meshes)
			{
				if (mesh.texture == previous_texture)
					mesh.texture = source.GetTexture(*render_manager);
			}
		}
	}

private:
	Rml::CallbackTextureFunction MakeFunction() const
	{
		rml_texture_callback cb = callback;
		void* u = user;
		return [cb, u](const Rml::CallbackTextureInterface& texture_interface) {
			auto* texture = const_cast<Rml::CallbackTextureInterface*>(&texture_interface);
			return cb(u, reinterpret_cast<rml_callback_texture*>(texture));
		};
	}

	rml_texture_callback callback;
	void* user;
	Rml::CallbackTextureSource source;
};

// Adapters handed to RmlUi. They must outlive Rml::Shutdown(), so they are freed by rml_shutdown().
struct Adapters {
	std::unique_ptr<SystemAdapter> system;
	std::unique_ptr<FileAdapter> file;
	std::unique_ptr<FontEngineAdapter> font_engine;
	std::vector<std::unique_ptr<RenderAdapter>> render;

	// Contexts sharing one interface table share one adapter, and so one render manager.
	RenderAdapter* RenderFor(const rml_render_interface& table)
	{
		for (auto& adapter : render)
			if (adapter->Matches(table))
				return adapter.get();
		render.push_back(std::make_unique<RenderAdapter>(table));
		return render.back().get();
	}
};

Adapters& adapters()
{
	static Adapters instance;
	return instance;
}

} // namespace

extern "C" {

// ---- Core -------------------------------------------------------------------

void rml_set_system_interface(const rml_system_interface* iface)
{
	ListenerCallScope scope;
	auto& a = adapters();
	auto next = iface ? std::make_unique<SystemAdapter>(*iface) : nullptr;
	Rml::SetSystemInterface(next.get());
	a.system = std::move(next);
}

void rml_set_file_interface(const rml_file_interface* iface)
{
	ListenerCallScope scope;
	auto& a = adapters();
	auto next = iface ? std::make_unique<FileAdapter>(*iface) : nullptr;
	Rml::SetFileInterface(next.get());
	a.file = std::move(next);
}

void rml_set_font_engine_interface(const rml_font_engine_interface* iface)
{
	ListenerCallScope scope;
	auto& a = adapters();
	auto next = iface ? std::make_unique<FontEngineAdapter>(*iface) : nullptr;
	Rml::SetFontEngineInterface(next.get());
	a.font_engine = std::move(next);
}

void rml_set_render_interface(const rml_render_interface* iface)
{
	ListenerCallScope scope;
	Rml::SetRenderInterface(iface ? adapters().RenderFor(*iface) : nullptr);
}

bool rml_initialise(void)
{
	ListenerCallScope scope;
	return Rml::Initialise();
}

void rml_shutdown(void)
{
	ListenerCallScope scope;
	Rml::Shutdown();
	auto& a = adapters();
	a.system.reset();
	a.file.reset();
	a.font_engine.reset();
	a.render.clear();
}

void rml_get_version(rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	sink_string(sink, user, Rml::GetVersion());
}

bool rml_has_freetype_font_engine(void)
{
	ListenerCallScope scope;
#ifdef RMLUI_FONT_ENGINE_FREETYPE
	return true;
#else
	return false;
#endif
}

void rml_log_message(int type, rml_string message)
{
	ListenerCallScope scope;
	Rml::Log::Message(static_cast<Rml::Log::Type>(type), "%s", str(message).c_str());
}

rml_context* rml_create_context(rml_string name, rml_vector2i dimensions, const rml_render_interface* render_iface)
{
	ListenerCallScope scope;
	Rml::RenderInterface* render = render_iface ? adapters().RenderFor(*render_iface) : nullptr;
	return reinterpret_cast<rml_context*>(Rml::CreateContext(str(name), vec(dimensions), render));
}

bool rml_remove_context(rml_string name)
{
	ListenerCallScope scope;
	return Rml::RemoveContext(str(name));
}

rml_context* rml_get_context(rml_string name)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_context*>(Rml::GetContext(str(name)));
}

rml_context* rml_get_context_by_index(int index)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_context*>(Rml::GetContext(index));
}

int rml_get_num_contexts(void)
{
	ListenerCallScope scope;
	return Rml::GetNumContexts();
}

bool rml_load_font_face(rml_string file_path, bool fallback_face, int weight, int face_index)
{
	ListenerCallScope scope;
	return Rml::LoadFontFace(str(file_path), fallback_face, (Rml::Style::FontWeight)weight, face_index);
}

bool rml_load_font_face_family(rml_string file_path, rml_string family, int style, int weight, bool fallback_face, int face_index)
{
	ListenerCallScope scope;
	return Rml::LoadFontFace(str(file_path), str(family), (Rml::Style::FontStyle)style, (Rml::Style::FontWeight)weight, fallback_face,
		face_index);
}

bool rml_load_font_face_memory(rml_byte_span data, rml_string family, int style, int weight, bool fallback_face, int face_index)
{
	ListenerCallScope scope;
	Rml::Span<const Rml::byte> bytes(data.data, (size_t)data.len);
	return Rml::LoadFontFace(bytes, str(family), (Rml::Style::FontStyle)style, (Rml::Style::FontWeight)weight, fallback_face, face_index);
}

int rml_register_event_type(rml_string type, bool interruptible, bool bubbles, int default_action_phase)
{
	ListenerCallScope scope;
	return (int)Rml::RegisterEventType(str(type), interruptible, bubbles, (Rml::DefaultActionPhase)default_action_phase);
}

void rml_release_textures(void)
{
	ListenerCallScope scope;
	Rml::ReleaseTextures();
}

bool rml_release_texture(rml_string source)
{
	ListenerCallScope scope;
	return Rml::ReleaseTexture(str(source));
}

void rml_release_compiled_geometry(void)
{
	ListenerCallScope scope;
	Rml::ReleaseCompiledGeometry();
}

void rml_release_font_resources(void)
{
	ListenerCallScope scope;
	Rml::ReleaseFontResources();
}

// ---- Context ----------------------------------------------------------------

rml_string rml_context_get_name(rml_context* c)
{
	ListenerCallScope scope;
	return view(ctx(c)->GetName());
}

void rml_context_set_dimensions(rml_context* c, rml_vector2i dimensions)
{
	ListenerCallScope scope;
	ctx(c)->SetDimensions(vec(dimensions));
}

rml_vector2i rml_context_get_dimensions(rml_context* c)
{
	ListenerCallScope scope;
	return vec(ctx(c)->GetDimensions());
}

void rml_context_set_density_independent_pixel_ratio(rml_context* c, float ratio)
{
	ListenerCallScope scope;
	ctx(c)->SetDensityIndependentPixelRatio(ratio);
}

float rml_context_get_density_independent_pixel_ratio(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->GetDensityIndependentPixelRatio();
}

bool rml_context_update(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->Update();
}

bool rml_context_render(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->Render();
}

rml_document* rml_context_create_document(rml_context* c, rml_string instancer_name)
{
	ListenerCallScope scope;
	return doc(ctx(c)->CreateDocument(instancer_name.len > 0 ? str(instancer_name) : Rml::String("body")));
}

rml_document* rml_context_load_document(rml_context* c, rml_string document_path)
{
	ListenerCallScope scope;
	return doc(ctx(c)->LoadDocument(str(document_path)));
}

rml_document* rml_context_load_document_from_memory(rml_context* c, rml_string document_rml, rml_string source_url)
{
	ListenerCallScope scope;
	Rml::String url = source_url.len > 0 ? str(source_url) : Rml::String("[document from memory]");
	return doc(ctx(c)->LoadDocumentFromMemory(str(document_rml), url));
}

void rml_context_unload_document(rml_context* c, rml_document* document)
{
	ListenerCallScope scope;
	ctx(c)->UnloadDocument(doc(document));
}

void rml_context_unload_all_documents(rml_context* c)
{
	ListenerCallScope scope;
	ctx(c)->UnloadAllDocuments();
}

void rml_context_enable_mouse_cursor(rml_context* c, bool enable)
{
	ListenerCallScope scope;
	ctx(c)->EnableMouseCursor(enable);
}

void rml_context_activate_theme(rml_context* c, rml_string theme_name, bool activate)
{
	ListenerCallScope scope;
	ctx(c)->ActivateTheme(str(theme_name), activate);
}

bool rml_context_is_theme_active(rml_context* c, rml_string theme_name)
{
	ListenerCallScope scope;
	return ctx(c)->IsThemeActive(str(theme_name));
}

rml_document* rml_context_get_document(rml_context* c, rml_string id)
{
	ListenerCallScope scope;
	return doc(ctx(c)->GetDocument(str(id)));
}

rml_document* rml_context_get_document_by_index(rml_context* c, int index)
{
	ListenerCallScope scope;
	return doc(ctx(c)->GetDocument(index));
}

int rml_context_get_num_documents(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->GetNumDocuments();
}

rml_element* rml_context_get_hover_element(rml_context* c)
{
	ListenerCallScope scope;
	return el(ctx(c)->GetHoverElement());
}

rml_element* rml_context_get_focus_element(rml_context* c)
{
	ListenerCallScope scope;
	return el(ctx(c)->GetFocusElement());
}

rml_element* rml_context_get_root_element(rml_context* c)
{
	ListenerCallScope scope;
	return el(ctx(c)->GetRootElement());
}

rml_element* rml_context_get_element_at_point(rml_context* c, rml_vector2f point)
{
	ListenerCallScope scope;
	return el(ctx(c)->GetElementAtPoint(vec(point)));
}

void rml_context_pull_document_to_front(rml_context* c, rml_document* document)
{
	ListenerCallScope scope;
	ctx(c)->PullDocumentToFront(doc(document));
}

void rml_context_push_document_to_back(rml_context* c, rml_document* document)
{
	ListenerCallScope scope;
	ctx(c)->PushDocumentToBack(doc(document));
}

void rml_context_unfocus_document(rml_context* c, rml_document* document)
{
	ListenerCallScope scope;
	ctx(c)->UnfocusDocument(doc(document));
}

void rml_context_add_event_listener(rml_context* c, rml_string ev, rml_event_listener* listener, bool in_capture_phase)
{
	ListenerCallScope scope;
	// Rml::Context::AddEventListener adds to the root element; do the same so the listener can track it.
	listener_adapter(listener)->Add(ctx(c)->GetRootElement(), str(ev), in_capture_phase);
}

void rml_context_remove_event_listener(rml_context* c, rml_string ev, rml_event_listener* listener, bool in_capture_phase)
{
	ListenerCallScope scope;
	listener_adapter(listener)->Remove(ctx(c)->GetRootElement(), str(ev), in_capture_phase);
}

bool rml_context_process_key_down(rml_context* c, int key_identifier, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessKeyDown((Rml::Input::KeyIdentifier)key_identifier, key_modifier_state);
}

bool rml_context_process_key_up(rml_context* c, int key_identifier, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessKeyUp((Rml::Input::KeyIdentifier)key_identifier, key_modifier_state);
}

bool rml_context_process_text_input_character(rml_context* c, uint32_t character)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessTextInput((Rml::Character)character);
}

bool rml_context_process_text_input(rml_context* c, rml_string text)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessTextInput(str(text));
}

bool rml_context_process_mouse_move(rml_context* c, int x, int y, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessMouseMove(x, y, key_modifier_state);
}

bool rml_context_process_mouse_button_down(rml_context* c, int button_index, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessMouseButtonDown(button_index, key_modifier_state);
}

bool rml_context_process_mouse_button_up(rml_context* c, int button_index, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessMouseButtonUp(button_index, key_modifier_state);
}

bool rml_context_process_mouse_wheel(rml_context* c, rml_vector2f wheel_delta, int key_modifier_state)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessMouseWheel(vec(wheel_delta), key_modifier_state);
}

bool rml_context_process_mouse_leave(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->ProcessMouseLeave();
}

bool rml_context_is_mouse_interacting(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->IsMouseInteracting();
}

void rml_context_request_next_update(rml_context* c, double delay)
{
	ListenerCallScope scope;
	ctx(c)->RequestNextUpdate(delay);
}

double rml_context_get_next_update_delay(rml_context* c)
{
	ListenerCallScope scope;
	return ctx(c)->GetNextUpdateDelay();
}

// ---- Element ----------------------------------------------------------------

void rml_element_set_class(rml_element* e, rml_string class_name, bool activate)
{
	ListenerCallScope scope;
	el(e)->SetClass(str(class_name), activate);
}

bool rml_element_is_class_set(rml_element* e, rml_string class_name)
{
	ListenerCallScope scope;
	return el(e)->IsClassSet(str(class_name));
}

void rml_element_set_class_names(rml_element* e, rml_string class_names)
{
	ListenerCallScope scope;
	el(e)->SetClassNames(str(class_names));
}

void rml_element_get_class_names(rml_element* e, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	sink_string(sink, user, el(e)->GetClassNames());
}

void rml_element_get_address(rml_element* e, bool include_pseudo_classes, bool include_parents, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	sink_string(sink, user, el(e)->GetAddress(include_pseudo_classes, include_parents));
}

bool rml_element_set_property(rml_element* e, rml_string name, rml_string value)
{
	ListenerCallScope scope;
	return el(e)->SetProperty(str(name), str(value));
}

void rml_element_remove_property(rml_element* e, rml_string name)
{
	ListenerCallScope scope;
	el(e)->RemoveProperty(str(name));
}

bool rml_element_get_property(rml_element* e, rml_string name, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	const Rml::Property* property = el(e)->GetProperty(str(name));
	if (!property)
		return false;
	sink_string(sink, user, property->ToString());
	return true;
}

bool rml_element_get_local_property(rml_element* e, rml_string name, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	const Rml::Property* property = el(e)->GetLocalProperty(str(name));
	if (!property)
		return false;
	sink_string(sink, user, property->ToString());
	return true;
}

void rml_element_set_pseudo_class(rml_element* e, rml_string pseudo_class, bool activate)
{
	ListenerCallScope scope;
	el(e)->SetPseudoClass(str(pseudo_class), activate);
}

bool rml_element_is_pseudo_class_set(rml_element* e, rml_string pseudo_class)
{
	ListenerCallScope scope;
	return el(e)->IsPseudoClassSet(str(pseudo_class));
}

void rml_element_set_attribute(rml_element* e, rml_string name, rml_string value)
{
	ListenerCallScope scope;
	el(e)->SetAttribute(str(name), str(value));
}

bool rml_element_get_attribute(rml_element* e, rml_string name, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	const Rml::Variant* value = el(e)->GetAttribute(str(name));
	if (!value)
		return false;
	sink_string(sink, user, value->Get<Rml::String>());
	return true;
}

bool rml_element_has_attribute(rml_element* e, rml_string name)
{
	ListenerCallScope scope;
	return el(e)->HasAttribute(str(name));
}

void rml_element_remove_attribute(rml_element* e, rml_string name)
{
	ListenerCallScope scope;
	el(e)->RemoveAttribute(str(name));
}

int rml_element_get_num_attributes(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetNumAttributes();
}

rml_string rml_element_get_tag_name(rml_element* e)
{
	ListenerCallScope scope;
	return view(el(e)->GetTagName());
}

rml_string rml_element_get_id(rml_element* e)
{
	ListenerCallScope scope;
	return view(el(e)->GetId());
}

void rml_element_set_id(rml_element* e, rml_string id)
{
	ListenerCallScope scope;
	el(e)->SetId(str(id));
}

bool rml_element_is_visible(rml_element* e, bool include_ancestors)
{
	ListenerCallScope scope;
	return el(e)->IsVisible(include_ancestors);
}

float rml_element_get_z_index(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetZIndex();
}

rml_vector2f rml_element_get_absolute_offset(rml_element* e, int box_area)
{
	ListenerCallScope scope;
	return vec(el(e)->GetAbsoluteOffset((Rml::BoxArea)box_area));
}

rml_vector2f rml_element_get_relative_offset(rml_element* e, int box_area)
{
	ListenerCallScope scope;
	return vec(el(e)->GetRelativeOffset((Rml::BoxArea)box_area));
}

float rml_element_get_absolute_left(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetAbsoluteLeft();
}

float rml_element_get_absolute_top(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetAbsoluteTop();
}

float rml_element_get_client_left(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetClientLeft();
}

float rml_element_get_client_top(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetClientTop();
}

float rml_element_get_client_width(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetClientWidth();
}

float rml_element_get_client_height(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetClientHeight();
}

rml_element* rml_element_get_offset_parent(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetOffsetParent());
}

float rml_element_get_offset_left(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetOffsetLeft();
}

float rml_element_get_offset_top(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetOffsetTop();
}

float rml_element_get_offset_width(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetOffsetWidth();
}

float rml_element_get_offset_height(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetOffsetHeight();
}

float rml_element_get_scroll_left(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetScrollLeft();
}

void rml_element_set_scroll_left(rml_element* e, float scroll_left)
{
	ListenerCallScope scope;
	el(e)->SetScrollLeft(scroll_left);
}

float rml_element_get_scroll_top(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetScrollTop();
}

void rml_element_set_scroll_top(rml_element* e, float scroll_top)
{
	ListenerCallScope scope;
	el(e)->SetScrollTop(scroll_top);
}

float rml_element_get_scroll_width(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetScrollWidth();
}

float rml_element_get_scroll_height(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->GetScrollHeight();
}

rml_context* rml_element_get_context(rml_element* e)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_context*>(el(e)->GetContext());
}

rml_document* rml_element_get_owner_document(rml_element* e)
{
	ListenerCallScope scope;
	return doc(el(e)->GetOwnerDocument());
}

rml_element* rml_element_get_parent_node(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetParentNode());
}

rml_element* rml_element_closest(rml_element* e, rml_string selectors)
{
	ListenerCallScope scope;
	return el(el(e)->Closest(str(selectors)));
}

rml_element* rml_element_get_next_sibling(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetNextSibling());
}

rml_element* rml_element_get_previous_sibling(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetPreviousSibling());
}

rml_element* rml_element_get_first_child(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetFirstChild());
}

rml_element* rml_element_get_last_child(rml_element* e)
{
	ListenerCallScope scope;
	return el(el(e)->GetLastChild());
}

rml_element* rml_element_get_child(rml_element* e, int index)
{
	ListenerCallScope scope;
	return el(el(e)->GetChild(index));
}

int rml_element_get_num_children(rml_element* e, bool include_non_dom_elements)
{
	ListenerCallScope scope;
	return el(e)->GetNumChildren(include_non_dom_elements);
}

bool rml_element_has_child_nodes(rml_element* e)
{
	ListenerCallScope scope;
	return el(e)->HasChildNodes();
}

void rml_element_get_inner_rml(rml_element* e, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	sink_string(sink, user, el(e)->GetInnerRML());
}

void rml_element_set_inner_rml(rml_element* e, rml_string rml)
{
	ListenerCallScope scope;
	el(e)->SetInnerRML(str(rml));
}

bool rml_element_focus(rml_element* e, bool focus_visible)
{
	ListenerCallScope scope;
	return el(e)->Focus(focus_visible);
}

void rml_element_blur(rml_element* e)
{
	ListenerCallScope scope;
	el(e)->Blur();
}

void rml_element_click(rml_element* e)
{
	ListenerCallScope scope;
	el(e)->Click();
}

void rml_element_add_event_listener(rml_element* e, rml_string ev, rml_event_listener* listener, bool in_capture_phase)
{
	ListenerCallScope scope;
	listener_adapter(listener)->Add(el(e), str(ev), in_capture_phase);
}

void rml_element_remove_event_listener(rml_element* e, rml_string ev, rml_event_listener* listener, bool in_capture_phase)
{
	ListenerCallScope scope;
	listener_adapter(listener)->Remove(el(e), str(ev), in_capture_phase);
}

bool rml_element_dispatch_event(rml_element* e, rml_string type)
{
	ListenerCallScope scope;
	return el(e)->DispatchEvent(str(type), Rml::Dictionary());
}

bool rml_element_dispatch_event_with_flags(rml_element* e, rml_string type, bool interruptible, bool bubbles)
{
	ListenerCallScope scope;
	return el(e)->DispatchEvent(str(type), Rml::Dictionary(), interruptible, bubbles);
}

void rml_element_scroll_into_view(rml_element* e, bool align_with_top)
{
	ListenerCallScope scope;
	el(e)->ScrollIntoView(align_with_top);
}

rml_element* rml_element_append_child(rml_element* e, rml_element* child, bool dom_element)
{
	ListenerCallScope scope;
	return el(el(e)->AppendChild(Rml::ElementPtr(el(child)), dom_element));
}

rml_element* rml_element_insert_before(rml_element* e, rml_element* child, rml_element* adjacent_element)
{
	ListenerCallScope scope;
	return el(el(e)->InsertBefore(Rml::ElementPtr(el(child)), el(adjacent_element)));
}

bool rml_element_remove_child(rml_element* e, rml_element* child)
{
	ListenerCallScope scope;
	return (bool)el(e)->RemoveChild(el(child));
}

rml_element* rml_element_get_element_by_id(rml_element* e, rml_string id)
{
	ListenerCallScope scope;
	return el(el(e)->GetElementById(str(id)));
}

void rml_element_get_elements_by_tag_name(rml_element* e, rml_string tag, rml_element_sink sink, void* user)
{
	ListenerCallScope scope;
	Rml::ElementList elements;
	el(e)->GetElementsByTagName(elements, str(tag));
	sink_elements(sink, user, elements);
}

void rml_element_get_elements_by_class_name(rml_element* e, rml_string class_name, rml_element_sink sink, void* user)
{
	ListenerCallScope scope;
	Rml::ElementList elements;
	el(e)->GetElementsByClassName(elements, str(class_name));
	sink_elements(sink, user, elements);
}

rml_element* rml_element_query_selector(rml_element* e, rml_string selector)
{
	ListenerCallScope scope;
	return el(el(e)->QuerySelector(str(selector)));
}

void rml_element_query_selector_all(rml_element* e, rml_string selector, rml_element_sink sink, void* user)
{
	ListenerCallScope scope;
	Rml::ElementList elements;
	el(e)->QuerySelectorAll(elements, str(selector));
	sink_elements(sink, user, elements);
}

bool rml_element_matches(rml_element* e, rml_string selector)
{
	ListenerCallScope scope;
	return el(e)->Matches(str(selector));
}

bool rml_element_contains(rml_element* e, rml_element* other)
{
	ListenerCallScope scope;
	return el(e)->Contains(el(other));
}

void rml_element_release(rml_element* e)
{
	ListenerCallScope scope;
	Rml::ElementPtr owned(el(e));
}

rml_document* rml_element_as_document(rml_element* e)
{
	ListenerCallScope scope;
	return doc(rmlui_dynamic_cast<Rml::ElementDocument*>(el(e)));
}

// ---- Document ---------------------------------------------------------------

rml_element* rml_document_as_element(rml_document* d)
{
	ListenerCallScope scope;
	return el(static_cast<Rml::Element*>(doc(d)));
}

rml_context* rml_document_get_context(rml_document* d)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_context*>(doc(d)->GetContext());
}

void rml_document_set_title(rml_document* d, rml_string title)
{
	ListenerCallScope scope;
	doc(d)->SetTitle(str(title));
}

rml_string rml_document_get_title(rml_document* d)
{
	ListenerCallScope scope;
	return view(doc(d)->GetTitle());
}

rml_string rml_document_get_source_url(rml_document* d)
{
	ListenerCallScope scope;
	return view(doc(d)->GetSourceURL());
}

void rml_document_reload_style_sheet(rml_document* d)
{
	ListenerCallScope scope;
	doc(d)->ReloadStyleSheet();
}

void rml_document_pull_to_front(rml_document* d)
{
	ListenerCallScope scope;
	doc(d)->PullToFront();
}

void rml_document_push_to_back(rml_document* d)
{
	ListenerCallScope scope;
	doc(d)->PushToBack();
}

void rml_document_show(rml_document* d, int modal_flag, int focus_flag, int scroll_flag)
{
	ListenerCallScope scope;
	doc(d)->Show((Rml::ModalFlag)modal_flag, (Rml::FocusFlag)focus_flag, (Rml::ScrollFlag)scroll_flag);
}

void rml_document_hide(rml_document* d)
{
	ListenerCallScope scope;
	doc(d)->Hide();
}

void rml_document_close(rml_document* d)
{
	ListenerCallScope scope;
	doc(d)->Close();
}

rml_element* rml_document_create_element(rml_document* d, rml_string name)
{
	ListenerCallScope scope;
	return el(doc(d)->CreateElement(str(name)).release());
}

rml_element* rml_document_create_text_node(rml_document* d, rml_string text)
{
	ListenerCallScope scope;
	return el(doc(d)->CreateTextNode(str(text)).release());
}

bool rml_document_is_modal(rml_document* d)
{
	ListenerCallScope scope;
	return doc(d)->IsModal();
}

// ---- Event ------------------------------------------------------------------

rml_event_listener* rml_event_listener_create(const rml_event_listener_callbacks* callbacks)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_event_listener*>(new EventListenerAdapter(*callbacks));
}

void rml_event_listener_destroy(rml_event_listener* listener)
{
	ListenerCallScope scope;
	listener_adapter(listener)->Destroy();
}

rml_string rml_event_get_type(rml_event* e)
{
	ListenerCallScope scope;
	return view(event(e)->GetType());
}

int rml_event_get_id(rml_event* e)
{
	ListenerCallScope scope;
	return (int)event(e)->GetId();
}

int rml_event_get_phase(rml_event* e)
{
	ListenerCallScope scope;
	return (int)event(e)->GetPhase();
}

rml_element* rml_event_get_current_element(rml_event* e)
{
	ListenerCallScope scope;
	return el(event(e)->GetCurrentElement());
}

rml_element* rml_event_get_target_element(rml_event* e)
{
	ListenerCallScope scope;
	return el(event(e)->GetTargetElement());
}

void rml_event_stop_propagation(rml_event* e)
{
	ListenerCallScope scope;
	event(e)->StopPropagation();
}

void rml_event_stop_immediate_propagation(rml_event* e)
{
	ListenerCallScope scope;
	event(e)->StopImmediatePropagation();
}

bool rml_event_is_interruptible(rml_event* e)
{
	ListenerCallScope scope;
	return event(e)->IsInterruptible();
}

bool rml_event_is_propagating(rml_event* e)
{
	ListenerCallScope scope;
	return event(e)->IsPropagating();
}

bool rml_event_is_immediate_propagating(rml_event* e)
{
	ListenerCallScope scope;
	return event(e)->IsImmediatePropagating();
}

rml_vector2f rml_event_get_unprojected_mouse_screen_pos(rml_event* e)
{
	ListenerCallScope scope;
	return vec(event(e)->GetUnprojectedMouseScreenPos());
}

bool rml_event_has_parameter(rml_event* e, rml_string key)
{
	ListenerCallScope scope;
	return find(event(e)->GetParameters(), key) != nullptr;
}

int rml_event_get_parameter_int(rml_event* e, rml_string key, int default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(event(e)->GetParameters(), key);
	return value ? value->Get<int>(default_value) : default_value;
}

float rml_event_get_parameter_float(rml_event* e, rml_string key, float default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(event(e)->GetParameters(), key);
	return value ? value->Get<float>(default_value) : default_value;
}

bool rml_event_get_parameter_bool(rml_event* e, rml_string key, bool default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(event(e)->GetParameters(), key);
	return value ? value->Get<bool>(default_value) : default_value;
}

bool rml_event_get_parameter_string(rml_event* e, rml_string key, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(event(e)->GetParameters(), key);
	if (!value)
		return false;
	sink_string(sink, user, value->Get<Rml::String>());
	return true;
}

// ---- Dictionary -------------------------------------------------------------

bool rml_dictionary_has(const rml_dictionary* d, rml_string key)
{
	ListenerCallScope scope;
	return find(*dict(d), key) != nullptr;
}

int rml_dictionary_get_int(const rml_dictionary* d, rml_string key, int default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	return value ? value->Get<int>(default_value) : default_value;
}

float rml_dictionary_get_float(const rml_dictionary* d, rml_string key, float default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	return value ? value->Get<float>(default_value) : default_value;
}

bool rml_dictionary_get_bool(const rml_dictionary* d, rml_string key, bool default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	return value ? value->Get<bool>(default_value) : default_value;
}

rml_vector2f rml_dictionary_get_vector2f(const rml_dictionary* d, rml_string key, rml_vector2f default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	return value ? vec(value->Get<Rml::Vector2f>(vec(default_value))) : default_value;
}

rml_colourb rml_dictionary_get_colourb(const rml_dictionary* d, rml_string key, rml_colourb default_value)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	if (!value)
		return default_value;
	Rml::Colourb fallback(default_value.r, default_value.g, default_value.b, default_value.a);
	Rml::ColourbPremultiplied c = value->Get<Rml::Colourb>(fallback).ToPremultiplied();
	return rml_colourb{c.red, c.green, c.blue, c.alpha};
}

bool rml_dictionary_get_string(const rml_dictionary* d, rml_string key, rml_string_sink sink, void* user)
{
	ListenerCallScope scope;
	const Rml::Variant* value = find(*dict(d), key);
	if (!value)
		return false;
	sink_string(sink, user, value->Get<Rml::String>());
	return true;
}

// ---- Font engine helpers ------------------------------------------------------

rml_texture_source* rml_texture_source_create(rml_texture_callback callback, void* user)
{
	ListenerCallScope scope;
	return reinterpret_cast<rml_texture_source*>(new TextureSourceAdapter(callback, user));
}

void rml_texture_source_release_textures(rml_texture_source* source, rml_render_manager* render_manager, rml_mesh_list* meshes)
{
	ListenerCallScope scope;
	reinterpret_cast<TextureSourceAdapter*>(source)->ReleaseTextures(reinterpret_cast<Rml::RenderManager*>(render_manager),
		reinterpret_cast<Rml::TexturedMeshList*>(meshes));
}

void rml_texture_source_destroy(rml_texture_source* source)
{
	ListenerCallScope scope;
	delete reinterpret_cast<TextureSourceAdapter*>(source);
}

bool rml_callback_texture_generate(rml_callback_texture* texture, rml_byte_span source, rml_vector2i dimensions)
{
	ListenerCallScope scope;
	const auto* texture_interface = reinterpret_cast<const Rml::CallbackTextureInterface*>(texture);
	return texture_interface->GenerateTexture(Rml::Span<const Rml::byte>(source.data, (size_t)source.len), vec(dimensions));
}

void rml_mesh_list_add(rml_mesh_list* list, rml_render_manager* render_manager, rml_texture_source* texture, rml_vertex_span vertices,
	rml_int_span indices)
{
	ListenerCallScope scope;
	auto& meshes = *reinterpret_cast<Rml::TexturedMeshList*>(list);
	Rml::TexturedMesh textured;
	const auto* first_vertex = reinterpret_cast<const Rml::Vertex*>(vertices.data);
	textured.mesh.vertices.assign(first_vertex, first_vertex + vertices.len);
	textured.mesh.indices.assign(indices.data, indices.data + indices.len);
	if (texture)
		textured.texture = reinterpret_cast<TextureSourceAdapter*>(texture)->GetTexture(*reinterpret_cast<Rml::RenderManager*>(render_manager));
	meshes.push_back(std::move(textured));
}

} // extern "C"
