.PHONY: build run check check-input check-windows web web-check web-serve check-clipboard stress
# Every target writes the shared builds/ directory and its logs.
.NOTPARALLEL:
build:
	python3 build-public.py build
run: build
	python3 tools/native-run.py -- $(ARGS)
check: build check-input
	./builds/md-editor --check
	./builds/md-editor --shot builds/editor.png
check-input:
	python3 build-public.py tests
	./builds/dispatch-tests
	./builds/focus-tests
	./builds/transition-tests
	./builds/document-tests
check-windows: build
	./builds/md-editor --window-check
web:
	python3 build-public.py web
web-check: web
	python3 build-public.py web-tests
	node builds/web/md-editor-node.cjs --check
	node builds/web/dispatch-tests-node.cjs
	node builds/web/focus-tests-node.cjs
	node builds/web/transition-tests-node.cjs
web-serve: web
	python3 -m http.server 4400 --bind 127.0.0.1 --directory builds/web

# Optional OS clipboard and bounded document-load stress fixtures.
check-clipboard:
	python3 tools/check-native-clipboard.py
stress:
	python3 tools/stress-native.py
