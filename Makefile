X2C_HOME ?= $(HOME)/.local/x2c
export X2C_HOME
export X2C_CACHE_DIR := $(CURDIR)/builds/cache
export EM_CACHE ?= $(CURDIR)/builds/em-cache
PORT ?= 4420
APP_PACKAGE ?= $(X2C_HOME)/bin/x2c-app-package
PACKAGE = "$(APP_PACKAGE)" $(if $(VERSION),--version "$(VERSION)")
SITE_OUTPUT := builds/site
WEB_ARCHIVE := builds/dist/mdedit-web.zip
NOTICES := builds/licenses
.DEFAULT_GOAL := build

.PHONY: build native web web-build serve run check check-input check-native check-web check-site \
  check-windows check-clipboard stress embed embed-check dist native-dist web-dist notices force
# Every build target writes the shared builds/ directory and its logs.
.NOTPARALLEL:

build: native web-build

# builds/mdedit is the development executable. It also runs the native checks.
builds/mdedit: force
	python3 build-public.py build
force:

ifeq ($(shell uname -s),Linux)
NATIVE_BIN := builds/mdedit
native: builds/mdedit notices
else
APP := builds/MDEdit.app/Contents
NATIVE_BIN := $(APP)/MacOS/mdedit
native: builds/mdedit notices
	$(PACKAGE) mac-bundle builds/mdedit "$(NOTICES)" builds/MDEdit.app
endif

run: native
	"$(NATIVE_BIN)" $(ARGS)

notices: $(X2C_HOME)/packages/x2cui/BUNDLE.json
	rm -rf "$(NOTICES)"
	mkdir -p "$(NOTICES)/app_native" "$(NOTICES)/app_crash" "$(NOTICES)/x2c" "$(NOTICES)/x2cui" "$(NOTICES)/file_store" "$(NOTICES)/app_update" "$(NOTICES)/fonts"
	cp -p spelling/NOTICE "$(NOTICES)/spelling.txt"
	cp -p "$(X2C_HOME)/licenses/"* "$(NOTICES)/x2c/"
	cp -p "$(X2C_HOME)/packages/x2cui/LICENSES/"* "$(NOTICES)/x2cui/"
	cp -p "$(X2C_HOME)/packages/app_native/LICENSE" "$(NOTICES)/app_native/"
	cp -p "$(X2C_HOME)/packages/app_crash/LICENSE" "$(NOTICES)/app_crash/"
	cp -p "$(X2C_HOME)/packages/app_update/LICENSE" "$(NOTICES)/app_update/"
	cp -p "$(X2C_HOME)/packages/file_store/LICENSE" "$(NOTICES)/file_store/"
	for dir in packages/md_edit/fonts/*/; do family=$$(basename "$$dir"); \
	  cp -p "$$dir/OFL.txt" "$(NOTICES)/fonts/$$family-OFL.txt"; done

# builds/web holds the app page and checks; builds/site adds the landing page.
web-build: notices
	python3 build-public.py web
	rm -rf "$(SITE_OUTPUT)"
	mkdir -p "$(SITE_OUTPUT)"
	cp builds/web/index.html "$(SITE_OUTPUT)/app.html"
	cp builds/web/app-support.js builds/web/app-identity.js builds/web/mdedit.js builds/web/mdedit.wasm builds/web/md-host.js "$(SITE_OUTPUT)/"
	cp spelling/NOTICE "$(SITE_OUTPUT)/spelling-NOTICE.txt"
	cp site/index.html site/landing.css site/landing.js "$(SITE_OUTPUT)/"
	# Package the clean site first. The packager generates both icon assets.
	$(PACKAGE) web-zip "$(SITE_OUTPUT)" "$(NOTICES)" "$(WEB_ARCHIVE)"
	python3 tools/preview-web-icons.py "$(WEB_ARCHIVE)" "$(SITE_OUTPUT)" builds/web

web: web-build
	python3 tools/serve.py --port "$(PORT)" --open "$(SITE_OUTPUT)"

serve: web-build
	python3 tools/serve.py --port "$(PORT)" "$(SITE_OUTPUT)"

check: check-native check-web check-site

check-native: builds/mdedit check-input
	./builds/mdedit --check
	./builds/mdedit --shot builds/editor.png

check-input:
	python3 build-public.py tests
	./builds/dispatch-tests
	./builds/focus-tests
	./builds/transition-tests
	./builds/document-tests
	./builds/review-tests

check-web: web-build
	python3 build-public.py web-tests
	node builds/web/mdedit-node.cjs --check
	node builds/web/dispatch-tests-node.cjs
	node builds/web/focus-tests-node.cjs
	node builds/web/transition-tests-node.cjs
	node builds/web/review-tests-node.cjs

check-site: web-build
	node tests/site.cjs

# Opens native windows; run it from a logged-in macOS session.
check-windows: builds/mdedit
	./builds/mdedit --window-check

# Optional OS clipboard and bounded document-load stress fixtures.
check-clipboard:
	python3 tools/check-native-clipboard.py
stress:
	python3 tools/stress-native.py

# The independent embed demo in embed/.
embed:
	$(MAKE) -C embed build
embed-check:
	$(MAKE) -C embed check web-check

dist: native-dist web-dist

native-dist: native
ifeq ($(shell uname -s),Linux)
	$(PACKAGE) symbols builds/private/mdedit-linux-symbols.zip builds/mdedit
	$(PACKAGE) deb --native-app builds/mdedit "$(NOTICES)" "builds/dist/mdedit-linux-$(shell dpkg --print-architecture).deb"
else
	$(PACKAGE) symbols builds/private/mdedit-macos-symbols.zip builds/mdedit builds/mdedit.dSYM
	$(PACKAGE) mac-zip builds/MDEdit.app "builds/dist/mdedit-macos-$(shell uname -m).zip"
endif

web-dist: web-build
	$(PACKAGE) symbols builds/private/mdedit-web-symbols.zip builds/web/mdedit.wasm builds/web/mdedit.js.symbols
