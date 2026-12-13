import AppKit
import SwiftUI

/// The native macOS "AI改图" inspector panel on the right edge of the editor
/// window, paired with `PropertiesPanel`. Reads conversation state from
/// `model.state.ai` and forwards actions through `EditorModel`.
struct CommentsPanelView: View {
    let model: EditorModel

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var text = ""
    @State private var submitting = false
    @State private var cancellingLocally = false
    @State private var detecting = false
    @State private var startOverHovered = false
    @State private var refreshHovered = false
    @FocusState private var composerFocused: Bool

    private static let maxCommentLength = 4000
    private static let bottomAnchorID = "comments-panel-bottom"
    private static let fallbackProviders: [EditorAIProvider] = [
        EditorAIProvider(id: "codex", name: "Codex", available: false),
        EditorAIProvider(id: "claude", name: "Claude Code", available: false),
        EditorAIProvider(id: "gemini", name: "Gemini", available: false),
    ]

    private enum PanelTab: Hashable {
        case properties
        case comments
    }

    private struct ScrollTrigger: Equatable {
        let loaded: Bool
        let count: Int
        let lastID: String?
        let lastStatus: String?
    }

    private var ai: EditorAI { model.state.ai }
    private var isSending: Bool { ai.sending || submitting }
    private var isCancelling: Bool { ai.cancelling || cancellingLocally }
    private var isTextBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var canSend: Bool {
        ai.available && ai.loaded && !ai.running && !isSending && !isTextBlank
    }

    private var scrollTrigger: ScrollTrigger {
        ScrollTrigger(
            loaded: ai.loaded,
            count: ai.comments.count,
            lastID: ai.comments.last?.id,
            lastStatus: ai.comments.last?.status
        )
    }

    private var displayProviders: [EditorAIProvider] {
        let base = ai.providers.isEmpty ? Self.fallbackProviders : ai.providers
        if !ai.provider.isEmpty, !base.contains(where: { $0.id == ai.provider }) {
            return base + [
                EditorAIProvider(
                    id: ai.provider,
                    name: providerDisplayName(for: ai.provider),
                    available: ai.available
                )
            ]
        }
        return base
    }

    private var targetHelp: String {
        if let boardName = model.state.boards.first(where: { $0.id == model.state.board })?.name,
           !boardName.isEmpty {
            return "\(boardName) · \(ai.target)"
        }
        return ai.target
    }

    private var tabBinding: Binding<PanelTab> {
        Binding(
            get: { .comments },
            set: { next in
                if next == .properties {
                    Task { @MainActor in
                        await model.showProperties()
                    }
                }
            }
        )
    }

    private var providerBinding: Binding<String> {
        Binding(
            get: { model.state.ai.provider },
            set: { next in
                guard next != model.state.ai.provider else { return }
                Task { @MainActor in
                    await model.setAIProvider(next)
                }
            }
        )
    }

