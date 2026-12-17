SWIFT = swiftc -module-cache-path .build/modules -swift-version 5
.PHONY: all test install integration split-integration
all: .build/mergeapp

.build/mergeapp: Sources/*.swift
	mkdir -p .build
	$(SWIFT) -O $^ -o $@

test: all
	$(SWIFT) Sources/Layout.swift Sources/Arguments.swift Sources/Windows.swift Sources/NativeSplit.swift Tests/Unit.swift Tests/Split.swift -o .build/unit
	.build/unit
	zsh -f Tests/completion.zsh
	zsh -f Tests/completion.zsh --autoload

integration: all .build/integration
	.build/integration --screen-saver
	.build/integration

split-integration: .build/integration
	.build/integration --split-view
	.build/integration --split-view --unsupported

.build/integration: Sources/*.swift Tests/*.swift
	mkdir -p .build/tests
	$(SWIFT) -D INTEGRATION -O Sources/*.swift -o .build/tests/mergeapp
	$(SWIFT) Tests/Window.swift -o .build/window
	$(SWIFT) Sources/Arguments.swift Sources/Layout.swift Sources/Windows.swift Tests/Integration.swift Tests/NativeDrag.swift -o .build/integration

install: all
	zsh install.zsh
