# Everyday commands. The Lua tools live in a local rocks tree, .luarocks, which `make deps`
# fills. Specs and scripts run on Neovim's Lua through nlua.

SHELL := bash
ROCKS := luarocks --tree .luarocks --lua-version 5.1
ENV := eval "$$($(ROCKS) path)" &&
BIN := .luarocks/bin

.PHONY: help deps test-deps test integration test-all lint format format-check docs check

help:
	@echo 'make deps          install busted, nlua and luacheck into .luarocks'
	@echo 'make test          run the specs'
	@echo 'make integration   run the specs against a real jdtls (slow, about 1 GB)'
	@echo 'make test-deps     fetch the jars the specs compile and run Java against'
	@echo 'make test-all      every spec: the unit specs, real jdtls and the live OSV lookup'
	@echo 'make lint          luacheck over lua, spec, plugin and scripts'
	@echo 'make format        format with stylua'
	@echo 'make format-check  check formatting without changing files'
	@echo 'make docs          rebuild the tool sections of doc/java-tools.txt'
	@echo 'make check         lint, format-check and test, like CI'

deps:
	$(ROCKS) install busted
	$(ROCKS) install nlua
	$(ROCKS) install luacheck

test:
	$(ENV) $(BIN)/busted --lua=$(BIN)/nlua spec </dev/null

# Each integration spec file gets its own Neovim, so the jdtls one starts and stops can't reach the next.
INTEGRATION = for spec in spec/integration/*_spec.lua; do \
		$(ENV) $(BIN)/busted --lua=$(BIN)/nlua "$$spec" </dev/null || exit 1; \
	done

integration:
	export JAVA_TOOLS_INTEGRATION=1 && $(INTEGRATION)

# Needs Maven. Each jar is fetched once into ~/.m2.
test-deps:
	grep -v '^#' spec/deps.txt | while read -r jar; do \
		MAVEN_OPTS=-Xmx256m mvn -q dependency:get -Dartifact=$$jar || exit 1; \
	done

# Needs jdtls and the Spring Boot server installed (:Java install), the jars of
# `make test-deps`, network for OSV, and about 1 GB for jdtls.
test-all: test
	export JAVA_TOOLS_INTEGRATION=1 JAVA_TOOLS_LIVE=1 && $(INTEGRATION)

lint:
	$(ENV) $(BIN)/luacheck lua spec plugin scripts

format:
	stylua lua spec plugin scripts

format-check:
	stylua --check lua spec plugin scripts

docs:
	$(BIN)/nlua scripts/gendoc.lua </dev/null

check: lint format-check test
