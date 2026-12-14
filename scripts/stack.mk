# The targets every stack's Makefile shares, included last. A stack sets
# SWIFT_PATHS, what swift-format scans.

SWIFT_FORMAT := $(if $(shell command -v xcrun),xcrun swift-format,swift-format)
# Paths resolve against the stack directory, not the config's.
SWIFTLINT    := swiftlint lint --strict --config ../.swiftlint.yaml sources tests

help: ## Print this target list
	@grep -hE '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-16s %s\n", $$1, $$2}'

style: ## swift-format in checking mode
	$(SWIFT_FORMAT) lint --strict --recursive $(SWIFT_PATHS)

format: ## swift-format in place
	$(SWIFT_FORMAT) format --in-place --recursive $(SWIFT_PATHS)
