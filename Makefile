LAZY_PATH ?= $(HOME)/.local/share/nvim/lazy/lazy.nvim
PARSER_PATH ?= $(HOME)/.local/share/nvim/lazy/nvim-treesitter

.PHONY: test test-main test-lazy
test: test-main test-lazy

# Each part has its own fixtures, so they can run side by side.
test-main:
	@out=$$(mktemp -d); pids=; for i in 0 1 2 3; do \
	  SHARD=$$i/4 nvim --headless -u NONE -l tests/run.lua >$$out/$$i 2>&1 & pids="$$pids $$!"; done; \
	code=0; for p in $$pids; do wait $$p || code=1; done; cat $$out/*; rm -rf $$out; \
	[ $$code = 0 ] && echo "all passed" || echo "FAILED"; exit $$code

test-lazy:
	@dir=$$(mktemp -d) && mkdir $$dir/state && \
	LAZY_PATH=$(LAZY_PATH) PARSER_PATH=$(PARSER_PATH) XDG_STATE_HOME=$$dir/state XDG_CACHE_HOME=$$dir/cache XDG_DATA_HOME=$$dir/data \
	nvim --headless --clean -l tests/lazy.lua; code=$$?; rm -rf $$dir; exit $$code
