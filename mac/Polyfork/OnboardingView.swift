import AppKit
import Observation
import SwiftUI

/// Controls presentation of the first-run onboarding sheet.
@MainActor @Observable
final class Onboarding {
    static let shared = Onboarding()

    private static let defaultsKey = "onboarding"

    fileprivate enum State: String {
        case later
        case done
    }

    var isPresented = false

    func show() {
        isPresented = true
    }

    func showIfNeeded() {
        guard UserDefaults.standard.string(forKey: Self.defaultsKey) == nil else { return }
        let status = Setup.status()
        guard !(status.cli && status.skill) else { return }
        isPresented = true
    }

    fileprivate func record(_ state: State) {
        UserDefaults.standard.set(state.rawValue, forKey: Self.defaultsKey)
    }
}

extension View {
    func onboardingSheet() -> some View {
        modifier(OnboardingSheetModifier())
    }
}

private struct OnboardingSheetModifier: ViewModifier {
    @Environment(\.interfaceScale) private var envScale
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.standard.rawValue
    @State private var didCheck = false

    private var effectiveScale: Double {
        envScale != 1 ? envScale : InterfaceSize.from(interfaceSize).rawValue
    }

    func body(content: Content) -> some View {
        @Bindable var onboarding = Onboarding.shared
        _ = onboarding.isPresented
        return content
            .sheet(isPresented: $onboarding.isPresented) {
                OnboardingView()
                    .environment(\.interfaceScale, effectiveScale)
            }
            .task {
                guard !didCheck else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                didCheck = true
                Onboarding.shared.showIfNeeded()
            }
    }
}

struct OnboardingView: View {
    private enum Step: Hashable {
        case cli
        case skill
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var status = Setup.status()
    @State private var running: Step?
    @State private var notes: [Step: Setup.Result] = [:]

