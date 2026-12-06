LUA ?= luajit

.PHONY: test live install uninstall

test: ## unit tests; no Rex needed
	$(LUA) test/run.lua

live: ## list what the picker would show for the pane you run this in
	rex do test/live.lua

install: test
	./install.sh

uninstall:
	./install.sh uninstall
