import SwiftUI

/// A short message that drops in under the navigation bar and leaves on its own:
/// how a screen that already shows content reports what went wrong (or right),
/// instead of swallowing it.
struct Banner: Equatable {
    var text: String
    var isError = true
    /// Distinguishes two identical messages in a row, so the second one still shows.
    let id = UUID()

    static func error(_ error: Error) -> Banner { Banner(text: error.localizedDescription) }
    static func done(_ text: String) -> Banner { Banner(text: text, isError: false) }
}

extension View {
    /// Shows `banner` at the top for a few seconds; a tap dismisses it sooner.
    func banner(_ banner: Binding<Banner?>) -> some View {
        modifier(BannerModifier(banner: banner))
    }
}

private struct BannerModifier: ViewModifier {
    @Binding var banner: Banner?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let banner {
                    BannerView(banner: banner)
                        .onTapGesture { self.banner = nil }
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .task(id: banner.id) {
                            AccessibilityNotification.Announcement(banner.text).post()
                            try? await Task.sleep(for: .seconds(banner.isError ? 5 : 2.5))
                            if self.banner?.id == banner.id { self.banner = nil }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }
            }
            .animation(.snappy(duration: 0.3), value: banner)
            .sensoryFeedback(trigger: banner) { _, new in
                guard let new else { return nil }
                return new.isError ? .error : .success
            }
    }
}

private struct BannerView: View {
    let banner: Banner

    var body: some View {
        Label {
            Text(banner.text).font(.subheadline).multilineTextAlignment(.leading)
        } icon: {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.isError ? Color.orange : Color.green)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassCapsule())
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "轻点关闭"))
    }
}

/// Liquid Glass on iOS 26 and later, the regular material before it.
private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                .shadow(color: .black.opacity(0.1), radius: 12, y: 4)
        }
    }
}

/// The one radius scale the app uses: thumbnails and cards 12, floating panels
/// 24, buttons capsules. (A board drawn as paper keeps a small 6.)
enum Radius {
    static let thumb: CGFloat = 12
    static let panel: CGFloat = 24
}

/// A press that sinks in briefly: a tap is met tens of times a session, so it
/// is quick and does not bounce. Reduce Motion keeps only the dimming.
struct Pressable: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension Color {
    /// The system's hairline colour, on iPhone and Mac alike.
    #if canImport(UIKit)
    static let separatorLine = Color(uiColor: .separator)
    #else
    static let separatorLine = Color(nsColor: .separatorColor)
    #endif
}
