# stack.mk plus the targets of a stack that is an Xcode app; included last.

include ../scripts/stack.mk

generate: ## Regenerate the Xcode project from project.yaml
	xcodegen generate --quiet --spec project.yaml

lint: ## SwiftLint in checking mode
	$(SWIFTLINT)
