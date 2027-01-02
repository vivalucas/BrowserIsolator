import SwiftUI

// Shared desktop proportions. Native toolbars and system alerts retain their
// platform behavior; content actions use this single surface and state model.
enum DesktopControlMetrics {
    static let regularHeight: CGFloat = 32
    static let compactHeight: CGFloat = 28
    static let minimumActionWidth: CGFloat = 88
    static let cornerRadius: CGFloat = 9
    static let horizontalInset: CGFloat = 12
    static let fontSize: CGFloat = 12
}

struct AppActionButtonStyle: ButtonStyle {
    enum Emphasis { case standard, primary }

    var emphasis: Emphasis = .standard
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: DesktopControlMetrics.fontSize, weight: .medium))
            .lineLimit(nil)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, DesktopControlMetrics.horizontalInset)
            .padding(.vertical, 6)
            .frame(minWidth: DesktopControlMetrics.minimumActionWidth, minHeight: DesktopControlMetrics.regularHeight)
            .foregroundStyle(emphasis == .primary ? Color.white : (configuration.role == .destructive ? Color.red : Color.primary))
            .background {
                RoundedRectangle(cornerRadius: DesktopControlMetrics.cornerRadius)
                    .fill(emphasis == .primary ? Color.accentColor : (configuration.role == .destructive ? Color.red.opacity(0.1) : Color.primary.opacity(0.045)))
                RoundedRectangle(cornerRadius: DesktopControlMetrics.cornerRadius)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0))
                RoundedRectangle(cornerRadius: DesktopControlMetrics.cornerRadius)
                    .strokeBorder(isFocused ? Color.accentColor : Color.primary.opacity(contrast == .increased ? 0.6 : 0.055), lineWidth: isFocused ? 2 : 1)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: DesktopControlMetrics.cornerRadius))
    }
}

struct AppearanceOption: View {
    let appearance: AppAppearance
    let title: String
    @Binding var selection: String

    @FocusState private var focused: Bool
    @State private var hovered = false
    private var selected: Bool { selection == appearance.rawValue }

    var body: some View {
        Button {
            selection = appearance.rawValue
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if appearance != .dark { preview(dark: false) }
                    if appearance != .light {
                        preview(dark: true)
                            .mask(alignment: .trailing) {
                                Rectangle().frame(width: appearance == .system ? 78 : 156)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                }
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { hovered = $0 }
        .background(Color.primary.opacity(hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? Color.accentColor : .clear, lineWidth: 2))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(dark: Bool) -> some View {
        let ink: Color = dark ? .white : .black
        return ZStack {
            LinearGradient(colors: dark ? [.indigo, Color(white: 0.08)] : [.cyan, .indigo],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(.white.opacity(0.15))
                .frame(width: 92, height: 92)
                .offset(x: 32, y: 34)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 2) {
                        ForEach(0..<3) { _ in Circle().fill(ink.opacity(0.35)).frame(width: 3, height: 3) }
                    }
                    RoundedRectangle(cornerRadius: 2).fill(.blue.opacity(0.65)).frame(height: 6)
                    Capsule().fill(ink.opacity(0.2)).frame(height: 3)
                    Capsule().fill(ink.opacity(0.2)).frame(height: 3)
                }
                .padding(4)
                .frame(width: 26, height: 42)
                .background(ink.opacity(0.07))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(ink.opacity(0.55)).frame(width: 20, height: 4)
                    Capsule().fill(ink.opacity(0.16)).frame(width: 36, height: 3)
                    Capsule().fill(ink.opacity(0.16)).frame(width: 29, height: 3)
                }
                .frame(width: 48)
            }
            .background(dark ? Color(white: 0.18) : .white)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .scaleEffect(1.25)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
        .frame(width: 156, height: 72)
        .accessibilityHidden(true)
    }
}

struct ProfileMetric: View {
    let icon: String
    let tint: Color
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(label).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ProfileBanner: View {
    let showArtwork: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            Color(nsColor: .controlBackgroundColor)
            LinearGradient(colors: [.clear, .blue.opacity(0.025), .indigo.opacity(0.085)],
                           startPoint: .leading, endPoint: .trailing)
            if showArtwork {
                ZStack {
                    window(tint: .indigo).rotationEffect(.degrees(11)).offset(x: 19, y: -10)
                    window(tint: .blue).rotationEffect(.degrees(-7)).offset(x: -8, y: 10)
                }
                .scaleEffect(0.84)
                .opacity(scheme == .dark ? 0.44 : 0.5)
                .padding(.trailing, 48)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func window(tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().frame(width: 5, height: 5) }
            }
            .padding(.leading, 5)
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.22)).frame(width: 21)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(tint.opacity(0.55)).frame(width: 30, height: 4)
                    Capsule().fill(tint.opacity(0.24)).frame(height: 3)
                    Capsule().fill(tint.opacity(0.24)).frame(width: 39, height: 3)
                }
            }
            .padding(6)
            .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 6))
        }
        .foregroundStyle(.white)
        .padding(8)
        .frame(width: 110, height: 78)
        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.8)))
    }
}

struct CopyFeedback: Identifiable {
    let id = UUID()
    let succeeded: Bool

    @MainActor init(_ text: String) {
        NSPasteboard.general.clearContents()
        succeeded = NSPasteboard.general.setString(text, forType: .string)
    }
}

extension View {
    func copyFeedback(_ feedback: Binding<CopyFeedback?>, l10n: Localization) -> some View {
        overlay(alignment: .bottom) {
            if let result = feedback.wrappedValue {
                Label(l10n.t(result.succeeded ? "common.copied" : "common.copy_failed"),
                      systemImage: result.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(result.succeeded ? Color.primary : Color.red)
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .padding()
                    .allowsHitTesting(false)
                    .task(id: result.id) {
                        do {
                            try await Task.sleep(for: .seconds(2))
                            feedback.wrappedValue = nil
                        } catch { return }
                    }
            }
        }
    }
}
