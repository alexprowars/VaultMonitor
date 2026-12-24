[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Build and test

You’ll need Xcode 26 or later, Go 1.26 or later, Python 3 and an Apple silicon Mac running macOS Tahoe 26.0 or later. Xcode runs [Agent/build.py](../../Agent/build.py) to cross-compile both Linux agents and package their license notices. The first build downloads the pinned Go modules. The server needs no Go toolchain.

1. Open [VaultMonitor.xcodeproj](../../VaultMonitor.xcodeproj) in Xcode and let Swift Package Manager resolve the [pinned dependencies](../../VaultMonitor.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
2. Select the **VaultMonitor** scheme and **My Mac** destination.
3. Press **⌘R** to run. If Xcode prompts about `SwiftTermBuildInfoPlugin`, review the plugin from [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and enable it for the build.

## Local release

For a local release build, run this command from the repository root.

```sh
xcodebuild -project VaultMonitor.xcodeproj -scheme VaultMonitor \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/Xcode build
```

Xcode writes the app to `.build/Xcode/Build/Products/Release/VaultMonitor.app`.

You can also run `make app` for the same local build. The DMG build adds Sparkle for in-app updates. See the [packaging guide](../../Scripts/Release/README.md) for signing and release instructions.

Xcode packages the local [noVNC](https://github.com/novnc/noVNC/tree/v1.7.0) client and its [notices](../../VaultMonitor/Resources/Licenses/noVNC-LICENSE.txt). To regenerate the viewer after changing [the WebKit bridge](../../Scripts/VNC/viewer.js) or updating the pinned npm dependencies, run `bash Scripts/VNC/build.sh` with Node.js and npm. Normal builds and the server do not require Node.js for VNC.

The app embeds VaultMonitorWidget.appex. The sandboxed extension uses a [read-only file entitlement](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html) for a single JSON snapshot. Keep the path in VaultMonitorWidget.entitlements in sync with WidgetShared/ServerSnapshot.swift. This works with the project's local signing configuration without a provisioned app group. See [WidgetKit refresh scheduling](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date) for timeline behavior.

## Tests

Run `(cd Agent && go test ./... && go vet ./...)` for the collector and SQLite storage. With Docker running, `bash Integration/agent.sh amd64` and `bash Integration/agent.sh arm64` each boot an isolated Debian 13 systemd guest in QEMU. The tests cover installation, monitoring, sudo, updates, rollback, shutdown and both removal options. The guest has no network adapter or access to host folders.

Run `make test` or press **⌘U** in Xcode to run the macOS tests in the background. VaultMonitor keeps its main window closed and skips tests that need visible windows or menus. Run `make test-ui` for the full suite. It opens the main window, native menus and VNC windows and can take focus.

Run `python3 -I Integration/SiteReportTests.py`, `python3 -I Integration/HardwareTests.py` and `python3 -I Integration/WorkerTests.py` for offline server-side tests. With Docker running, `bash Integration/projects.sh` exercises Nginx, PHP-FPM, MariaDB and PostgreSQL in a disposable Debian container. It uses a local test certificate and publishes no ports.

Run `bash Integration/guest-agent.sh` to test the guest service script with systemd, a VirtIO serial port and an offline package repository in an isolated Debian VM. This covers the UUID check, sudo installation, diagnostics, stop, start, restart and removal.

Run `bash Integration/usb.sh` to boot a disposable Debian hypervisor with two identical USB tablets and a USB disk emulated by QEMU. The test uses an inner libvirt guest. It needs no physical USB hardware or host mounts. Use `VM_TEST_PCI=1 bash Integration/usb.sh` to test a virtual IOMMU, GPU, audio and Ethernet devices with Linux VFIO. This test checks the actual QEMU device addresses and the return of the network interface to its host driver after shutdown.

Run `bash Integration/vm.sh` to test package detection, the libvirt test driver, ISO catalog parsing, offline HTTP downloads, template management, disk compaction, compression and booting a disposable QEMU guest after conversion in both directions. The suite also checks VGA and VirtIO-GPU switching, libvirt shared folder definitions, directory identity and snapshot guards. Use `VM_TEST_TRIM=1 bash Integration/vm.sh` for guest-side file exchange, read-only and unmount checks, and to measure space reclaimed by a guest running Debian with ext4 and QEMU Guest Agent. It also sends a VNC resize request, uses `modetest` in the headless guest to select the mode and verifies the new framebuffer size reported by QEMU. These tests use CPU emulation inside Docker with no host volumes, published ports or access to the host hypervisor.

For `bash Integration/projects.sh`, set `VM_TEST_LARAVEL=1` to install Laravel via Composer and check SQLite, MariaDB and PostgreSQL through Nginx. Set `VM_TEST_WORDPRESS=1` to download and verify WP-CLI and install WordPress in the container. Set `VM_TEST_RUNTIME=1` to verify the generated units with `systemd-analyze`, run Node.js behind Nginx and exercise process controls, logs and rollback with a running Supervisor daemon. These tests run without booting systemd.

## Architecture

VaultMonitor uses Swift 6, SwiftUI, and MVVM. Each [feature directory](../../VaultMonitor/Features) groups its views, view models, and server commands. [SessionModels](../../VaultMonitor/App/SessionModels.swift) owns each connection’s state. [SSHRequests](../../VaultMonitor/Core/SSH/SSHRequests.swift) limits concurrency, shares identical reads, and cancels work when the last subscriber leaves.

## Related guides

[Servers and SSH keys](../servers/README.md) · [Overview](../overview/README.md) · [Virtual machines](../vm/README.md)
