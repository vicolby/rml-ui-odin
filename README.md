# rml-ui-odin

Odin bindings for [RmlUi](https://github.com/mikke89/RmlUi), the C++ HTML/CSS user interface library.

- **Bound version: RmlUi 6.3** (tag `6.3`, commit `ba95ffe8`), vendored as a git submodule in `vendor/RmlUi`.
- Covers the core needed to run a UI: initialisation, contexts, documents, the DOM, events and input,
  and the interfaces an application implements (system, file, render and font engine) as plain Odin procedures.
- Ships a headless software renderer and a fixed-metric font engine, so documents can be rendered and
  checked pixel by pixel without a window, GPU or font files.
- Tested on macOS (arm64) and Linux (x86-64 and arm64).

## Layout

| Path | What it is |
| --- | --- |
| `rmlui/` | The Odin package (`package rmlui`). `foreign.odin` holds every foreign declaration. |
| `shim/rmlui_c.h`, `shim/rmlui_c.cpp` | The C API over RmlUi's C++ API that the Odin package calls. |
| `backends/headless/` | `Software_Renderer` (a `Render_Interface`) and `Box_Font` (a `Font_Engine_Interface`). |
| `backends/metal/` | macOS Metal backend: an offscreen RGBA-readback or CAMetalLayer-backed target, and a `Render_Interface` that draws filled geometry with premultiplied-alpha blending, honouring scissor regions, clip masks (stencil, for `border-radius` clipping) and transforms, and draws textured geometry (PNG images via `<img>` and `decorator: image(...)`, or `generate_texture`) with linear filtering. Pair it with `backends/coretext/` for text on macOS. Layers, filters and shaders are not implemented yet. See [target](backends/metal/target.odin) and [renderer](backends/metal/renderer.odin) contracts. |
| `backends/coretext/` | macOS CoreText font engine (a `Font_Engine_Interface`): loads fonts from files and memory without registering them system-wide, resolves faces by family, style and weight (read from the font's OS/2 weight class when not given), and reports fractional metrics and kerned string widths in whole pixels. Font paths are plain filesystem paths read directly, not through a custom `File_Interface`; load fonts with `rml.load_font_face_memory` when an app serves assets through its own file interface. Faces loaded as fallback faces are recorded but not used: glyphs a face lacks come from CoreText's own system font cascade, the same way they are measured. `generate_string` draws text through the render interface using a glyph atlas. See [font_engine](backends/coretext/font_engine.odin) and [glyph_atlas](backends/coretext/glyph_atlas.odin) for the engine and atlas contracts. |
| `examples/minimal/` | Loads a document, clicks a button through an event listener, renders to a PPM image. |
| `tests/` | The test suite. See [Testing](#testing) for coverage and commands. |
| `tests/golden/` | PPM reference snapshots for the shared rendering documents in `tests/golden_test.odin`. See [Testing](#testing) for comparisons and regeneration. |
| `tests/fonts/` | `RmlTestSans-Regular.ttf`, a 1.4 KB font generated for the CoreText tests (CC0, public domain): boxy glyphs with exact metrics, advances and one kerning pair. |
| `vendor/RmlUi/` | RmlUi 6.3 (git submodule). |

The CoreText engine supports glyph bitmaps up to 512 pixels in both width and height,
including antialiasing padding. Larger glyphs are unsupported: they produce no geometry,
retain their measured advance for layout, and emit a warning through RmlUi's system log
once per cached glyph, face and size. Releasing font resources clears that cache.

## Building

Requirements: Odin (tested with `dev-2026-11a`), a C++17 compiler, GNU or BSD `make`, and git.
FreeType (`pkg-config freetype2`) is only needed for `FREETYPE=1`.

```sh
git clone --recursive https://github.com/vicolby/rml-ui-odin.git
cd rml-ui-odin
make               # builds rmlui/lib/librmlui_odin.a (RmlUi core + C shim)
make test          # runs the test suite
make run-example   # runs examples/minimal and writes build/minimal.ppm
make check         # type-checks platform-supported packages with -vet -strict-style
```

`make` fetches the submodule if it is missing. Options, which can be combined:

| Option | Effect |
| --- | --- |
| `FREETYPE=1` | Builds RmlUi's own FreeType font engine and links FreeType. Pass the same option to every `make` target so the Odin side is built with `-define:RMLUI_FREETYPE=true`. |
| `DEBUG=1` | Debug info and RmlUi's internal assertions (`RMLUI_DEBUG`). |
| `SANITIZE=1` | AddressSanitizer for C++ and Odin. Needs a `clang` whose sanitizer runtime matches Odin's LLVM, for example `PATH=$(brew --prefix llvm)/bin:$PATH make test SANITIZE=1 CXX=clang++`. |

The Makefile builds RmlUi's sources directly with the C++ compiler, so no CMake is needed.
Changing an option rebuilds the library.

### Using the bindings in a project

Build the library once, then import the package by path or through a collection:

```sh
make -C path/to/rml-ui-odin
odin build . -collection:rml=path/to/rml-ui-odin
```

```odin
import rml "rml:rmlui"
```

The package links `rmlui/lib/librmlui_odin.a` and the C++ standard library (`libc++` on macOS,
`libstdc++` on Linux), plus FreeType when built with `-define:RMLUI_FREETYPE=true`.

## Usage

```odin
package main

import rml "rml:rmlui"
import "rml:backends/headless"

main :: proc() {
	renderer: headless.Software_Renderer // or your own rml.Render_Interface
	headless.software_renderer_init(&renderer, 800, 600)
	defer headless.software_renderer_destroy(&renderer)

	font: headless.Box_Font // or your own rml.Font_Engine_Interface, or build with FREETYPE=1
	headless.box_font_init(&font)
	defer headless.box_font_destroy(&font)

	rml.set_font_engine_interface(&font.interface) // interfaces go in before initialise
	rml.initialise()
	defer rml.shutdown()

	ctx := rml.create_context("main", {800, 600}, &renderer.interface)
	document := rml.context_load_document(ctx, "ui/main.rml")
	rml.document_show(document)

	on_click := rml.Event_Listener {
		process_event = proc(listener: ^rml.Event_Listener, event: ^rml.Event) {
			rml.element_set_class(rml.event_get_target_element(event), "pressed", true)
		},
	}
	rml.event_listener_init(&on_click)
	defer rml.event_listener_destroy(&on_click)
	button := rml.element_get_element_by_id(rml.document_as_element(document), "button")
	rml.element_add_event_listener(button, "click", &on_click)

	for _ in 0 ..< 3 {
		rml.context_process_mouse_move(ctx, 40, 40, {})
		rml.context_update(ctx)
		rml.context_render(ctx)
	}
}
```

See `examples/minimal/main.odin` for a complete program and `tests/` for every part of the API in use.

### Naming

C++ methods map to `<class>_<method>` in `snake_case`; types and enums use `Ada_Case`:

| RmlUi C++ | Odin |
| --- | --- |
| `Rml::Initialise()` | `rml.initialise()` |
| `context->LoadDocument(path)` | `rml.context_load_document(ctx, path)` |
| `element->GetElementById(id)` | `rml.element_get_element_by_id(element, id)` |
| `document->Show(ModalFlag::Modal)` | `rml.document_show(document, .Modal)` |
| `Rml::Input::KI_ESCAPE`, `KM_CTRL` | `rml.Key_Identifier.Escape`, `rml.Key_Modifiers{.Ctrl}` |
| `Rml::RenderInterface` subclass | `rml.Render_Interface` struct of procedures |

A document is also an element: call `rml.document_as_element(document)` to use `element_*` procedures on it,
and `rml.element_as_document(element)` to go back.

### Ownership and allocation

- RmlUi owns every `^Context`, `^Document`, `^Element` and `^Event`. Never free one.
- Strings passed in are borrowed for the call and need not be NUL-terminated. No procedure allocates to pass a string.
- Strings returned as plain `string` (ids, tag names, titles, event types) point into RmlUi and stay valid until
  that object changes or is destroyed. Copy them to keep them.
- Procedures that build a new string or list take an `allocator` parameter (defaulting to `context.allocator`)
  and return `runtime.Allocator_Error`, for example `rml.element_get_inner_rml(element, context.temp_allocator)`
  and `rml.element_query_selector_all(element, ".item")`. The caller owns the result.
- Elements from `rml.document_create_element` belong to the caller until passed to `rml.element_append_child`
  or `rml.element_insert_before`, or freed with `rml.element_release`.

### Interfaces

`System_Interface`, `File_Interface`, `Render_Interface` and `Font_Engine_Interface` are structs of ordinary Odin
procedures plus a `user_data` pointer that each procedure receives. A `nil` procedure keeps RmlUi's default
behaviour, so only what you need has to be filled in. Each callback runs with the `context` that was active when
the interface was installed (`set_*_interface` or `create_context`), so the allocator and logger keep working
inside callbacks.

- The struct must stay at a fixed address until `rml.shutdown()`.
- Install system, file and font engine interfaces before every `rml.initialise()`; `rml.shutdown()` forgets them.
- RmlUi needs a font engine for text. Implement `Font_Engine_Interface` (see `backends/headless/box_font.odin`),
  use the CoreText engine in `backends/coretext` on macOS, or build with `FREETYPE=1`. With the CoreText or
  FreeType engine, load fonts with `rml.load_font_face(path)`.
- A custom font engine draws glyphs from a `Texture_Source`, which RmlUi turns into textures on demand. Its
  `shutdown` callback must call `rml.texture_source_release_textures`, because RmlUi requires every render
  resource to be released before `rml.shutdown()` returns.
- `Event_Listener` works the same way, with an explicit `rml.event_listener_init`/`rml.event_listener_destroy` pair.
  Destroying a listener detaches it from everything it is still attached to, so it is safe at any time.

## How the bindings work

RmlUi has no C API, and Odin cannot call C++ directly. The bindings add a C shim, `shim/rmlui_c.h`, compiled with
RmlUi into one static library. The shim is kept small and mechanical:

- Every RmlUi class becomes an opaque pointer, and every function `rml_<class>_<method>` forwards to exactly one C++
  call.
- Strings go in as `{pointer, length}` structs, the same layout as an Odin `string`, so Odin passes `string` and
  slices straight through. `[2]f32` and similar vectors match small C structs the same way.
- Strings that RmlUi computes are handed to a callback ("sink") instead of being returned, so the Odin side
  chooses the allocator.
- Each interface an application implements is a C table of function pointers. A small C++ adapter class derives
  from the RmlUi interface and calls through the table. A `NULL` entry calls the base class, which is RmlUi's
  default. The shim owns these adapters and frees them in `rml_shutdown()`.

The Odin package mirrors the header one-to-one in `rmlui/foreign.odin`. The files beside it add the wrappers that
need Odin code: the allocator-taking string and list getters, and the trampolines (`rmlui/interfaces_c.odin`) that
turn the C tables into Odin procedures with a restored `context`.

### Why a git submodule

The submodule records the exact RmlUi commit in this repository's history, works offline after cloning, and needs
no extra tooling. A fetch script would have to re-implement pinning and verification. To move to another RmlUi
release, check out its tag in `vendor/RmlUi`, update `RMLUI_VERSION` in the `Makefile` and `rmlui/foreign.odin`,
and run the tests.

## Testing

`make test` runs the unit suite with `odin test`: the tests drive RmlUi through the software
renderer and the box font, and assert on layout, events and rendered pixels. Odin's tracking allocator checks every
unit test for leaks. Unit tests run with one worker (`-define:ODIN_TEST_THREADS=1`) because RmlUi keeps global state. The
FreeType font engine has its own test, which runs with `make test FREETYPE=1`.
On macOS, offscreen Metal tests check every pixel after clearing a target and after drawing an opaque rectangle,
sample pixels around translucent overlaps, check scissor, clip mask and transform results at exact pixels, check
textures (orientation, filtering, alpha, tinting, loading and release), and
compare rendered documents with the software renderer, including rounded and transformed clip masks;
they skip with a message when no Metal device is available. CoreText
unit tests load, measure and draw the font in `tests/fonts/` (atlas pixels, quads and an RmlUi document
rendered into a capturing render interface, all without a GPU). Additional CoreText/Metal document tests check
final rendered pixels and atlas updates on the GPU. Other platforms skip Metal and CoreText coverage
without importing those backends.

On macOS, `make test` also runs `tests/metal_view/` with `odin run`, keeping the AppKit view lifecycle on the
process main thread. It checks Metal backing-layer placement for a view offset within its parent without opening
a window, and skips with a message when no Metal device is available.

Golden image tests render shared text-free documents (rectangles and borders, rounded corners, scissor and stencil
clipping, transforms and images) and compare them with the snapshots in `tests/golden/`. Text is excluded because
the CoreText and fixed-metric font engines differ by design. Everywhere, the software renderer must reproduce its
snapshot exactly. On macOS, Metal comparisons allow small per-channel differences and a small fraction of pixels
that exceed that tolerance; see the constants and rationale in [golden_test.odin](tests/golden_test.odin).
Deliberately broken variants of the documents must fail the comparison. A failing snapshot comparison writes the
two images and a difference image to `build/golden/` and prints their paths.

| Variable | Effect |
| --- | --- |
| `UPDATE_GOLDEN=1` | After an intended rendering change, run `UPDATE_GOLDEN=1 make test` to rewrite `tests/golden/*.ppm` from the software renderer instead of comparing with them. Only the exact value `1` enables rewriting. Other golden checks still run and may fail during regeneration. Review and commit the snapshots, then rerun `make test` without the variable. |

CI (`.github/workflows/ci.yml`) runs `make check`, `make test`, `make run-example` and `make test DEBUG=1` on Linux and
macOS, and `make test FREETYPE=1` on Linux.

## Not bound yet

The bindings cover what an application needs to run a UI. Not yet bound: data models (`Context::CreateDataModel`),
custom element, decorator, filter and font effect instancers, plugins, the debugger, the Lua, SVG and Lottie
plugins, touch input, `Element::Animate` (CSS animations and transitions work), event dispatch with parameters, and
the full contents of filter and shader parameter dictionaries (the `dictionary_*` getters read scalar values).
The Makefile builds for macOS and Linux only.
