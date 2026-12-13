import AppKit
import SwiftUI

/// Native AI comment box anchored to the canvas selection frame.
///
/// Overlaid with `.overlay(alignment: .topLeading)` over the editor's WKWebView;
/// converts `EditorCommentFrame` page CSS coordinates into view points via `zoom`.
struct SelectionCommentBox: View {
    let model: EditorModel
    let zoom: Double

    @Environment(\.interfaceScale) private var scale

    @State private var isOpen = false
    @State private var text = ""
    @State private var submittedID: String?
    @State private var isSubmitting = false
    @State private var measuredCardHeight: Double?
    @State private var isClosedHovered = false
    @State private var isCloseHovered = false
    @State private var isSubmitHovered = false
    @FocusState private var isInputFocused: Bool

    private static let maxTextLength = 4000

    private struct SelectionKey: Equatable {
        let board: String
        let selected: [String]
    }

    private struct Placement {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let maxHeight: Double
    }

    private var ai: EditorAI { model.state.ai }
    private var isBusy: Bool { ai.sending || ai.running }

    private var selectionKey: SelectionKey {
        SelectionKey(board: model.state.board, selected: model.state.selected.sorted())
    }

    private var submittedResult: EditorComment? {
        guard let submittedID else { return nil }
        return ai.comments.first { $0.id == submittedID }
    }

    private var outcomeMessage: String? {
        guard let result = submittedResult,
              result.status != "running",
              result.status != "done" else {
            return nil
        }
        return result.reply.isEmpty ? "已取消" : result.reply
    }

