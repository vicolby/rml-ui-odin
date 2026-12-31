# Builds the RmlUi core and the C shim into one static library that the Odin
# package in rmlui/ links against, then builds and tests the Odin code.
#
#   make              build rmlui/lib/librmlui_odin.a
#   make test         run the Odin test suite (headless)
#   make example      build examples/minimal
#   make run-example  build and run examples/minimal (headless)
#   make check        type-check platform-supported Odin packages (see README.md)
#
# Options: FREETYPE=1 builds RmlUi's FreeType font engine (needs pkg-config
# freetype2); DEBUG=1 builds with debug info and RmlUi debug assertions;
# SANITIZE=1 builds with AddressSanitizer (C++ and Odin).

# make predefines CXX as g++; prefer the system's default C++ compiler unless one is given.
ifeq ($(origin CXX),default)
CXX := c++
endif
ODIN     ?= odin
FREETYPE ?= 0
DEBUG    ?= 0
SANITIZE ?= 0
JOBS     ?= $(shell getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

RMLUI_DIR     := vendor/RmlUi
RMLUI_VERSION := 6.3
BUILD_DIR     := build
OBJ_DIR       := $(BUILD_DIR)/obj
LIB           := rmlui/lib/librmlui_odin.a

CXXFLAGS += -std=c++17 -fPIC -Wall -Wno-unused-parameter
CPPFLAGS += -I$(RMLUI_DIR)/Include -DRMLUI_STATIC_LIB -DRMLUI_VERSION=\"$(RMLUI_VERSION)\"
ODIN_FLAGS := -vet -strict-style -warnings-as-errors

ifeq ($(DEBUG),1)
CXXFLAGS += -O0 -g
CPPFLAGS += -DRMLUI_DEBUG
ODIN_FLAGS += -debug
else
CXXFLAGS += -O2
CPPFLAGS += -DNDEBUG
endif

# The source list below is read when make starts, so fetch the submodule first.
ifeq ($(wildcard $(RMLUI_DIR)/Include/RmlUi/Core.h),)
$(info Fetching the RmlUi submodule into $(RMLUI_DIR))
$(shell git submodule update --init --depth 1 $(RMLUI_DIR) >&2)
endif

RMLUI_SOURCES := $(wildcard $(RMLUI_DIR)/Source/Core/*.cpp $(RMLUI_DIR)/Source/Core/Elements/*.cpp $(RMLUI_DIR)/Source/Core/Layout/*.cpp)

ifeq ($(RMLUI_SOURCES),)
$(error RmlUi sources not found in $(RMLUI_DIR); run: git submodule update --init $(RMLUI_DIR))
endif

ifeq ($(SANITIZE),1)
CXXFLAGS += -fsanitize=address -fno-omit-frame-pointer
ODIN_FLAGS += -sanitize:address
endif

ifeq ($(FREETYPE),1)
RMLUI_SOURCES += $(wildcard $(RMLUI_DIR)/Source/Core/FontEngineDefault/*.cpp)
CPPFLAGS += -DRMLUI_FONT_ENGINE_FREETYPE $(shell pkg-config --cflags freetype2)
ODIN_FLAGS += -define:RMLUI_FREETYPE=true
FREETYPE_LIB_DIRS := $(strip $(shell pkg-config --libs-only-L freetype2))
ifneq ($(FREETYPE_LIB_DIRS),)
ODIN_FLAGS += -extra-linker-flags:"$(FREETYPE_LIB_DIRS)"
endif
endif

OBJECTS := $(patsubst $(RMLUI_DIR)/Source/%.cpp,$(OBJ_DIR)/rmlui/%.o,$(RMLUI_SOURCES)) $(OBJ_DIR)/shim/rmlui_c.o

# Rebuild everything when the options change.
CONFIG := FREETYPE=$(FREETYPE) DEBUG=$(DEBUG) SANITIZE=$(SANITIZE) CXX=$(CXX) CXXFLAGS=$(CXXFLAGS) CPPFLAGS=$(CPPFLAGS)
CONFIG_STAMP := $(BUILD_DIR)/config
$(shell mkdir -p $(BUILD_DIR) && echo '$(CONFIG)' | cmp -s - $(CONFIG_STAMP) || echo '$(CONFIG)' > $(CONFIG_STAMP))

.PHONY: all lib test example run-example check clean

all: lib

lib:
	@$(MAKE) --no-print-directory -j$(JOBS) $(LIB)

$(LIB): $(OBJECTS) $(CONFIG_STAMP)
	@mkdir -p $(dir $@)
	@rm -f $@
	@echo "ar $@"
	@$(AR) rcs $@ $(OBJECTS)

$(OBJ_DIR)/rmlui/%.o: $(RMLUI_DIR)/Source/%.cpp $(CONFIG_STAMP)
	@mkdir -p $(dir $@)
	@echo "c++ $<"
	@$(CXX) $(CPPFLAGS) $(CXXFLAGS) -MMD -MP -c $< -o $@

$(OBJ_DIR)/shim/%.o: shim/%.cpp $(CONFIG_STAMP)
	@mkdir -p $(dir $@)
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) -Wextra -Werror -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)

test: lib
	$(ODIN) test tests $(ODIN_FLAGS) -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_FANCY=false -out:$(BUILD_DIR)/tests
ifeq ($(shell uname -s),Darwin)
	$(ODIN) run tests/metal_view $(ODIN_FLAGS) -collection:rml=. -out:$(BUILD_DIR)/metal_view_test
endif

example: lib
	$(ODIN) build examples/minimal $(ODIN_FLAGS) -out:$(BUILD_DIR)/minimal

run-example: example
	./$(BUILD_DIR)/minimal examples/minimal/assets/demo.rml $(BUILD_DIR)/minimal.ppm

check:
	$(ODIN) check rmlui $(ODIN_FLAGS) -no-entry-point
	$(ODIN) check backends/headless $(ODIN_FLAGS) -no-entry-point
ifeq ($(shell uname -s),Darwin)
	$(ODIN) check backends/metal $(ODIN_FLAGS) -no-entry-point
	$(ODIN) check backends/coretext $(ODIN_FLAGS) -no-entry-point
	$(ODIN) check tests/metal_view $(ODIN_FLAGS) -collection:rml=.
endif
	$(ODIN) check examples/minimal $(ODIN_FLAGS)
	$(ODIN) check tests $(ODIN_FLAGS) -no-entry-point

clean:
	rm -rf $(BUILD_DIR) rmlui/lib