    private var bothInstalled: Bool {
        status.cli && status.skill && running == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20 * scale) {
            header

            VStack(spacing: 10 * scale) {
                OnboardingStepRow(
                    number: 1,
                    title: "安装命令行工具",
                    description: "Agent 通过 polyfork 命令创建和修改设计稿。",
                    path: Setup.cliLink,
                    installed: status.cli,
                    isRunning: running == .cli,
                    anyRunning: running != nil,
                    isProminent: !status.cli,
                    result: notes[.cli]
                ) {
                    install(.cli)
                }

                OnboardingStepRow(
                    number: 2,
                    title: "安装 Agent skill",
                    description: "装给 Claude Code、Codex、Hermes，Agent 就知道什么时候、怎么用 polyfork。",
                    path: nil,
                    installed: status.skill,
                    isRunning: running == .skill,
                    anyRunning: running != nil,
                    isProminent: status.cli && !status.skill,
                    result: notes[.skill]
                ) {
                    install(.skill)
                }
            }

            if bothInstalled {
                readyNote
            }

            bottomBar
        }
        .padding(24 * scale)
        .frame(width: 480 * scale)
        .fixedSize(horizontal: false, vertical: true)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: status)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: running)
        .onAppear {
            refreshStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
    }

    private var header: some View {
        VStack(spacing: 8 * scale) {
            ZStack {
                RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 52 * scale, height: 52 * scale)
                Image(systemName: "wand.and.sparkles")
                    .font(.system(size: (24 * scale).rounded(), weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .accessibilityHidden(true)

            Text("开始使用 Polyfork")
                .scaledFont(.title, weight: .semibold)

            Text("装好这两样，你的 AI Agent 就能直接操作这里的每一个图层。")
                .scaledFont(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var readyNote: some View {
        HStack(alignment: .top, spacing: 10 * scale) {
            Image(systemName: "sparkles")
                .scaledFont(.body, weight: .medium)
                .foregroundStyle(Color.accentColor)
                .padding(.top, 1 * scale)
                .accessibilityHidden(true)

            Text("都装好了。新开一个 Agent 会话，跟它说「做一张小红书封面，标题是……」，它改的每一个图层都会实时出现在这里。")
                .scaledFont(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14 * scale)
        .padding(.vertical, 12 * scale)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.thumb * CGFloat(scale), style: .continuous)
                .strokeBorder(Color.separatorLine, lineWidth: 1)
        }
        .transition(.opacity)
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 12 * scale) {
            if !bothInstalled {
                Text("以后也可以在菜单「帮助 › 显示引导…」里找到这两项。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8 * scale)

            if bothInstalled {
                Button {
                    finish(.done)
                } label: {
                    Text("开始使用")
                        .scaledFont(.body, weight: .medium)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(running != nil)
                .fixedSize()
            } else {
                Button(role: .cancel) {
                    finish(.later)
                } label: {
                    Text("以后再说")
                        .scaledFont(.body)
                }
                .keyboardShortcut(.cancelAction)
                .disabled(running != nil)
                .fixedSize()
            }
        }
    }

    private func refreshStatus() {
        let next = Setup.status()
        status = next
        if let note = notes[.cli], note.ok != next.cli {
            notes[.cli] = nil
        }
        if let note = notes[.skill], note.ok != next.skill {
            notes[.skill] = nil
        }
    }

    private func install(_ step: Step) {
        guard running == nil else { return }
        running = step
        notes[step] = nil
        Task {
            let outcome: Setup.Result
            switch step {
            case .cli:
                outcome = await Setup.installCLI()
            case .skill:
                outcome = await Setup.installSkill()
            }
            status = Setup.status()
            if outcome.ok || outcome.message != nil {
                notes[step] = outcome
            }
            running = nil
        }
    }

    private func finish(_ state: Onboarding.State) {
        Onboarding.shared.record(state)
        Onboarding.shared.isPresented = false
        dismiss()
    }
}

private struct OnboardingStepRow: View {
    @Environment(\.interfaceScale) private var scale

    let number: Int
    let title: String
    let description: String
    let path: String?
    let installed: Bool
    let isRunning: Bool
    let anyRunning: Bool
    let isProminent: Bool
    let result: Setup.Result?
    let onInstall: () -> Void

    private var isDone: Bool {
        installed && !isRunning
    }

    private var resultNote: (text: String, isSuccess: Bool)? {
        guard let result else { return nil }
        if result.ok {
            guard let detail = result.detail, !detail.isEmpty else { return nil }
            return (detail, true)
        }
        guard let message = result.message, !message.isEmpty else { return nil }
        if let detail = result.detail, !detail.isEmpty {
            return ("\(message)：\(detail)", false)
        }
        return (message, false)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.thumb * CGFloat(scale), style: .continuous)

        HStack(alignment: .center, spacing: 12 * scale) {
            HStack(alignment: .top, spacing: 12 * scale) {
                stepBadge
                    .padding(.top, 1 * scale)

                VStack(alignment: .leading, spacing: 3 * scale) {
                    Text(title)
                        .scaledFont(.headline)

                    Text(description)
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let path {
                        Text(path)
                            .scaledFont(.caption, design: .monospaced)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .padding(.top, 1 * scale)
                    }

                    if let note = resultNote {
                        Text(note.text)
                            .scaledFont(.callout)
                            .foregroundStyle(note.isSuccess ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.top, 4 * scale)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            trailingControl
        }
        .padding(.horizontal, 16 * scale)
        .padding(.vertical, 14 * scale)
        .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
    }

    private var stepBadge: some View {
        ZStack {
            if isDone {
                Circle()
                    .fill(Color.green)
                Image(systemName: "checkmark")
                    .font(.system(size: (11 * scale).rounded(), weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                Circle()
                    .strokeBorder(Color.separatorLine, lineWidth: 1)
                Text("\(number)")
                    .scaledFont(.callout, weight: .semibold, monospacedDigits: true)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 24 * scale, height: 24 * scale)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var trailingControl: some View {
        if isDone {
            Text("已安装")
                .scaledFont(.callout, weight: .semibold)
                .foregroundStyle(.green)
                .fixedSize()
        } else {
            let label = HStack(spacing: 6 * scale) {
                if isRunning {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(isRunning ? "安装中…" : "安装")
                    .scaledFont(.body, weight: .medium)
            }

            if isProminent {
                Button(action: onInstall) { label }
                    .buttonStyle(.borderedProminent)
                    .disabled(anyRunning)
                    .fixedSize()
                    .accessibilityLabel(isRunning ? "正在\(title)" : title)
            } else {
                Button(action: onInstall) { label }
                    .buttonStyle(.bordered)
                    .disabled(anyRunning)
                    .fixedSize()
                    .accessibilityLabel(isRunning ? "正在\(title)" : title)
            }
        }
    }
}