    var body: some View {
        if model.connected {
            VStack(spacing: 0) {
                headerPicker

                Divider()

                conversationArea

                Divider()

                composerArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Top Tab Switcher

    private var headerPicker: some View {
        Picker("面板切换", selection: tabBinding) {
            Text("属性")
                .scaledFont(.callout)
                .tag(PanelTab.properties)
            Text("AI改图")
                .scaledFont(.callout)
                .tag(PanelTab.comments)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 14 * scale)
        .padding(.top, 10 * scale)
        .padding(.bottom, 8 * scale)
    }

    // MARK: - Conversation History

    private var conversationArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !ai.loaded {
                        Text("正在读取评论…")
                            .scaledFont(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if ai.comments.isEmpty {
                        VStack(spacing: 3 * scale) {
                            Text("新的对话")
                                .scaledFont(.subheadline)
                            Text("说说想怎么改这张图")
                                .scaledFont(.subheadline)
                        }
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36 * scale)
                    } else {
                        VStack(alignment: .leading, spacing: 18 * scale) {
                            ForEach(ai.comments) { comment in
                                CommentRowView(
                                    comment: comment,
                                    retryDisabled: ai.running || isSending || !ai.available,
                                    onRetry: { retry(comment) }
                                )
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchorID)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14 * scale)
                .padding(.vertical, 14 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("评论记录")
            .onChange(of: scrollTrigger, initial: true) { oldValue, newValue in
                guard newValue.loaded, newValue.count > 0 else { return }
                let animated = oldValue.loaded && oldValue != newValue && !reduceMotion
                Task { @MainActor in
                    await Task.yield()
                    if animated {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                        }
                    } else {
                        proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Composer

    private var composerArea: some View {
        let boxShape = RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
        let startOverDisabled = ai.running || isSending || ai.comments.isEmpty

        return VStack(alignment: .leading, spacing: 8 * scale) {
            HStack(spacing: 4 * scale) {
                Picker("改图 AI", selection: providerBinding) {
                    ForEach(displayProviders) { item in
                        Text(item.available ? item.name : "\(item.name) · 未检测到")
                            .scaledFont(.subheadline)
                            .tag(item.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .disabled(ai.running || isSending)
                .accessibilityLabel("改图 AI")

                Spacer(minLength: 4 * scale)

                Button {
                    Task { @MainActor in
                        await model.startOverComments()
                    }
                } label: {
                    Text("新对话")
                        .scaledFont(.subheadline, weight: .medium)
                        .foregroundStyle(
                            startOverDisabled
                                ? AnyShapeStyle(HierarchicalShapeStyle.tertiary)
                                : AnyShapeStyle(
                                    startOverHovered
                                        ? HierarchicalShapeStyle.primary
                                        : HierarchicalShapeStyle.secondary
                                )
                        )
                        .padding(.horizontal, 6 * scale)
                        .frame(height: 22 * scale)
                        .background(
                            RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
                                .fill(!startOverDisabled && startOverHovered ? Color.primary.opacity(0.06) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(startOverDisabled)
                .fixedSize()
                .onHover { startOverHovered = $0 }

                Button {
                    guard !detecting else { return }
                    detecting = true
                    Task { @MainActor in
                        defer { detecting = false }
                        await model.detectAI()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .scaledFont(.subheadline)
                        .foregroundStyle(
                            refreshHovered && !detecting
                                ? HierarchicalShapeStyle.primary
                                : HierarchicalShapeStyle.secondary
                        )
                        .frame(width: 22 * scale, height: 22 * scale)
                        .background(
                            RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
                                .fill(refreshHovered && !detecting ? Color.primary.opacity(0.06) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(detecting)
                .opacity(detecting ? 0.45 : 1)
                .fixedSize()
                .onHover { refreshHovered = $0 }
                .help("刷新检测")
                .accessibilityLabel("刷新检测")
            }

            VStack(alignment: .leading, spacing: 4 * scale) {
                Text("↳ \(ai.target)")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(targetHelp)
                    .onTapGesture {
                        composerFocused = true
                    }

                TextField("修改意见", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .scaledFont(.callout)
                    .lineLimit(4...10)
                    .focused($composerFocused)
                    .accessibilityLabel("修改意见")
                    .onKeyPress(.return, phases: [.down, .repeat]) { press in
                        handleReturnKey(press)
                    }
                    .onSubmit {
                        handleFallbackSubmit()
                    }
                    .onChange(of: text) { _, next in
                        if next.count > Self.maxCommentLength {
                            text = String(next.prefix(Self.maxCommentLength))
                        }
                    }
            }
            .padding(.horizontal, 10 * scale)
            .padding(.vertical, 8 * scale)
            .background(
                boxShape.fill(Color(nsColor: .textBackgroundColor))
                    .onTapGesture {
                        composerFocused = true
                    }
            )
            .overlay(
                boxShape.strokeBorder(
                    composerFocused ? Color.accentColor.opacity(0.65) : Color.separatorLine,
                    lineWidth: composerFocused ? 1.5 : 1
                )
            )

            if !ai.error.isEmpty {
                Text(ai.error)
                    .scaledFont(.caption)
                    .foregroundStyle(Color.accentColor)
                    .lineSpacing(2 * scale)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            if !ai.available {
                Text("未检测到 AI，请安装 Codex、Claude Code 或 Gemini（agy）。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2 * scale)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8 * scale) {
                Spacer(minLength: 0)

                if ai.running {
                    Button {
                        cancelCurrent()
                    } label: {
                        Text(isCancelling ? "取消中…" : "取消")
                            .scaledFont(.callout, weight: .medium)
                            .padding(.horizontal, 4 * scale)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isCancelling)
                } else {
                    Button {
                        submitDraft()
                    } label: {
                        HStack(spacing: 4 * scale) {
                            if isSending {
                                Text("提交中…")
                                    .scaledFont(.callout, weight: .medium)
                            } else {
                                Text("修改")
                                    .scaledFont(.callout, weight: .medium)
                                Image(systemName: "arrow.up")
                                    .scaledFont(.caption, weight: .semibold)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 4 * scale)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .help("发送（回车；Shift+回车换行）")
                }
            }
            .padding(.top, 2 * scale)
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 10 * scale)
    }

    // MARK: - Input & Actions

    private var isComposingIME: Bool {
        if let client = NSApp.keyWindow?.firstResponder as? any NSTextInputClient,
           client.hasMarkedText() {
            return true
        }
        if NSTextInputContext.current?.client.hasMarkedText() == true {
            return true
        }
        return false
    }

    private func handleReturnKey(_ press: KeyPress) -> KeyPress.Result {
        if isComposingIME {
            return .ignored
        }

        let modifiers = press.modifiers.intersection([.shift, .control, .option, .command])
        if modifiers == .shift {
            insertNewline()
            return .handled
        }

        if modifiers.isEmpty {
            if press.phase == .down {
                submitDraft()
            }
            return .handled
        }

        return .ignored
    }

    private func handleFallbackSubmit() {
        guard !isComposingIME else { return }
        let flags = NSEvent.modifierFlags.intersection([.shift, .control, .option, .command])
        if flags == .shift {
            insertNewline()
        } else if flags.isEmpty {
            submitDraft()
        }
    }

    private func insertNewline() {
        if composerFocused, let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            if text.count < Self.maxCommentLength || textView.selectedRange().length > 0 {
                textView.insertNewlineIgnoringFieldEditor(nil)
            }
        } else if text.count < Self.maxCommentLength {
            text.append("\n")
        }
    }

    private func submitDraft() {
        guard canSend else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let payload = String(trimmed.prefix(Self.maxCommentLength))

        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            if await model.submitComment(payload) {
                text = ""
            }
        }
    }

    private func retry(_ comment: EditorComment) {
        guard !ai.running, !isSending, ai.available else { return }
        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            await model.retryComment(comment)
        }
    }

    private func cancelCurrent() {
        guard ai.running, !isCancelling else { return }
        cancellingLocally = true
        Task { @MainActor in
            defer { cancellingLocally = false }
            await model.cancelComment()
        }
    }
}

// MARK: - CommentRowView

private struct CommentRowView: View {
    let comment: EditorComment
    let retryDisabled: Bool
    let onRetry: () -> Void

    @Environment(\.interfaceScale) private var scale

    private var isRunning: Bool { comment.status == "running" }
    private var isDone: Bool { comment.status == "done" }
    private var canRetryStatus: Bool { comment.status == "failed" || comment.status == "cancelled" }

    var body: some View {
        let bubbleShape = UnevenRoundedRectangle(
            topLeadingRadius: 12 * scale,
            bottomLeadingRadius: 12 * scale,
            bottomTrailingRadius: 12 * scale,
            topTrailingRadius: 4 * scale,
            style: .continuous
        )

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                Text("你")
                    .scaledFont(.caption)
                Spacer(minLength: 4 * scale)
                Text(CommentTimeFormatter.string(from: comment.createdAt))
                    .scaledFont(.caption, monospacedDigits: true)
            }
            .foregroundStyle(.tertiary)
            .padding(.bottom, 6 * scale)

            VStack(alignment: .leading, spacing: 5 * scale) {
                Text("↳ \(comment.target)")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(comment.target)

                Text(comment.text)
                    .scaledFont(.callout)
                    .foregroundStyle(.primary)
                    .lineSpacing(3 * scale)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 10 * scale)
            .padding(.vertical, 9 * scale)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bubbleShape.fill(Color(nsColor: .secondarySystemBackground)))

            VStack(alignment: .leading, spacing: 5 * scale) {
                HStack(alignment: .center, spacing: 6 * scale) {
                    StatusDot(status: comment.status)

                    Text(providerDisplayName(for: comment.provider))
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 6 * scale)

                    Text(commentStatusLabel(for: comment.status))
                        .scaledFont(.caption)
                        .foregroundStyle(
                            isDone
                                ? AnyShapeStyle(Color.green)
                                : AnyShapeStyle(HierarchicalShapeStyle.secondary)
                        )
                        .lineLimit(1)
                }

                if !isRunning, !comment.reply.isEmpty {
                    Text(comment.reply)
                        .scaledFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5 * scale)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }

                if canRetryStatus {
                    Button(action: onRetry) {
                        Text("重试")
                            .scaledFont(.subheadline, weight: .semibold)
                            .foregroundStyle(retryDisabled ? Color.accentColor.opacity(0.4) : Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(retryDisabled)
                    .padding(.top, 2 * scale)
                }
            }
            .padding(.leading, 10 * scale)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.separatorLine)
                    .frame(width: max(1.5, 2 * scale))
            }
            .padding(.top, 10 * scale)
        }
    }
}

// MARK: - StatusDot

private struct StatusDot: View {
    let status: String

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRunning: Bool { status == "running" }

    private var dotColor: Color {
        switch status {
        case "running": Color.accentColor
        case "done": Color.green
        default: Color.gray
        }
    }

    var body: some View {
        Group {
            if isRunning && !reduceMotion {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6 * scale, height: 6 * scale)
                    .phaseAnimator([false, true]) { content, dimmed in
                        content.opacity(dimmed ? 0.3 : 1)
                    } animation: { _ in
                        .easeInOut(duration: 0.9)
                    }
            } else {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6 * scale, height: 6 * scale)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Helpers

private func providerDisplayName(for id: String) -> String {
    switch id {
    case "codex": "Codex"
    case "claude": "Claude Code"
    case "gemini": "Gemini"
    default: id
    }
}

private func commentStatusLabel(for status: String) -> String {
    switch status {
    case "running": "正在修改"
    case "done": "已修改"
    case "failed": "未完成"
    case "cancelled": "已取消"
    case "needs_info": "需要补充"
    default: status
    }
}

@MainActor
private enum CommentTimeFormatter {
    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoPlain = Date.ISO8601FormatStyle()

    private static let display: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    static func string(from iso: String) -> String {
        guard !iso.isEmpty else { return "" }
        if let date = (try? Date(iso, strategy: isoFractional)) ?? (try? Date(iso, strategy: isoPlain)) {
            return display.string(from: date)
        }
        return iso
    }
}
