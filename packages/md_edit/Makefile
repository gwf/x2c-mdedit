X2C_HOME ?= $(HOME)/.local/x2c
X2C ?= $(X2C_HOME)/bin/x2c
PACKAGE_DIR ?= $(X2C_HOME)/packages
CUI_INCLUDE ?= $(PACKAGE_DIR)/x2cui/native/include
WASM_CUI_PREFIX ?= $(PACKAGE_DIR)/x2cui/wasm
export X2C_CACHE_DIR := $(CURDIR)/builds/cache
export EM_CACHE ?= $(CURDIR)/builds/em-cache
export WASM_CC ?= emcc

SOURCES := src/md_edit.x
GENERATED := $(SOURCES:src/%.x=builds/%.c)
PACKAGES := --package-dir .. --package-dir "$(PACKAGE_DIR)"
X2CUI_DIR := $(PACKAGE_DIR)/x2cui
X2CUI_HEADERS := --c-include-dir "$(X2CUI_DIR)/builds" --c-include-dir "$(X2CUI_DIR)/src"
STYLE_HEADERS := --c-include-dir "$(CURDIR)/src" --c-include-dir "$(CURDIR)/builds"

BROWSER_GLUE := builds/web/glue/browser-input.o builds/web/glue/canvas-resize.o
# Each target translates with the CUI headers it compiles against.
TRANSLATE = mkdir -p builds && "$(X2C)" translate --out-dir builds $(PACKAGES) -I src

.PHONY: build web translate dist
.NOTPARALLEL:
# Building the archive from x2c source records x2cui as a link dependency.
build: translate builds/style-font-data.inc
	"$(X2C)" build --kind static-library -g -O2 --build-dir builds/native \
	  $(PACKAGES) -I src -I "$(CUI_INCLUDE)" $(STYLE_HEADERS) \
	  --output builds/libmd_edit.a $(SOURCES) src/style-fonts.c
	printf '%s\n' --c-include-dir '{package}/builds' > builds/md_edit.native.rsp

web: builds/style-fonts.h builds/style-font-data.inc $(BROWSER_GLUE)
	$(TRANSLATE) -I "$(WASM_CUI_PREFIX)/include" $(SOURCES)
	"$(X2C)" build --kind static-library --cc ./wasm-cc --ar emar -Os \
	  --build-dir builds/web $(X2CUI_HEADERS) $(STYLE_HEADERS) \
	  --c-include-dir "$(WASM_CUI_PREFIX)/include" --output builds/web/libmd_edit.a $(GENERATED) src/style-fonts.c

translate: builds/style-fonts.h
	$(TRANSLATE) -I "$(CUI_INCLUDE)" $(SOURCES)

# Browser hosts link these objects. See README.md for the link options.
builds/web/glue/%.o: web/%.c
	mkdir -p builds/web/glue
	./wasm-cc -Os -I "$(WASM_CUI_PREFIX)/include" -c "$<" -o "$@"

builds/%.h: src/%.h
	mkdir -p builds
	cp "$<" "$@"

builds/style-font-data.inc: build-fonts.py $(shell find fonts -name '*.ttf' | sed 's/ /\\ /g')
	python3 build-fonts.py "$@"

dist:
	mkdir -p builds
	@archive=$$(mktemp "$(CURDIR)/builds/md_edit-source.XXXXXX") && \
	  trap 'rm -f "$$archive"' EXIT && \
	  COPYFILE_DISABLE=1 tar -czf "$$archive" -C .. \
	    md_edit/Makefile md_edit/README.md md_edit/build-fonts.py \
	    md_edit/wasm-cc md_edit/fonts md_edit/src md_edit/web \
	    md_edit/examples/host/Makefile md_edit/examples/host/main.x \
	    md_edit/examples/host/index.html && \
	  mv "$$archive" builds/md_edit-source.tar.gz
