import SwiftUI

/// The inspector while viewing a template with nothing selected: where its
/// cover came from (source, author, likes), its tags and its note — the
/// native counterpart of the web's CoverProperties.
struct CoverInfoPanel: View {
    let cover: EditorCoverInfo
    @Environment(\.interfaceScale) private var scale

    /// Only http(s) links open; anything else stays plain text.
    private var sourceURL: URL? {
        guard let raw = cover.link, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }
    private var source: String {
        if let s = cover.source?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        return sourceURL?.host() ?? "—"
    }
    private var likes: Int {
        guard let l = cover.likes, l.isFinite, l >= 0 else { return 0 }
        return Int(l)
    }
    private func text(_ s: String?) -> String {
        let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? "—" : t
    }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if let url = sourceURL {
                        Link(destination: url) {
                            Label(source, systemImage: "arrow.up.forward.square")
                                .labelStyle(TrailingIconLabelStyle())
                        }
                        .help(url.absoluteString)
                        .accessibilityLabel("打开来源：\(source)")
                    } else {
                        Text(source).textSelection(.enabled)
                    }
                } label: { Text("来源").scaledFont(.callout) }
                LabeledContent {
                    Text(text(cover.author)).textSelection(.enabled)
                } label: { Text("作者").scaledFont(.callout) }
                LabeledContent {
                    Text(likes.formatted(.number.locale(Locale(identifier: "zh_CN")))).monospacedDigit()
                } label: { Text("点赞数").scaledFont(.callout) }
            } header: {
                Text("属性").scaledFont(.headline)
            }

            if let tags = cover.tags, !tags.isEmpty {
                Section {
                    FlowTags(tags: tags, scale: scale)
                } header: {
                    Text("标签").scaledFont(.subheadline)
                }
            }

            Section {
                Text(text(cover.note))
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } header: {
                Text("备注").scaledFont(.subheadline)
            }
        }
        .formStyle(.grouped)
        .scaledFont(.callout)
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon.imageScale(.small) }
    }
}

/// Tags as quiet capsules that wrap onto new lines.
private struct FlowTags: View {
    let tags: [String]
    let scale: Double

    var body: some View {
        WrapLayout(spacing: 6 * scale) {
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                Text(tag)
                    .scaledFont(.caption)
                    .padding(.horizontal, 8 * scale)
                    .padding(.vertical, 3 * scale)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7 * scale, style: .continuous))
            }
        }
    }
}

/// Lays its subviews out left to right, wrapping when a row is full.
private struct WrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
