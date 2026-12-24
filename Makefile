ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
endif

XCODE = xcodebuild -project VaultMonitor.xcodeproj -scheme VaultMonitor \
	-destination 'platform=macOS,arch=arm64' -onlyUsePackageVersionsFromResolvedFile \
	-clonedSourcePackagesDirPath "$(CURDIR)/.build/Xcode/SourcePackages" ARCHS=arm64 $(XCODE_FLAGS)
LOCAL = $(XCODE) -derivedDataPath .build/Xcode
DIST = .build/distribution

.PHONY: app test test-ui dmg release
app:
	$(LOCAL) -configuration Release build

test:
	$(LOCAL) -configuration Debug test

# Full suite, including tests which intentionally activate the app and open menus.
test-ui:
	TEST_RUNNER_VAULTMONITOR_WINDOW_TESTS=1 $(LOCAL) -configuration Debug test

# Sparkle and the distribution signature are confined to the disk image.
dmg:
	bash Scripts/Release/tools.sh
	$(XCODE) -derivedDataPath $(DIST)/Xcode -configuration Release \
		-xcconfig Scripts/Release/Distribution.xcconfig SPARKLE_ROOT="$(CURDIR)/$(DIST)/Sparkle" build
	bash Scripts/Release/dmg.sh "$(DIST)/Xcode/Build/Products/Release/VaultMonitor.app"

release: dmg
	bash Scripts/Release/appcast.sh
