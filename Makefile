LUA ?= luajit

.PHONY: test live install uninstall

test: ## unit tests for every plugin; no Rex needed
	$(LUA) test/smart_links.lua
	$(LUA) test/explain.lua

live: ## list what Smart Links would show for the pane you run this in
	rex do test/live.lua

install: test
	./install.sh

uninstall:
	./install.sh uninstall
