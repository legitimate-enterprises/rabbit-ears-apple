# What the macOS, iOS and Apple TV apps share: the kit, its tests, the API
# package and the release scripts. Each app compiles the kit into its own
# framework.

.DEFAULT_GOAL := help
.PHONY: help deps server-deps generate build test test-unit test-integration style lint drift format clean

# Hand-written Swift outside sources/ and tests/.
EXTRA_SWIFT = $(shell find api tools -name '*.swift' -not -path '*/Generated/*' -not -path '*/.build/*')
SPEC        := ../openapi.yaml
GENERATOR   := swift run --quiet --package-path tools -c release swift-openapi-generator generate \
	--config api/openapi-generator-config.yaml $(SPEC)
# Run on the generator's output: it opens every string enum.
OPEN_ENUMS  := swift scripts/open-enums.swift

deps: ## Install tooling and generate the API package
	brew list --formula swiftlint >/dev/null 2>&1 || brew install swiftlint
	brew list --formula shellcheck >/dev/null 2>&1 || brew install shellcheck
	$(MAKE) --no-print-directory generate

# Only test-integration and the apps' UI tests build and run a server, so
# only they install these.
server-deps: ## Install Go and ffmpeg, which build and run the server those tests use
	command -v go >/dev/null || brew install go
	command -v ffmpeg >/dev/null || brew install ffmpeg

generate: ## Regenerate api/Sources/RabbitEarsAPI/Generated from ../openapi.yaml
	@out="$$($(GENERATOR) --output-directory api/Sources/RabbitEarsAPI/Generated 2>&1)" || { echo "$$out" >&2; exit 1; }
	@$(OPEN_ENUMS) api/Sources/RabbitEarsAPI/Generated

drift: ## Fail if the generated API package is stale against the spec
	@tmp="$$(mktemp -d)"; trap 'rm -rf "$$tmp"' EXIT; \
	out="$$($(GENERATOR) --output-directory "$$tmp" 2>&1)" || { echo "$$out" >&2; exit 1; }; \
	$(OPEN_ENUMS) "$$tmp" || exit 1; \
	diff -r -q "$$tmp" api/Sources/RabbitEarsAPI/Generated >/dev/null || \
	{ echo "api/Sources/RabbitEarsAPI/Generated is stale; run make generate" >&2; exit 1; }

build: ## Compile check of the API package
	swift build --quiet --package-path api

test: test-unit test-integration ## Every tier

# The kit's tests run in each app's suite.
test-unit: ## Release, simulator runner, screenshot and open-enums script tests
	scripts/test-release-scripts.sh
	python3 scripts/test-app-store-submit.py
	scripts/test-simulator-ui-runner.sh
	scripts/test-screenshots.sh
	scripts/test-open-enums.sh

test-integration: server-deps ## The demo server the UI tests use, against a real server at openapi.yaml's version
	python3 ../scripts/tests/demo-server-test.py

SWIFT_PATHS = sources tests scripts/export-screenshots.swift scripts/open-enums.swift $(EXTRA_SWIFT)

lint: drift ## SwiftLint and ShellCheck in checking mode, API package drift, and stale API filter entries
	scripts/check-api-filter.sh
	$(SWIFTLINT)
	shellcheck scripts/*.sh ../scripts/*.sh

clean: ## Remove build products
	rm -rf api/.build tools/.build

include ../scripts/stack.mk
