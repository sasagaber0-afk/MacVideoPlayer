import DesignSystem
import Domain
import SwiftUI

public enum VideoStudioTab: String, CaseIterable, Identifiable {
    case zoomPan = "Zoom & Pan"
    case transform = "Transform"
    case image = "Image"
    case presets = "Presets"

    public var compactTitle: String {
        switch self {
        case .zoomPan: "Zoom"
        case .transform: "Transform"
        case .image: "Image"
        case .presets: "Presets"
        }
    }

    public var systemImage: String {
        switch self {
        case .zoomPan: "magnifyingglass"
        case .transform: "crop.rotate"
        case .image: "slider.horizontal.3"
        case .presets: "sparkles.rectangle.stack"
        }
    }

    public var id: String { rawValue }
}

private struct VideoStudioZoomPanTabView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @ObservedObject var transformDisplay: VideoTransformDisplayModel

    var body: some View {
        let zoom = transformDisplay.zoom
        let pan = transformDisplay.pan
        let canPan = zoom.scale > 1.001 || zoom.mode == .fill || zoom.mode == .original || zoom.mode == .fitToWidth || zoom.mode == .fitToHeight

        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
                HStack {
                    Text("Zoom")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(zoom.percentageLabel)
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .accessibilityIdentifier("videoStudio.zoomPercentage")
                }

                HStack(spacing: 8) {
                    Button {
                        viewModel.zoomOut()
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .controlSize(.small)
                    .disabled(zoom.scale <= ZoomState.minScale + 0.005)
                    .accessibilityIdentifier("videoStudio.zoomOutButton")
                    .accessibilityLabel("Zoom Out")

                    Slider(
                        value: Binding(
                            get: { zoom.scale },
                            set: { viewModel.setInteractiveZoomScale($0) }
                        ),
                        in: ZoomState.minScale...ZoomState.maxScale,
                        step: 0.05,
                        onEditingChanged: { editing in
                            if !editing {
                                viewModel.endInteractiveVideoTransformGesture()
                            }
                        }
                    )
                    .accessibilityIdentifier("videoStudio.zoomSlider")
                    .accessibilityLabel("Zoom Scale")

                    Button {
                        viewModel.zoomIn()
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .controlSize(.small)
                    .disabled(zoom.scale >= ZoomState.maxScale - 0.005)
                    .accessibilityIdentifier("videoStudio.zoomInButton")
                    .accessibilityLabel("Zoom In")
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    zoomModeButton(.fit, label: "Fit", id: "videoStudio.zoomFit")
                    zoomModeButton(.fill, label: "Fill", id: "videoStudio.zoomFill")
                    zoomModeButton(.original, label: "100%", id: "videoStudio.zoomOriginal")
                    zoomModeButton(.fitToWidth, label: "Fit W", id: "videoStudio.zoomFitWidth")
                    zoomModeButton(.fitToHeight, label: "Fit H", id: "videoStudio.zoomFitHeight")
                    Button {
                        viewModel.resetZoomAndPan()
                    } label: {
                        Text("Reset")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(viewModel.shortcutTooltip("Reset Zoom & Pan", for: .resetZoomAndPan))
                    .accessibilityIdentifier("videoStudio.resetZoomButton")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
                HStack {
                    Text("Pan Position")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Center") {
                        viewModel.resetPan()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    .disabled(pan.isCentered)
                    .accessibilityIdentifier("videoStudio.resetPanButton")
                }

                let panBound = max(0.05, ZoomPanGeometry.maxPan(forScale: zoom.scale, mode: zoom.mode))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(String(format: "Horizontal: %+.2f", pan.x))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Button("Reset") { viewModel.setPan(PanState(x: 0, y: pan.y)) }
                            .font(.caption2)
                            .buttonStyle(.link)
                    }
                    Slider(
                        value: Binding(
                            get: { pan.x },
                            set: { viewModel.setInteractivePan(PanState(x: $0, y: pan.y)) }
                        ),
                        in: -panBound...panBound,
                        step: 0.01,
                        onEditingChanged: { editing in
                            if !editing { viewModel.endInteractiveVideoTransformGesture() }
                        }
                    )
                }
                .disabled(!canPan)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(String(format: "Vertical: %+.2f", pan.y))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Button("Reset") { viewModel.setPan(PanState(x: pan.x, y: 0)) }
                            .font(.caption2)
                            .buttonStyle(.link)
                    }
                    Slider(
                        value: Binding(
                            get: { pan.y },
                            set: { viewModel.setInteractivePan(PanState(x: pan.x, y: $0)) }
                        ),
                        in: -panBound...panBound,
                        step: 0.01,
                        onEditingChanged: { editing in
                            if !editing { viewModel.endInteractiveVideoTransformGesture() }
                        }
                    )
                }
                .disabled(!canPan)

                Text(canPan ? "Two-finger scroll or drag on the video canvas to pan; pinch to zoom." : "Zoom in above 100% or choose Fill / 100% to pan.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func zoomModeButton(_ mode: ZoomPresetMode, label: String, id: String) -> some View {
        let isActive = transformDisplay.zoom.mode == mode
        return Button {
            viewModel.setZoomMode(mode)
        } label: {
            Text(label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(isActive ? .accentColor : .secondary.opacity(0.25))
        .controlSize(.small)
        .accessibilityIdentifier(id)
    }
}

public struct VideoStudioView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @State private var customPresetName: String = ""
    @State private var renameTargetID: String?
    @State private var renameDraft: String = ""
    @State private var customAspectWidth: String = "16"
    @State private var customAspectHeight: String = "10"

    private var selectedTabBinding: Binding<VideoStudioTab> {
        Binding(
            get: { VideoStudioTab(rawValue: viewModel.selectedVideoStudioTabRaw) ?? .zoomPan },
            set: { viewModel.selectedVideoStudioTabRaw = $0.rawValue }
        )
    }

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let selectedTab = selectedTabBinding.wrappedValue
        let tabItems = VideoStudioTab.allCases.map { tab in
            NativePanelTabItem(
                tab: tab,
                title: tab.rawValue,
                compactTitle: tab.compactTitle,
                systemImage: tab.systemImage,
                accessibilityID: "videoStudio.tab.\(tab.id)"
            )
        }
        VStack(spacing: 0) {
            header
            Divider()
            NativePanelTabBar(items: tabItems, selection: selectedTabBinding, panelWidth: 344)
                .padding(.horizontal, MVPDesignTokens.Spacing.md)
                .padding(.vertical, MVPDesignTokens.Spacing.sm)
                .accessibilityIdentifier("videoStudio.tabPicker")

            ScrollView {
                VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
                    switch selectedTab {
                    case .zoomPan:
                        VideoStudioZoomPanTabView(viewModel: viewModel, transformDisplay: viewModel.videoTransformDisplay)
                    case .transform: transformTab
                    case .image: imageTab
                    case .presets: presetsTab
                    }
                }
                .padding(MVPDesignTokens.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footer
        }
        .frame(width: 344)
        .frame(maxHeight: .infinity)
        .background(.regularMaterial)
        .clipped()
        .accessibilityIdentifier("player.videoStudio")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Video Studio")
                    .font(MVPDesignTokens.Typography.section)
                if viewModel.isVideoStyleModifiedFromPreset {
                    Text("Modified from preset")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                } else if !viewModel.videoStudioState.isDefault {
                    Text("Custom adjustments active")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                viewModel.isVideoStudioPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("videoStudio.closeButton")
            .accessibilityLabel("Close Video Studio")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm + 2)
    }

    // MARK: - Transform (Aspect Ratio, Crop, Rotation, Flip)

    private var transformTab: some View {
        let t = viewModel.videoStudioState.transform
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Aspect Ratio")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(t.aspectRatio.displayTitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(AspectRatioMode.standardCases, id: \.self) { ratio in
                        let selected = t.aspectRatio == ratio
                        Button {
                            viewModel.setAspectRatio(ratio)
                        } label: {
                            Text(ratio.displayTitle)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(selected ? .accentColor : .secondary.opacity(0.25))
                        .controlSize(.small)
                        .accessibilityIdentifier("videoStudio.aspect.\(ratio.displayTitle)")
                    }
                }

                HStack(spacing: 6) {
                    TextField("W", text: $customAspectWidth)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 48)
                    Text(":")
                    TextField("H", text: $customAspectHeight)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 48)
                    Button("Apply Custom") {
                        if let w = Double(customAspectWidth), let h = Double(customAspectHeight), w > 0.1, h > 0.1 {
                            viewModel.setAspectRatio(.custom(width: w, height: h))
                        }
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Rotation & Flip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button {
                        viewModel.rotateCounterclockwise()
                    } label: {
                        Label("90° CCW", systemImage: "rotate.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("videoStudio.rotateCCW")

                    Button {
                        viewModel.rotateClockwise()
                    } label: {
                        Label("90° CW", systemImage: "rotate.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("videoStudio.rotateCW")

                    Spacer()
                    Text(t.rotation.displayTitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Picker("Angle", selection: Binding(
                    get: { t.rotation },
                    set: { viewModel.setRotation($0) }
                )) {
                    ForEach(VideoRotation.allCases) { rot in
                        Text(rot.displayTitle).tag(rot)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Toggle("Flip H", isOn: Binding(
                        get: { t.flipHorizontal },
                        set: { _ in viewModel.toggleFlipHorizontal() }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .accessibilityIdentifier("videoStudio.flipH")

                    Toggle("Flip V", isOn: Binding(
                        get: { t.flipVertical },
                        set: { _ in viewModel.toggleFlipVertical() }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .accessibilityIdentifier("videoStudio.flipV")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Display Crop (%)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if t.crop.isActive {
                        Text("\(Int(t.crop.visibleWidthPercent))×\(Int(t.crop.visibleHeightPercent))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }
                    Button("Reset") {
                        viewModel.resetCrop()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    .disabled(!t.crop.isActive)
                    .accessibilityIdentifier("videoStudio.resetCropButton")
                }

                sliderRow(
                    label: "Top: \(Int(t.crop.topPercent))%",
                    value: Binding(get: { t.crop.topPercent }, set: { v in viewModel.updateCrop { $0.topPercent = v } }),
                    range: 0...40, step: 1,
                    onReset: { viewModel.updateCrop { $0.topPercent = 0 } }
                )
                sliderRow(
                    label: "Bottom: \(Int(t.crop.bottomPercent))%",
                    value: Binding(get: { t.crop.bottomPercent }, set: { v in viewModel.updateCrop { $0.bottomPercent = v } }),
                    range: 0...40, step: 1,
                    onReset: { viewModel.updateCrop { $0.bottomPercent = 0 } }
                )
                sliderRow(
                    label: "Left: \(Int(t.crop.leftPercent))%",
                    value: Binding(get: { t.crop.leftPercent }, set: { v in viewModel.updateCrop { $0.leftPercent = v } }),
                    range: 0...40, step: 1,
                    onReset: { viewModel.updateCrop { $0.leftPercent = 0 } }
                )
                sliderRow(
                    label: "Right: \(Int(t.crop.rightPercent))%",
                    value: Binding(get: { t.crop.rightPercent }, set: { v in viewModel.updateCrop { $0.rightPercent = v } }),
                    range: 0...40, step: 1,
                    onReset: { viewModel.updateCrop { $0.rightPercent = 0 } }
                )
            }
        }
    }

    // MARK: - Image Adjustments

    private var imageTab: some View {
        let adj = viewModel.videoStudioState.adjustments
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            HStack {
                Text("Color & Clarity")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset Image") {
                    viewModel.resetVideoAdjustments()
                }
                .font(.caption)
                .buttonStyle(.link)
                .disabled(adj.isDefault)
                .accessibilityIdentifier("videoStudio.resetImageButton")
            }

            sliderRow(
                label: String(format: "Brightness: %+.0f", adj.brightness),
                value: Binding(get: { adj.brightness }, set: { v in viewModel.updateVideoAdjustments { $0.brightness = v } }),
                range: -100...100, step: 1,
                onReset: { viewModel.updateVideoAdjustments { $0.brightness = 0 } }
            )
            sliderRow(
                label: String(format: "Contrast: %+.0f", adj.contrast),
                value: Binding(get: { adj.contrast }, set: { v in viewModel.updateVideoAdjustments { $0.contrast = v } }),
                range: -100...100, step: 1,
                onReset: { viewModel.updateVideoAdjustments { $0.contrast = 0 } }
            )
            sliderRow(
                label: String(format: "Saturation: %+.0f", adj.saturation),
                value: Binding(get: { adj.saturation }, set: { v in viewModel.updateVideoAdjustments { $0.saturation = v } }),
                range: -100...100, step: 1,
                onReset: { viewModel.updateVideoAdjustments { $0.saturation = 0 } }
            )
            sliderRow(
                label: String(format: "Gamma: %+.0f", adj.gamma),
                value: Binding(get: { adj.gamma }, set: { v in viewModel.updateVideoAdjustments { $0.gamma = v } }),
                range: -100...100, step: 1,
                onReset: { viewModel.updateVideoAdjustments { $0.gamma = 0 } }
            )
            sliderRow(
                label: String(format: "Hue: %+.0f", adj.hue),
                value: Binding(get: { adj.hue }, set: { v in viewModel.updateVideoAdjustments { $0.hue = v } }),
                range: -100...100, step: 1,
                onReset: { viewModel.updateVideoAdjustments { $0.hue = 0 } }
            )
            sliderRow(
                label: String(format: "Sharpen: %.2f", adj.sharpen),
                value: Binding(get: { adj.sharpen }, set: { v in viewModel.updateVideoAdjustments { $0.sharpen = v } }),
                range: 0...1.5, step: 0.05,
                onReset: { viewModel.updateVideoAdjustments { $0.sharpen = 0 } }
            )

            Text(VideoStudioState.medicalViewingDisclaimer)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
    }

    // MARK: - Presets & Policy

    private var presetsTab: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            Text("Video Presets")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(viewModel.videoPresets) { preset in
                HStack(spacing: 8) {
                    Button {
                        viewModel.applyVideoPreset(preset)
                    } label: {
                        HStack {
                            Image(systemName: viewModel.activeVideoPresetID == preset.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.activeVideoPresetID == preset.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.callout.weight(.medium))
                                Text("Contrast \(Int(preset.state.adjustments.contrast)) · Sharpen \(String(format: "%.2f", preset.state.adjustments.sharpen))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("videoStudio.preset.\(preset.id)")

                    if !preset.isBuiltIn {
                        Button {
                            renameTargetID = preset.id
                            renameDraft = preset.name
                        } label: {
                            Image(systemName: "pencil").font(.caption)
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            viewModel.deleteCustomVideoPreset(id: preset.id)
                        } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 3)
            }

            if let targetID = renameTargetID {
                HStack {
                    TextField("Preset name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        viewModel.renameCustomVideoPreset(id: targetID, newName: renameDraft)
                        renameTargetID = nil
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                TextField("New custom video preset…", text: $customPresetName)
                    .textFieldStyle(.roundedBorder)
                Button("Save") {
                    viewModel.saveCustomVideoPreset(name: customPresetName)
                    customPresetName = ""
                }
                .disabled(customPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .controlSize(.small)
                .accessibilityIdentifier("videoStudio.savePresetButton")
            }

            Button("Restore Built-in Presets") {
                viewModel.restoreBuiltInVideoPresets()
            }
            .font(.caption)
            .buttonStyle(.link)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Zoom & Pan Persistence")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Zoom Persistence", selection: Binding(
                    get: { viewModel.zoomPersistencePolicy },
                    set: { viewModel.setZoomPersistencePolicy($0) }
                )) {
                    ForEach(ZoomPersistencePolicy.allCases) { policy in
                        Text(policy.displayTitle).tag(policy)
                    }
                }
                .labelsHidden()
            }

            Text(VideoStudioState.medicalViewingDisclaimer)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
    }

    private var footer: some View {
        HStack {
            Button("Reset All") {
                viewModel.resetAllVideoStudio()
            }
            .controlSize(.small)
            .accessibilityIdentifier("videoStudio.resetAllButton")

            Spacer()

            Button("Save Profile") {
                viewModel.saveCurrentVideoStateAsProfile()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("videoStudio.saveProfileButton")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm)
    }

    private func sliderRow(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset", action: onReset)
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
