.PHONY: test test-lua test-scripts install

NVIM ?= nvim
SH ?= /bin/sh
PREFIX ?= $(HOME)/.local/bin

test: test-lua test-scripts

install:
	install -d "$(PREFIX)"
	install -m 755 scripts/rodeo-nav.sh scripts/rodeo-resize.sh "$(PREFIX)/"

test-lua:
	@set -eu; \
	for f in tests/test_*.lua; do \
		echo "=== $$f ==="; \
		$(NVIM) --headless --clean -u tests/minimal_init.lua -c "luafile $$f" -c "qa!"; \
	done

test-scripts:
	$(SH) -n scripts/rodeo-nav.sh scripts/rodeo-resize.sh
	$(SH) tests/scripts_test.sh
