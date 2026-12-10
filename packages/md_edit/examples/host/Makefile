X2C_HOME ?= $(HOME)/.local/x2c
MD_EDIT_DIR ?= ../..
X2C := $(X2C_HOME)/bin/x2c
PACKAGES := $(X2C_HOME)/packages
CUI := $(PACKAGES)/x2cui
WASM_WRAPPER := $(MD_EDIT_DIR)/wasm-cc
export X2C_CACHE_DIR := $(CURDIR)/builds/cache
export EM_CACHE ?= $(CURDIR)/builds/em-cache

IMPORTS := --package-dir "$(PACKAGES)" --package-dir "$(MD_EDIT_DIR)/.."
NATIVE_HEADERS := -I "$(CUI)/native/include" --c-include-dir "$(CUI)/native/include"
WASM_HEADERS := -I "$(CUI)/wasm/include" --c-include-dir "$(CUI)/wasm/include"
WASM_LINK := builds/web/host.a "$(MD_EDIT_DIR)/builds/web/libmd_edit.a" \
  "$(CUI)/wasm/lib/libx2cui.a" -Wl,--whole-archive "$(X2C_HOME)/lib/wasm/libx2c.a" \
  -Wl,--no-whole-archive "$(CUI)/wasm/lib/libcui.a" \
  -sALLOW_MEMORY_GROWTH=1 -sEXIT_RUNTIME=1 -sSTACK_SIZE=8MB \
  -sJSPI -sASYNCIFY_IGNORE_INDIRECT=1
# The browser build adds the package's clipboard, shortcut, and canvas glue.
BROWSER_GLUE := "$(MD_EDIT_DIR)/builds/web/glue/browser-input.o" \
  "$(MD_EDIT_DIR)/builds/web/glue/canvas-resize.o" \
  -Wl,--wrap=SDL_SetClipboardText -Wl,--wrap=emscripten_set_canvas_element_size \
  -Wl,--wrap=SDL_GL_GetDrawableSize -Wl,--wrap=cui_app_frame

.PHONY: native run check wasm-host web web-check
.NOTPARALLEL:

native:
	$(MAKE) -C "$(MD_EDIT_DIR)" X2C_HOME="$(X2C_HOME)" build
	mkdir -p builds
	"$(X2C)" build -O2 $(IMPORTS) $(NATIVE_HEADERS) --build-dir builds/native \
	  --output builds/host main.x

run: native
	./builds/host

check: native
	./builds/host --check

wasm-host:
	$(MAKE) -C "$(MD_EDIT_DIR)" X2C_HOME="$(X2C_HOME)" web
	mkdir -p builds/web
	"$(X2C)" build --kind static-library --cc "$(WASM_WRAPPER)" --ar emar --meta-cc cc -Os \
	  $(IMPORTS) $(WASM_HEADERS) --build-dir builds/web/obj --output builds/web/host.a main.x

web: wasm-host
	"$(WASM_WRAPPER)" -Os $(WASM_LINK) $(BROWSER_GLUE) -o builds/web/host.js \
	  -sMODULARIZE=1 -sEXPORT_ES6=1 -sENVIRONMENT=web -sMIN_WEBGL_VERSION=2 \
	  -sMAX_WEBGL_VERSION=2 -sGL_ENABLE_GET_PROC_ADDRESS=1
	cp index.html "$(MD_EDIT_DIR)/web/md-host.js" builds/web/

web-check: wasm-host
	"$(WASM_WRAPPER)" -Os $(WASM_LINK) -o builds/web/host-node.cjs -sENVIRONMENT=node -sNODERAWFS=1
	node builds/web/host-node.cjs --check
