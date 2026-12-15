# stack.mk plus the targets of a stack that is an Xcode app; included last.

include ../scripts/stack.mk

# A project with no package lock of its own gets Xcode writing every remote
# pin it resolves into ../apple/api/Package.resolved, the API package's lock,
# which the three apps would rewrite for one another (iOS adds Google Cast's).
# An empty one keeps each project's pins in its own, uncommitted, workspace.
generate: ## Regenerate the Xcode project from project.yaml
	xcodegen generate --quiet --spec project.yaml
	mkdir -p $(PROJECT)/project.xcworkspace/xcshareddata/swiftpm
	[ -e $(PROJECT)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved ] || \
		printf '{\n  "pins" : [\n\n  ],\n  "version" : 3\n}\n' > $(PROJECT)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

lint: ## SwiftLint in checking mode
	$(SWIFTLINT)
