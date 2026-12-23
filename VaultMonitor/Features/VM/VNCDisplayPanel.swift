import SwiftUI

struct VNCDisplayPanel: View {
    @Bindable var viewer: VNCViewer

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Display"), systemImage: "display").font(.groupHeading)
                Spacer()
                if let metrics = viewer.metrics {
                    Text(metrics.resolution + "   ·   \(metrics.fps) FPS").monospacedDigit()
                }
            }
            Picker(tr("Scaling"), selection: $viewer.display.mode) {
                ForEach(VNCDisplayOptions.Mode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
            switch viewer.display.mode {
            case .dynamic:
                Toggle(tr("Request Retina resolution"), isOn: $viewer.display.retina)
                resizeStatus
            case .fit:
                hint(tr("Fit the entire guest screen in the window. Choose Dynamic to change the VM resolution."))
            case .native:
                hint(tr("One guest pixel per display pixel. Hold ⌘ and scroll to pan."))
            case .custom:
                level(tr("Zoom"), $viewer.display.zoom, range: 25...300, step: 5, suffix: "%")
                hint(tr("Hold ⌘ and scroll to pan. 100% corresponds to one guest pixel per display pixel."))
            }
            Divider()
            level(tr("Image quality"), $viewer.display.quality)
            level(tr("Compression"), $viewer.display.compression)
            HStack(spacing: Spacing.control) {
                Text(tr("FPS limit")).frame(width: 158, alignment: .leading)
                Picker(tr("FPS limit"), selection: $viewer.display.fpsLimit) {
                    ForEach(VNCDisplayOptions.limits, id: \.self) { limit in
                        Text(limit == 0 ? tr("Unlimited") : "\(limit) FPS").tag(limit)
                    }
                }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            }
            hint(tr("Higher quality can use more bandwidth. Higher compression can use more CPU. The VNC server may ignore these settings."))
            Divider()
            Toggle(tr("Show FPS and transfer rates"), isOn: $viewer.display.showStats)
            if let metrics = viewer.metrics {
                Text(metrics.traffic).font(.detailText).monospacedDigit().foregroundStyle(Palette.muted)
            }
            HStack {
                Text(tr("Saved for this VM")).font(.detailText).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Reset")) { viewer.display = VNCDisplayOptions() }
                    .buttonStyle(ActionStyle()).disabled(viewer.display == VNCDisplayOptions())
            }
        }.fixedSize(horizontal: false, vertical: true).padding(Spacing.section).frame(width: 386)
    }

    @ViewBuilder private var resizeStatus: some View {
        if let m = viewer.metrics {
            switch m.resize {
            case .applied:
                StateLabel(.init(tr("Applied") + " · " + m.resolution, .active))
            case .waiting:
                hint(tr("Requesting resolution") + " · " + m.target)
            case .unavailable:
                hint(tr("The server has not advertised dynamic resizing. The image is scaled to fit."))
            case .unchanged, .rejected:
                HStack(spacing: Spacing.control) {
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(m.target + " · " + tr("Not applied")).font(.controlLabel).foregroundStyle(Palette.amber)
                        hint(tr("Check VirtIO-GPU in VM settings → Display and the guest display driver."))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button(tr("Retry"), action: viewer.retryResize).buttonStyle(ActionStyle()).fixedSize()
                }
            case .off:
                hint(tr("Requesting resolution"))
            }
        }
        hint(tr("Requires a compatible guest desktop. Retina requests physical pixels and can increase traffic."))
    }

    private func level(_ title: String, _ value: Binding<Int>, range: ClosedRange<Double> = 0...9,
                       step: Double = 1, suffix: String = "") -> some View {
        HStack(spacing: Spacing.control) {
            Text(title).frame(width: 158, alignment: .leading)
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: range, step: step).accessibilityLabel(title)
            Text(String(value.wrappedValue) + suffix).monospacedDigit()
                .frame(width: suffix.isEmpty ? 14 : 43, alignment: .trailing)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}
