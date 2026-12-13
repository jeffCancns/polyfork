import AppKit
import SwiftUI

/// The native keyboard-shortcut reference sheet of the editor window.
/// Presented as a sheet while `model.state.help` is true.
struct ShortcutsSheet: View {
    let model: EditorModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.interfaceScale) private var envScale
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue

    @State private var sections: [EditorModel.ShortcutSection] = []
    @State private var hasLoaded = false
    @State private var contentHeight: CGFloat = 0
    @State private var isClosing = false

    private var effectiveScale: Double {
        envScale != 1 ? envScale : InterfaceSize.from(interfaceSize).rawValue
    }

    private var scale: CGFloat {
        CGFloat(effectiveScale)
    }

    private var columns: (left: [EditorModel.ShortcutSection], right: [EditorModel.ShortcutSection]) {
        Self.splitColumns(sections)
    }

    private var maxScrollHeight: CGFloat {
        let app = NSApplication.shared
        let screen = app.keyWindow?.screen ?? app.mainWindow?.screen ?? NSScreen.main
        let visibleHeight = screen?.visibleFrame.height ?? 800
        let headerReserve = 72 * scale
        return max(240, (visibleHeight * 0.8).rounded(.down) - headerReserve)
    }

    private var estimatedContentHeight: CGFloat {
        let split = columns
        let leftEstimate = Self.estimatedColumnHeight(split.left, scale: scale)
        let rightEstimate = Self.estimatedColumnHeight(split.right, scale: scale)
        return max(leftEstimate, rightEstimate) + 40 * scale
    }

    private var scrollHeight: CGFloat {
        let target = contentHeight > 0 ? contentHeight : estimatedContentHeight
        return min(target, maxScrollHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 640 * scale)
        .environment(\.interfaceScale, effectiveScale)
        .background {
            Button(role: .cancel, action: close) {
                Text("关闭")
                    .scaledFont(.caption)
            }
            .keyboardShortcut(.cancelAction)
            .focusable(false)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onExitCommand(perform: close)
        .task(id: model.connected) {
            await loadShortcuts()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12 * scale) {
            Text("键盘快捷键")
                .scaledFont(.title2, weight: .semibold)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8 * scale)

            Button(action: close) {
                Text("完成")
                    .scaledFont(.body, weight: .medium)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .fixedSize()
        }
        .padding(.horizontal, 24 * scale)
        .padding(.vertical, 16 * scale)
    }

    @ViewBuilder
    private var content: some View {
        if !sections.isEmpty {
            let split = columns
            ScrollView {
                columnsView(left: split.left, right: split.right)
                    .padding(.horizontal, 24 * scale)
                    .padding(.vertical, 20 * scale)
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onChange(of: proxy.size.height, initial: true) { _, next in
                                    updateContentHeight(next)
                                }
                        }
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: scrollHeight)
        } else if !hasLoaded {
            VStack {
                ProgressView()
                    .controlSize(.regular)
                    .accessibilityLabel("正在加载快捷键")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220 * scale)
        } else {
            VStack(spacing: 12 * scale) {
                Text("暂时无法读取快捷键列表")
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
                Button {
                    hasLoaded = false
                    contentHeight = 0
                    Task { await loadShortcuts() }
                } label: {
                    Text("重试")
                        .scaledFont(.callout, weight: .medium)
                }
                .buttonStyle(.bordered)
                .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220 * scale)
        }
    }

    @ViewBuilder
    private func columnsView(
        left: [EditorModel.ShortcutSection],
        right: [EditorModel.ShortcutSection]
    ) -> some View {
        if right.isEmpty {
            columnView(left)
        } else {
            HStack(alignment: .top, spacing: 24 * scale) {
                columnView(left)
                columnView(right)
            }
        }
    }

    private func columnView(_ items: [EditorModel.ShortcutSection]) -> some View {
        VStack(alignment: .leading, spacing: 22 * scale) {
            ForEach(items) { section in
                ShortcutSectionView(section: section)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func loadShortcuts() async {
        let loaded = await model.shortcuts()
        guard !Task.isCancelled else { return }
        if !loaded.isEmpty {
            sections = loaded
            hasLoaded = true
        } else if model.connected {
            hasLoaded = true
        }
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        Task {
            defer { isClosing = false }
            await model.closeHelp()
            if !model.connected {
                dismiss()
            }
        }
    }

    private func updateContentHeight(_ height: CGFloat) {
        guard height > 0 else { return }
        let rounded = height.rounded(.up)
        if abs(contentHeight - rounded) > 0.5 {
            contentHeight = rounded
        }
    }

    private static func splitColumns(
        _ sections: [EditorModel.ShortcutSection]
    ) -> (left: [EditorModel.ShortcutSection], right: [EditorModel.ShortcutSection]) {
        guard sections.count > 1 else { return (sections, []) }
        var left: [EditorModel.ShortcutSection] = []
        var right: [EditorModel.ShortcutSection] = []
        var leftWeight = 0
        var rightWeight = 0

        for section in sections {
            let weight = section.rows.count * 2 + 3
            if leftWeight <= rightWeight {
                left.append(section)
                leftWeight += weight
            } else {
                right.append(section)
                rightWeight += weight
            }
        }
        return (left, right)
    }

    private static func estimatedColumnHeight(
        _ sections: [EditorModel.ShortcutSection],
        scale: CGFloat
    ) -> CGFloat {
        guard !sections.isEmpty else { return 0 }
        let headerHeight = 24 * scale
        let rowPitch = 29 * scale
        let sectionGap = 22 * scale
        let sectionsHeight = sections.reduce(CGFloat(0)) { partial, section in
            partial + headerHeight + CGFloat(section.rows.count) * rowPitch
        }
        return sectionsHeight + CGFloat(max(0, sections.count - 1)) * sectionGap
    }
}

private struct ShortcutSectionView: View {
    let section: EditorModel.ShortcutSection

    @Environment(\.interfaceScale) private var envScale

    private var scale: CGFloat {
        CGFloat(envScale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            Text(section.section)
                .scaledFont(.subheadline, weight: .semibold)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 7 * scale) {
                ForEach(section.rows) { row in
                    ShortcutRowView(row: row)
                }
            }
        }
    }
}

private struct ShortcutRowView: View {
    let row: EditorModel.ShortcutSection.Row

    @Environment(\.interfaceScale) private var envScale

    private var scale: CGFloat {
        CGFloat(envScale)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8 * scale) {
            Text(row.label)
                .scaledFont(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            KeycapsView(keys: row.keys)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.keys.isEmpty ? row.label : "\(row.label)，\(row.keys)")
    }
}

private struct KeycapsView: View {
    let keys: String

    @Environment(\.interfaceScale) private var envScale

    private var scale: CGFloat {
        CGFloat(envScale)
    }

    var body: some View {
        let caps = Self.splitKeys(keys)
        HStack(alignment: .center, spacing: 3 * scale) {
            ForEach(caps.indices, id: \.self) { index in
                if index > 0 {
                    Text(verbatim: "/")
                        .scaledFont(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                KeycapView(text: caps[index])
            }
        }
        .fixedSize()
    }

    private static func splitKeys(_ raw: String) -> [String] {
        let parts = raw
            .components(separatedBy: " / ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !parts.isEmpty { return parts }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }
}

private struct KeycapView: View {
    let text: String

    @Environment(\.interfaceScale) private var envScale
    @Environment(\.colorScheme) private var colorScheme

    private var scale: CGFloat {
        CGFloat(envScale)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
        Text(text)
            .scaledFont(.subheadline, weight: .medium, monospacedDigits: true)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 6 * scale)
            .padding(.vertical, 2.5 * scale)
            .frame(minWidth: 22 * scale, minHeight: 20 * scale)
            .background {
                shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055))
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12),
                    lineWidth: 1
                )
            }
            .fixedSize()
    }
}
