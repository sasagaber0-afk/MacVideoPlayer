import AppKit
import DesignSystem
import Domain
import SwiftUI

private enum SubtitleStudioTab: String, CaseIterable, Identifiable {
    case presets = "Presets"
    case typography = "Text"
    case effects = "Style"
    case layout = "Timing & Layout"

    var compactTitle: String {
        switch self {
        case .presets: "Presets"
        case .typography: "Text"
        case .effects: "Style"
        case .layout: "Layout"
        }
    }

    var systemImage: String {
        switch self {
        case .presets: "sparkles.rectangle.stack"
        case .typography: "textformat"
        case .effects: "shadow"
        case .layout: "slider.vertical.3"
        }
    }

    var id: String { rawValue }
}

public struct SubtitleStudioView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @State private var selectedTab: SubtitleStudioTab = .presets
    @State private var customPresetName: String = ""
    @State private var renameTargetID: String?
    @State private var renameDraft: String = ""

    private static let recommendedFonts = ["Geeza Pro", "SF Arabic", "Helvetica Neue", "Arial", "Menlo"]
    private static let colorSwatches: [(name: String, hex: String)] = [
        ("White", "#FFFFFFFF"),
        ("Warm Cream", "#FFF8E7FF"),
        ("Yellow", "#FFEB3BFF"),
        ("Cyan", "#4DD0E1FF"),
        ("Black", "#000000FF")
    ]

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let tabItems = SubtitleStudioTab.allCases.map { tab in
            NativePanelTabItem(
                tab: tab,
                title: tab.rawValue,
                compactTitle: tab.compactTitle,
                systemImage: tab.systemImage,
                accessibilityID: "subtitleStudio.tab.\(tab.id)"
            )
        }
        VStack(spacing: 0) {
            header
            Divider()
            NativePanelTabBar(items: tabItems, selection: $selectedTab, panelWidth: 344)
                .padding(.horizontal, MVPDesignTokens.Spacing.md)
                .padding(.vertical, MVPDesignTokens.Spacing.sm)
                .accessibilityIdentifier("subtitleStudio.tabPicker")

            ScrollView {
                VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
                    switch selectedTab {
                    case .presets: presetsTab
                    case .typography: typographyTab
                    case .effects: effectsTab
                    case .layout: layoutAndDualTab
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
        .accessibilityIdentifier("player.subtitleStudio")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Subtitle Studio")
                    .font(MVPDesignTokens.Typography.section)
                if viewModel.isSubtitleStyleModifiedFromPreset {
                    Text("Modified from preset")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                }
            }
            Spacer()
            Button {
                viewModel.isSubtitleStudioPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("subtitleStudio.closeButton")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm + 2)
    }

    private var presetsTab: some View {
        VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.sm) {
            Text("Built-in & Custom Presets")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(viewModel.subtitlePresets) { preset in
                HStack(spacing: 8) {
                    Button {
                        viewModel.applySubtitlePreset(preset)
                    } label: {
                        HStack {
                            Image(systemName: viewModel.activeSubtitlePresetID == preset.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.activeSubtitlePresetID == preset.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.callout.weight(.medium))
                                Text("\(preset.style.fontFamily) · \(Int(preset.style.fontSize))pt")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("subtitleStudio.preset.\(preset.id)")

                    if !preset.isBuiltIn {
                        Button {
                            renameTargetID = preset.id
                            renameDraft = preset.name
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .help("Rename Custom Preset")

                        Button(role: .destructive) {
                            viewModel.deleteCustomSubtitlePreset(id: preset.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .help("Delete Custom Preset")
                    }
                }
                .padding(.vertical, 4)
            }

            if let targetID = renameTargetID {
                HStack {
                    TextField("Preset name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        viewModel.renameCustomSubtitlePreset(id: targetID, newName: renameDraft)
                        renameTargetID = nil
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                TextField("New custom preset name…", text: $customPresetName)
                    .textFieldStyle(.roundedBorder)
                Button("Save") {
                    viewModel.saveCustomSubtitlePreset(name: customPresetName)
                    customPresetName = ""
                }
                .disabled(customPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .controlSize(.small)
                .accessibilityIdentifier("subtitleStudio.savePresetButton")
            }

            Button("Restore Built-in Presets") {
                viewModel.restoreBuiltInSubtitlePresets()
            }
            .font(.caption)
            .buttonStyle(.link)
        }
    }

    private var typographyTab: some View {
        let style = viewModel.subtitleStyle
        let allFonts = Self.recommendedFonts + NSFontManager.shared.availableFontFamilies.filter { !Self.recommendedFonts.contains($0) }.prefix(30)
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Font Family")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Font", selection: Binding(
                    get: { style.fontFamily },
                    set: { val in viewModel.updateSubtitleStyle { $0.fontFamily = val } }
                )) {
                    ForEach(allFonts, id: \.self) { fam in
                        Text(fam).font(.custom(fam, size: 13)).tag(fam)
                    }
                }
                .labelsHidden()
            }

            sliderRow(
                label: "Size: \(Int(style.fontSize)) pt",
                value: Binding(get: { style.fontSize }, set: { v in viewModel.updateSubtitleStyle { $0.fontSize = v } }),
                range: 16...84, step: 1
            )

            HStack {
                Toggle("Bold", isOn: Binding(get: { style.isBold }, set: { v in viewModel.updateSubtitleStyle { $0.isBold = v } }))
                Toggle("Italic", isOn: Binding(get: { style.isItalic }, set: { v in viewModel.updateSubtitleStyle { $0.isItalic = v } }))
            }

            colorSwatchRow(
                title: "Text Color",
                selectedHex: style.textColorHex,
                onSelect: { hex in viewModel.updateSubtitleStyle { $0.textColorHex = hex } }
            )

            sliderRow(
                label: "Line Spacing: \(Int(style.lineSpacing))",
                value: Binding(get: { style.lineSpacing }, set: { v in viewModel.updateSubtitleStyle { $0.lineSpacing = v } }),
                range: 0...20, step: 1
            )

            sliderRow(
                label: "Max Width: \(style.maxLineWidthPercent)%",
                value: Binding(get: { Double(style.maxLineWidthPercent) }, set: { v in viewModel.updateSubtitleStyle { $0.maxLineWidthPercent = Int(v) } }),
                range: 40...100, step: 2
            )

            // Live bilingual preview sample
            Text("معدل eGFR < 30 mL/min/1.73m²")
                .font(.custom(style.fontFamily, size: 14).weight(style.isBold ? .bold : .regular))
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(.white)
        }
    }

    private var effectsTab: some View {
        let style = viewModel.subtitleStyle
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            colorSwatchRow(
                title: "Outline Color",
                selectedHex: style.outlineColorHex,
                onSelect: { hex in viewModel.updateSubtitleStyle { $0.outlineColorHex = hex } }
            )

            sliderRow(
                label: String(format: "Outline Thickness: %.1f", style.outlineThickness),
                value: Binding(get: { style.outlineThickness }, set: { v in viewModel.updateSubtitleStyle { $0.outlineThickness = v } }),
                range: 0...6, step: 0.2
            )

            Divider()

            Toggle("Drop Shadow", isOn: Binding(get: { style.shadowEnabled }, set: { v in viewModel.updateSubtitleStyle { $0.shadowEnabled = v } }))
            if style.shadowEnabled {
                sliderRow(
                    label: "Shadow Opacity: \(Int(style.shadowOpacity * 100))%",
                    value: Binding(get: { style.shadowOpacity }, set: { v in viewModel.updateSubtitleStyle { $0.shadowOpacity = v } }),
                    range: 0...1, step: 0.05
                )
                sliderRow(
                    label: String(format: "Shadow Offset: %.1f", style.shadowOffset),
                    value: Binding(get: { style.shadowOffset }, set: { v in viewModel.updateSubtitleStyle { $0.shadowOffset = v } }),
                    range: 0...6, step: 0.2
                )
            }

            Divider()

            Toggle("Background Box", isOn: Binding(get: { style.backgroundEnabled }, set: { v in viewModel.updateSubtitleStyle { $0.backgroundEnabled = v } }))
            if style.backgroundEnabled {
                colorSwatchRow(
                    title: "Background Color",
                    selectedHex: style.backgroundColorHex,
                    onSelect: { hex in viewModel.updateSubtitleStyle { $0.backgroundColorHex = hex } }
                )
                sliderRow(
                    label: "Background Opacity: \(Int(style.backgroundOpacity * 100))%",
                    value: Binding(get: { style.backgroundOpacity }, set: { v in viewModel.updateSubtitleStyle { $0.backgroundOpacity = v } }),
                    range: 0.1...1.0, step: 0.05
                )
            }
        }
    }

    private var layoutAndDualTab: some View {
        let style = viewModel.subtitleStyle
        return VStack(alignment: .leading, spacing: MVPDesignTokens.Spacing.md) {
            Picker("Vertical Position", selection: Binding(
                get: { style.verticalAlignment },
                set: { v in viewModel.updateSubtitleStyle { $0.verticalAlignment = v } }
            )) {
                ForEach(SubtitleVerticalAlignment.allCases) { pos in
                    Text(pos.displayTitle).tag(pos)
                }
            }

            Picker("Alignment", selection: Binding(
                get: { style.horizontalAlignment },
                set: { v in viewModel.updateSubtitleStyle { $0.horizontalAlignment = v } }
            )) {
                ForEach(SubtitleHorizontalAlignment.allCases) { align in
                    Text(align.displayTitle).tag(align)
                }
            }
            .pickerStyle(.segmented)

            sliderRow(
                label: "Bottom / Top Margin: \(Int(style.marginY)) px",
                value: Binding(get: { style.marginY }, set: { v in viewModel.updateSubtitleStyle { $0.marginY = v } }),
                range: 10...200, step: 2
            )

            sliderRow(
                label: "Side Margin: \(Int(style.marginX)) px",
                value: Binding(get: { style.marginX }, set: { v in viewModel.updateSubtitleStyle { $0.marginX = v } }),
                range: 10...180, step: 2
            )

            Divider()

            Toggle("Arabic RTL / BiDi Normalization", isOn: Binding(
                get: { style.bidiNormalizationEnabled },
                set: { v in viewModel.updateSubtitleStyle { $0.bidiNormalizationEnabled = v } }
            ))
            Text("Fixes ASS Encoding:1 LTR fallback and isolates mixed `<` / `>` medical comparisons without modifying source files.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if viewModel.capabilities.supportsDualSubtitles {
                Divider()
                Text("Dual Subtitles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                sliderRow(
                    label: "Secondary Track Position: \(viewModel.secondarySubtitlePosition)%",
                    value: Binding(
                        get: { Double(viewModel.secondarySubtitlePosition) },
                        set: { v in viewModel.setSecondarySubtitlePosition(Int(v)) }
                    ),
                    range: 0...95, step: 2
                )
                Text("Secondary track shares font/color styling with primary in libmpv.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Subtitle Timing & Delay")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(SyncDelay.format(viewModel.state.subtitleDelay))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .accessibilityIdentifier("subtitleStudio.delayValue")
                }

                HStack(spacing: 6) {
                    Button("−100ms") {
                        Task { await viewModel.adjustSubtitleDelay(by: -SyncDelay.coarseStep) }
                    }
                    .controlSize(.small)
                    Button("−10ms") {
                        Task { await viewModel.adjustSubtitleDelay(by: -SyncDelay.fineStep) }
                    }
                    .controlSize(.small)
                    Button("+10ms") {
                        Task { await viewModel.adjustSubtitleDelay(by: SyncDelay.fineStep) }
                    }
                    .controlSize(.small)
                    Button("+100ms") {
                        Task { await viewModel.adjustSubtitleDelay(by: SyncDelay.coarseStep) }
                    }
                    .controlSize(.small)
                    Spacer(minLength: 0)
                    Button("Reset") {
                        Task { await viewModel.resetSubtitleDelay() }
                    }
                    .controlSize(.small)
                    .disabled(viewModel.state.subtitleDelay == 0)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Reset") {
                viewModel.resetCurrentVideoSubtitleStyle()
            }
            .controlSize(.small)
            .accessibilityIdentifier("subtitleStudio.resetButton")

            Spacer()

            Button("Save as Default") {
                viewModel.saveCurrentStyleAsProfileDefault()
            }
            .controlSize(.small)
            .accessibilityIdentifier("subtitleStudio.saveDefaultButton")
        }
        .padding(.horizontal, MVPDesignTokens.Spacing.md)
        .padding(.vertical, MVPDesignTokens.Spacing.sm)
    }

    private func sliderRow(label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.monospacedDigit())
            Slider(value: value, in: range, step: step)
        }
    }

    private func colorSwatchRow(title: String, selectedHex: String, onSelect: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(Self.colorSwatches, id: \.hex) { swatch in
                    Button {
                        onSelect(swatch.hex)
                    } label: {
                        Circle()
                            .fill(swatchColor(swatch.hex))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .strokeBorder(selectedHex.uppercased() == swatch.hex ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: selectedHex.uppercased() == swatch.hex ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(swatch.name)
                }
            }
        }
    }

    private func swatchColor(_ hex: String) -> Color {
        switch hex.uppercased() {
        case "#FFF8E7FF": Color(red: 1.0, green: 0.97, blue: 0.90)
        case "#FFEB3BFF": Color(red: 1.0, green: 0.92, blue: 0.23)
        case "#4DD0E1FF": Color(red: 0.30, green: 0.82, blue: 0.88)
        case "#000000FF": .black
        default: .white
        }
    }
}
