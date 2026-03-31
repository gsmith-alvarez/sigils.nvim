TESTS_DIR=tests

.PHONY: test test-file

test:
	@for f in $(TESTS_DIR)/*_spec.lua; do \
		echo "=== $$f ==="; \
		nvim --headless --noplugin -u tests/init.lua \
			+"luafile $$f" \
			+"qa!" || exit 1; \
	done

test-file:
	@nvim --headless --noplugin -u tests/init.lua \
		+"luafile $(FILE)" \
		+"qa!"
