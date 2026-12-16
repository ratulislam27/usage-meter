import AppKit
import SwiftUI

/// Pictures of the app drawn with its own views and made-up figures, for the welcome screen and the guide.
/// Nothing here shows the user's real sessions.

private struct StaticDotsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Draw the working spinner without animation, for printing into a PDF.
    var staticDots: Bool {
        get { self[StaticDotsKey.self] }
        set { self[StaticDotsKey.self] = newValue }
    }
}

struct FloatingPreview: View {
    @StateObject private var store = Store.sample()
    var expanded = false

    var body: some View { FloatingPicture(store: store, expanded: expanded) }
}

struct FloatingPicture: View {
    let store: Store
    var expanded = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        WidgetContent(store: store, expanded: expanded)
            .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.14)))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
            .allowsHitTesting(false)
    }
}

/// A piece of the Dock with the meter among ordinary apps.
struct DockPreview: View {
    var size: CGFloat = 52

    var body: some View {
        HStack(spacing: 4) {
            appIcon("/System/Applications/Messages.app")
            appIcon("/System/Applications/Music.app")
            appIcon("/System/Applications/Notes.app")
            Group {
                if let image = DockIcon.sampleImage {
                    Image(nsImage: image).resizable().interpolation(.high)
                }
            }
            .frame(width: size, height: size)
            Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1, height: size * 0.75).padding(.horizontal, 4)
            Image(systemName: "trash").font(.system(size: size * 0.5, weight: .light))
                .frame(width: size, height: size)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }

    private func appIcon(_ path: String) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// What each mark on a logo means.
struct StatusLegend: View {
    private let items: [(AgentState, String)] = [
        (.working, "It is on the job"),
        (.needsInput, "It has a question or needs approval"),
        (.done, "The job is complete"),
        (.idle, "Nothing running"),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(items, id: \.0) { state, meaning in
                VStack(spacing: 8) {
                    BadgedLogo(provider: .claude, state: state)
                        .scaleEffect(1.7)
                        .frame(width: 44, height: 36)
                    Text(state == .done ? "Finished" : state.label).font(.system(size: 12, weight: .semibold))
                    Text(meaning).font(.system(size: 11)).foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