    private var targetLabel: String {
        let selected = model.state.selected
        if selected.count > 1 {
            return "已选 \(selected.count) 个图层"
        }
        if let firstID = selected.first,
           let name = model.state.rows.first(where: { $0.id == firstID })?.name,
           !name.isEmpty {
            return name
        }
        return "所选图层"
    }

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ai.loaded
            && ai.available
            && !ai.sending
            && !ai.running
            && !isSubmitting
    }

    private var visibleFrame: EditorCommentFrame? {
        guard let frame = model.state.commentFrame, isVisible(frame) else { return nil }
        return frame
    }

    private var providerBinding: Binding<String> {
        Binding(
            get: {
                if ai.providers.contains(where: { $0.id == ai.provider }) {
                    return ai.provider
                }
                return ai.providers.first?.id ?? ai.provider
            },
            set: { next in
                guard next != ai.provider else { return }
                Task { await model.setAIProvider(next) }
            }
        )
    }

    private var isComposingText: Bool {
        (NSApp?.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if let frame = visibleFrame {
                let layout = placement(for: frame)
                Group {
                    if isOpen {
                        openCard(layout: layout)
                    } else {
                        closedButton(layout: layout)
                    }
                }
                .offset(x: layout.x, y: layout.y)
            }
        }
        .onChange(of: selectionKey) { _, _ in
            resetForSelectionChange()
        }
        .onChange(of: submittedResult?.status) { _, status in
            if status == "done" {
                handleSubmittedDone()
            }
        }
    }

    // MARK: - Closed Button

    private func closedButton(layout: Placement) -> some View {
        let count = model.state.selected.count
        let a11yLabel = count > 1 ? "AI 评论，修改 \(count) 个图层" : "AI 评论"

        return Button {
            open()
        } label: {
            ZStack {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.accentColor)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "sparkles")
                        .scaledFont(.title3, weight: .medium)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: layout.width, height: layout.height)
            .background(.regularMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .fill(Color.accentColor.opacity(isClosedHovered ? 0.12 : 0))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
            )
            .contentShape(Capsule())
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { isClosedHovered = $0 }
        .help(isBusy ? "正在修改" : "AI 评论")
        .accessibilityLabel(a11yLabel)
    }

    // MARK: - Open Card

    private func openCard(layout: Placement) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
        let needsScroll = (measuredCardHeight ?? 0) > layout.maxHeight + 0.5

        return ScrollView(.vertical) {
            cardContent
                .padding(12 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Double.self) { proxy in
                    Double(proxy.size.height)
                } action: { newHeight in
                    guard newHeight > 0, newHeight.isFinite else { return }
                    if let current = measuredCardHeight, abs(current - newHeight) < 0.5 {
                        return
                    }
                    measuredCardHeight = newHeight
                }
        }
        .scrollDisabled(!needsScroll)
        .scrollIndicators(needsScroll ? .automatic : .hidden)
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
        .background(.regularMaterial, in: cardShape)
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI 评论改图")
        .onKeyPress(.escape, phases: .down) { _ in
            if isComposingText { return .ignored }
            close()
            return .handled
        }
        .onExitCommand {
            if !isComposingText {
                close()
            }
        }
        .task {
            if !isBusy {
                isInputFocused = true
            }
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            cardHeader
            commentField
            statusMessages
            cardFooter
        }
    }

    private var cardHeader: some View {
        HStack(spacing: 6 * scale) {
            Text(targetLabel)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(targetLabel)

            if !ai.providers.isEmpty {
                Picker("改图 AI", selection: providerBinding) {
                    ForEach(ai.providers) { provider in
                        Text(provider.available ? provider.name : "\(provider.name) · 未检测到")
                            .scaledFont(.caption)
                            .tag(provider.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 116 * scale, alignment: .trailing)
                .layoutPriority(1)
                .disabled(isBusy)
                .accessibilityLabel("改图 AI")
            }

            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .scaledFont(.caption, weight: .semibold)
                    .foregroundStyle(
                        isCloseHovered
                            ? HierarchicalShapeStyle.primary
                            : HierarchicalShapeStyle.secondary
                    )
                    .frame(width: 20 * scale, height: 20 * scale)
                    .background(
                        Circle()
                            .fill(Color.primary.opacity(isCloseHovered ? 0.08 : 0))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .layoutPriority(2)
            .onHover { isCloseHovered = $0 }
            .help("收起 AI 评论")
            .accessibilityLabel("收起 AI 评论")
        }
    }

    private var commentField: some View {
        let fieldShape = RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)

        return TextField("修改意见", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .scaledFont(.callout)
            .lineLimit(3...6)
            .focused($isInputFocused)
            .disabled(isBusy)
            .onKeyPress(.return, phases: .down) { press in
                if isComposingText || press.modifiers.contains(.shift) {
                    return .ignored
                }
                submit()
                return .handled
            }
            .onChange(of: text) { _, next in
                if next.count > Self.maxTextLength {
                    text = String(next.prefix(Self.maxTextLength))
                }
            }
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 6 * scale)
            .background(
                fieldShape.fill(Color(nsColor: .textBackgroundColor).opacity(0.65))
            )
            .overlay(
                fieldShape.strokeBorder(
                    isInputFocused
                        ? Color.accentColor.opacity(0.45)
                        : Color(nsColor: .separatorColor).opacity(0.6),
                    lineWidth: 1
                )
            )
            .accessibilityLabel("AI 修改意见")
    }

    @ViewBuilder
    private var statusMessages: some View {
        if !ai.error.isEmpty {
            Text(ai.error)
                .scaledFont(.caption)
                .foregroundStyle(Color.accentColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if let outcomeMessage {
            Text(outcomeMessage)
                .scaledFont(.caption)
                .foregroundStyle(Color.accentColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !ai.available && ai.loaded {
            HStack(spacing: 0) {
                Text("未检测到 AI。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await model.detectAI() }
                } label: {
                    Text("重新检测")
                        .scaledFont(.caption)
                }
                .buttonStyle(.link)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cardFooter: some View {
        let submitSize = 28 * scale

        return HStack(spacing: 8 * scale) {
            Spacer(minLength: 0)

            if isBusy {
                Text("正在修改")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }

            if ai.running {
                Button {
                    Task { await model.cancelComment() }
                } label: {
                    Text("取消")
                        .scaledFont(.subheadline, weight: .medium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(ai.cancelling)
            } else {
                Button {
                    submit()
                } label: {
                    Image(systemName: "arrow.up")
                        .scaledFont(.body, weight: .semibold)
                        .foregroundStyle(Color.white)
                        .frame(width: submitSize, height: submitSize)
                        .background(
                            Circle()
                                .fill(canSubmit ? Color.accentColor : Color.accentColor.opacity(0.35))
                        )
                        .overlay(
                            Circle()
                                .fill(Color.white.opacity(canSubmit && isSubmitHovered ? 0.14 : 0))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
                .onHover { isSubmitHovered = $0 }
                .help("提交修改（Enter）")
                .accessibilityLabel("提交修改")
            }
        }
    }

    // MARK: - Placement Maths

    private func isVisible(_ frame: EditorCommentFrame) -> Bool {
        guard zoom > 0, zoom.isFinite,
              frame.left.isFinite, frame.top.isFinite,
              frame.right.isFinite, frame.bottom.isFinite,
              frame.width.isFinite, frame.height.isFinite,
              frame.stageX.isFinite, frame.stageY.isFinite else {
            return false
        }
        return frame.width > 40
            && frame.height > 40
            && frame.right >= 0
            && frame.left <= frame.width
            && frame.bottom >= 0
            && frame.top <= frame.height
    }

    private func placement(for frame: EditorCommentFrame) -> Placement {
        let stageW = frame.width * zoom
        let stageH = frame.height * zoom
        let selTop = frame.top * zoom
        let selRight = frame.right * zoom
        let selBottom = frame.bottom * zoom

        let margin = 12 * scale
        let gap = 14 * scale
        let closedSize = 32 * scale
        let openWidth = 280 * scale

        let maxHeight = max(40 * scale, stageH - margin * 2)
        let width = max(1, min(isOpen ? openWidth : closedSize, stageW - margin * 2))
        let height = isOpen ? min(measuredCardHeight ?? (200 * scale), maxHeight) : closedSize

        // Prefer the right side; near an edge, tuck above or below the selection.
        let onRight = selRight + gap + width <= stageW - margin
        let desiredLeft = onRight ? selRight + gap : selRight - width
        let localLeft = max(margin, min(desiredLeft, stageW - width - margin))

        let desiredTop: Double
        if onRight {
            desiredTop = selTop
        } else if selTop - height - gap >= margin {
            desiredTop = selTop - height - gap
        } else {
            desiredTop = selBottom + gap
        }
        let localTop = max(margin, min(desiredTop, stageH - height - margin))

        return Placement(
            x: frame.stageX * zoom + localLeft,
            y: frame.stageY * zoom + localTop,
            width: width,
            height: height,
            maxHeight: maxHeight
        )
    }

    // MARK: - Actions

    private func open() {
        isClosedHovered = false
        isOpen = true
    }

    private func close() {
        isInputFocused = false
        isOpen = false
        isCloseHovered = false
        isSubmitHovered = false
    }

    private func submit() {
        guard canSubmit else { return }
        let body = text
        let key = selectionKey
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            guard let id = await model.submitCommentID(body) else { return }
            guard selectionKey == key else { return }
            submittedID = id
            if model.state.ai.comments.first(where: { $0.id == id })?.status == "done" {
                handleSubmittedDone()
            }
        }
    }

    private func handleSubmittedDone() {
        text = ""
        isOpen = false
        isInputFocused = false
        submittedID = nil
        isCloseHovered = false
        isSubmitHovered = false
    }

    private func resetForSelectionChange() {
        isOpen = false
        isInputFocused = false
        text = ""
        submittedID = nil
        measuredCardHeight = nil
        isClosedHovered = false
        isCloseHovered = false
        isSubmitHovered = false
    }
}
