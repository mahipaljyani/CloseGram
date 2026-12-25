import SwiftUI

/// The app's own tabs. Each one keeps its own live web page, so switching is instant and
/// every tab stays where you left it.
enum AppTab: String, CaseIterable, Identifiable {
    case home, search, reels, messages, profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .reels: return "Reels"
        case .messages: return "Messages"
        case .profile: return "Profile"
        }
    }

    func icon(selected: Bool) -> String {
        switch self {
        case .home: return selected ? "house.fill" : "house"
        case .search: return "magnifyingglass"
        case .reels: return selected ? "play.rectangle.fill" : "play.rectangle"
        case .messages: return selected ? "paperplane.fill" : "paperplane"
        case .profile: return selected ? "person.crop.circle.fill" : "person.crop.circle"
        }
    }
}

/// What the bar and the back button show. Kept apart from WebModel on purpose: only these small
/// views redraw when it changes. Redrawing the main screen mid-touch crashed the app before.
final class ShellState: ObservableObject {
    @Published private(set) var selected: AppTab = .home
    @Published private(set) var tabs: [AppTab] = []
    @Published private(set) var barHidden = true
    @Published private(set) var showsBack = false
    @Published private(set) var showsSettings = true
    @Published private(set) var unread = 0

    // Each setter publishes only on a real change, because pages report the same state often.
    func setSelected(_ value: AppTab) { if value != selected { selected = value } }
    func setTabs(_ value: [AppTab]) { if value != tabs { tabs = value } }
    func setBarHidden(_ value: Bool) { if value != barHidden { barHidden = value } }
    func setShowsBack(_ value: Bool) { if value != showsBack { showsBack = value } }
    func setShowsSettings(_ value: Bool) { if value != showsSettings { showsSettings = value } }
    func setUnread(_ value: Int) { if value != unread { unread = value } }
}

/// The bar at the bottom. Replaces Instagram's own, which only reacts once the next page is ready.
struct TabBar: View {
    @ObservedObject var shell: ShellState
    let select: (AppTab) -> Void

    var body: some View {
        if !shell.barHidden {
            HStack(spacing: 0) {
                ForEach(shell.tabs) { tab in
                    item(tab.icon(selected: tab == shell.selected), label: tab.title, id: "tab-" + tab.rawValue,
                         selected: tab == shell.selected, badge: tab == .messages ? shell.unread : 0) { select(tab) }
                }
            }
            .frame(height: 50)
            .background(Color.cgPage.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func item(_ icon: String, label: String, id: String, selected: Bool = false, badge: Int = 0,
                      action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 22, weight: selected ? .bold : .regular))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 { UnreadBadge(count: badge).offset(x: 10, y: -7) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(TabButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(badge > 0 ? "\(badge) unread" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

private struct UnreadBadge: View {
    let count: Int

    var body: some View {
        Text(count > 9 ? "9+" : "\(count)")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 17, minHeight: 17)
            .background(Color.red, in: Capsule())
    }
}

/// Answers the finger straight away, before the tab itself changes.
private struct TabButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Back, floating above the bar on deeper pages.
struct BackButton: View {
    @ObservedObject var shell: ShellState
    let action: () -> Void

    var body: some View {
        if shell.showsBack {
            Button(action: action) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(TabButtonStyle())
            .padding(12)
            .accessibilityLabel("Back")
            .accessibilityIdentifier("back")
        }
    }
}

/// CloseGram's own settings: a small tab on the right edge, out of the way of the bar, so the bar
/// looks like Instagram's. It is there on the login screen too, where "Sign out and clear data" may be
/// the only way out, but not in chats and stories.
struct SettingsTab: View {
    @ObservedObject var shell: ShellState
    let action: () -> Void

    var body: some View {
        if shell.showsSettings {
            Button(action: action) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 44)
                    .background(.ultraThinMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10))
            }
            .buttonStyle(TabButtonStyle())
            .opacity(0.7)
            .offset(y: shell.barHidden ? -240 : 0) // on the login screen, clear of the password box
            .accessibilityLabel("CloseGram settings")
            .accessibilityIdentifier("settings")
        }
    }
}

extension UIColor {
    /// Instagram's own page background, so nothing flashes white while a page loads.
    static let cgPage = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 12 / 255, green: 16 / 255, blue: 20 / 255, alpha: 1)
            : .white
    }
}

extension Color {
    static let cgPage = Color(uiColor: .cgPage)
}
