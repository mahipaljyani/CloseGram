import SwiftUI
import WebKit

/// Owns the tabs: one live page each, which one is showing, and the settings they run with.
/// Publishes nothing itself. The bar and back button watch `shell` instead, so the main screen
/// never redraws while you scroll.
final class WebModel: NSObject, ObservableObject, WKHTTPCookieStoreObserver {
    static let origin = "https://www.instagram.com"

    let shell = ShellState()
    /// Holds every tab's web view, one on top of the other.
    let container = PageContainer()

    var onRoute: ((String) -> Void)?
    var onStat: ((String) -> Void)?

    private var pages: [AppTab: TabPage] = [:]
    private var visible: TabPage?
    private var installed: ScriptConfig
    private let defaults = UserDefaults.standard

    /// The page you are looking at, for the stats screen.
    var path: String { visible?.path ?? "/" }

    override init() {
        installed = ScriptConfig.current()
        profilePath = defaults.string(forKey: Self.profileKey)
        signedIn = defaults.bool(forKey: Self.signedInKey)
        super.init()
        #if DEBUG
        forceBar = CommandLine.arguments.contains("-showTabs")
        #endif

        shell.setTabs(installed.tabs)
        shell.setSelected(installed.startTab)

        cookies.add(self)
        readSession()
        NotificationCenter.default.addObserver(self, selector: #selector(memoryIsLow),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        let first = makePage(installed.startTab)
        reveal(first)
        if LockStore.isOn {
            // Give Screen Time a moment to lift the lock, or the first load is blocked.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak first] in first?.loadRoot() }
        } else {
            first.loadRoot()
        }
        #if DEBUG
        startDebugEval()
        #endif
    }

    #if DEBUG
    /// Debug builds only: runs JavaScript dropped into Documents/eval.js in the tab on screen and writes the
    /// result to Documents/eval.out, so the page can be inspected from the Mac while testing.
    private func startDebugEval() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let input = docs.appendingPathComponent("eval.js")
        let output = docs.appendingPathComponent("eval.out")
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let page = self.visible, let js = try? String(contentsOf: input, encoding: .utf8) else { return }
            try? FileManager.default.removeItem(at: input)
            page.webView.evaluateJavaScript(js) { result, error in
                let text = result.map { String(describing: $0) } ?? "error: \(String(describing: error))"
                try? text.write(to: output, atomically: true, encoding: .utf8)
            }
        }
    }
    #endif

    /// Debug builds only, launch argument -showTabs: keeps the bar up while signed out, for the UI tests.
    private var forceBar = false

    // MARK: Tabs

    /// Where a tab starts. Nil for Profile until Instagram's page has told us which one is yours.
    func rootPath(for tab: AppTab) -> String? {
        switch tab {
        case .home: return installed.followingOnly ? "/?variant=following" : "/"
        case .search: return "/explore/"
        case .reels: return "/reels/"
        case .messages: return "/direct/inbox/"
        case .profile: return profilePath
        }
    }

    var searchShowsRecents: Bool { installed.blockExplore }

    /// True on a tab's first page. Search has two: with the Explore grid hidden, it rests on Instagram's
    /// own search screen, which lists recent searches.
    func isRoot(_ path: String, of tab: AppTab) -> Bool {
        if tab == .search && searchShowsRecents && path == "/explore/search/" { return true }
        return path == rootPath(for: tab).map(TabPage.pathOnly)
    }

    /// A tap on the bar.
    func select(_ tab: AppTab) {
        guard tab != shell.selected else {
            if visible?.tab == tab { visible?.tappedAgain() }
            return
        }
        shell.setSelected(tab)
        if pages[tab] != nil {
            show(tab)
        } else {
            // Making a web view takes a moment. Let the bar light up first, so the tap feels instant.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, self.shell.selected == tab else { return }
                self.show(tab)
            }
        }
    }

    private func show(_ tab: AppTab) {
        shell.setSelected(tab)
        guard let page = pages[tab] else {
            let page = makePage(tab)
            reveal(page)
            page.loadRoot()
            return
        }
        guard page !== visible else { return }
        reveal(page)
        onRoute?(page.path)
        // The page counted this visit itself if it loaded on screen, but not if it loaded early.
        if tab == .search && isRoot(page.path, of: .search) && installed.blockExplore { onStat?("explore") }
    }

    private func reveal(_ page: TabPage) {
        if visible !== page { visible?.setShown(false) }
        visible = page
        page.setShown(true)
        if covered { page.setMediaPaused(true) }
        refreshShell()
    }

    private func makePage(_ tab: AppTab) -> TabPage {
        let page = TabPage(tab: tab, model: self, script: InjectedScript.source(installed.running(in: tab)))
        page.setShown(false)
        container.addSubview(page.webView)
        pages[tab] = page
        return page
    }

    /// Throws away every page except the one on screen. They load again when you open them.
    private func dropHiddenPages() {
        for (tab, page) in pages where page !== visible {
            page.tearDown()
            pages[tab] = nil
        }
    }

    // MARK: Moving around

    func goHome() {
        open(rootPath(for: installed.startTab) ?? "/", in: installed.startTab)
    }

    /// Opens a path in the tab it belongs to.
    func navigate(_ path: String) {
        open(path, in: tab(for: TabPage.pathOnly(path)))
    }

    private func tab(for path: String) -> AppTab {
        let tab: AppTab
        if path.hasPrefix("/direct/") { tab = .messages }
        else if path.hasPrefix("/explore/") { tab = .search }
        else if path.hasPrefix("/reels/") { tab = .reels }
        else if path == profilePath { tab = .profile }
        else { tab = .home }
        return shell.tabs.contains(tab) ? tab : installed.startTab
    }

    private func open(_ path: String, in tab: AppTab) {
        let isRoot = rootPath(for: tab).map(TabPage.pathOnly) == TabPage.pathOnly(path)
        if isRoot {
            show(tab)
            pages[tab]?.goToRoot()
        } else {
            let page = pages[tab] ?? makePage(tab)
            shell.setSelected(tab)
            reveal(page)
            page.load(path)
        }
    }

    func goBack() { visible?.goBack() }

    /// Stops videos while the pause or daily limit screen covers the page.
    func setCovered(_ covered: Bool) {
        self.covered = covered
        visible?.setMediaPaused(covered)
    }

    private var covered = false

    // MARK: Reports from the pages

    /// The page moved, or can now go back.
    func pageChanged(_ page: TabPage) {
        if page === visible { refreshShell() }
    }

    // Only the page on screen counts for the stats. The others load quietly in the background.
    func pageRouted(_ page: TabPage) {
        if page === visible { onRoute?(page.path) }
    }

    func pageStat(_ kind: String, from page: TabPage) {
        if page === visible { onStat?(kind) }
    }

    /// A link inside one tab that leads to another tab's first page.
    func pageWants(_ tab: AppTab, from page: TabPage) {
        guard page === visible, page.tab != tab, shell.tabs.contains(tab) else { return }
        show(tab)
        if page.tab != .messages { page.leaveFullScreen() }
    }

    func pageLoaded(_ page: TabPage) {
        if page === visible { schedulePreload() }
    }

    private func refreshShell() {
        guard let page = visible else { return }
        // A chat needs the room for its text field, and stories are full screen. Both have their own back button.
        let fullScreen = page.path.hasPrefix("/direct/t/") || page.path.hasPrefix("/stories/")
        let locked = !forceBar && (!signedIn || Self.isSignInPath(page.path))
        let isRoot = page.path == "/" || page.path == "/accounts/login/" || isRoot(page.path, of: page.tab)
        shell.setBarHidden(locked || fullScreen)
        shell.setShowsSettings(!fullScreen)
        shell.setShowsBack(page.canGoBack && !isRoot && !fullScreen)
    }

    private static func isSignInPath(_ path: String) -> Bool {
        ["/accounts/login/", "/accounts/onetap/", "/accounts/signup/", "/accounts/emailsignup/", "/accounts/password/",
         "/accounts/two_factor/", "/accounts/suspended/", "/challenge/", "/two_factor/", "/auth_platform/"]
            .contains { path.hasPrefix($0) }
    }

    // MARK: Loading tabs early

    private static let roomyMemory: UInt64 = 5 * 1024 * 1024 * 1024
    private var preloadScheduled = false
    private var memoryWasLow = false

    /// Once the first page is up, loads Messages and then Search, so the first switch is instant too.
    private func schedulePreload() {
        guard !preloadScheduled, !memoryWasLow, signedIn, visible?.hasLoaded == true else { return }
        preloadScheduled = true
        preload(.messages, after: 2)
        if ProcessInfo.processInfo.physicalMemory > Self.roomyMemory { preload(.search, after: 5) }
    }

    private func preload(_ tab: AppTab, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.preloadScheduled, !self.memoryWasLow, self.signedIn, self.pages[tab] == nil,
                  self.shell.tabs.contains(tab), UIApplication.shared.applicationState == .active else { return }
            // Making a web view would drop frames mid-scroll. Wait for the finger and the page to rest.
            if let scroll = self.visible?.webView.scrollView, scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                self.preload(tab, after: 1)
                return
            }
            self.makePage(tab).loadRoot()
        }
    }

    @objc private func memoryIsLow() {
        memoryWasLow = true
        dropHiddenPages()
    }

    // MARK: Signing in and out

    private static let profileKey = "profilePath"
    private static let signedInKey = "signedIn"

    private var cookies: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }
    private(set) var signedIn: Bool
    private var account: String?          // Instagram's numeric user ID. Kept in memory only, to notice a switch.
    private var profilePath: String?
    private var readingSession = false

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        // Instagram touches its cookies on nearly every request, so look at most once a second.
        guard !readingSession else { return }
        readingSession = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.readingSession = false
            self?.readSession()
        }
    }

    /// Checks whether you are signed in, by whether Instagram's session cookie exists. Its value is not used.
    private func readSession() {
        cookies.getAllCookies { [weak self] all in
            let mine = all.filter { $0.domain.hasSuffix("instagram.com") && !$0.value.isEmpty }
            let signedIn = mine.contains { $0.name == "sessionid" }
            let account = mine.first { $0.name == "ds_user_id" }?.value
            self?.sessionRead(signedIn: signedIn, account: signedIn ? account : nil)
        }
    }

    private var hasReadSession = false
    private var confirmingSignOut = false

    private func sessionRead(signedIn now: Bool, account newAccount: String?) {
        // Look twice before believing you signed out: starting over loses your place in the feed.
        if hasReadSession && signedIn && !now && !confirmingSignOut {
            confirmingSignOut = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.readSession() }
            return
        }
        confirmingSignOut = false
        let changed = hasReadSession && (now != signedIn || newAccount != account)
        hasReadSession = true
        signedIn = now
        account = newAccount
        defaults.set(now, forKey: Self.signedInKey)
        if changed || !now {
            // The other tabs still show the old account, so they start over.
            dropHiddenPages()
            preloadScheduled = false
        }
        if !now {
            setProfile(nil)
            shell.setUnread(0)
            if changed { startOver() } // sign in from a fresh page, not one that remembers the old account
        }
        refreshShell()
        schedulePreload()
    }

    /// Instagram's page told us which profile is yours.
    func learnedProfile(_ path: String) {
        let path = TabPage.pathOnly(path)
        guard path != "/", path != profilePath else { return }
        let switched = profilePath != nil
        setProfile(path)
        pages[.profile]?.profileKnown(switched: switched)
        refreshShell()
    }

    private func setProfile(_ path: String?) {
        guard path != profilePath else { return }
        profilePath = path
        defaults.set(path, forKey: Self.profileKey)
    }

    /// Signs out of everything by deleting all cookies and site data.
    func clearAllData() {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            guard let self else { return }
            self.hasReadSession = false // this is no surprise, so there is nothing to double-check
            self.sessionRead(signedIn: false, account: nil)
            self.startOver()
        }
    }

    // MARK: Settings

    /// True while the settings screen is open. Changes wait until it closes, so flipping three
    /// switches reloads the page once, not three times.
    var holdSettings = false

    func settingsClosed() {
        holdSettings = false
        applySettings()
    }

    /// Called every few seconds: quiet hours start and end with the clock, not with a settings change.
    /// Waits while you are scrolling, because switching modes replaces the page under your finger.
    func refreshTimeBasedMode() {
        if let scroll = visible?.webView.scrollView, scroll.isTracking || scroll.isDragging || scroll.isDecelerating { return }
        applySettings()
    }

    private func applySettings() {
        let current = ScriptConfig.current()
        guard !holdSettings, current != installed else { return }
        let previous = installed
        installed = current
        shell.setTabs(current.tabs)

        guard let page = visible, previous.messagesOnly == current.messagesOnly, current.tabs.contains(page.tab) else {
            startOver()
            return
        }
        dropHiddenPages()
        preloadScheduled = false
        page.install(InjectedScript.source(current.running(in: page.tab)))
        // The feed's address changes with "Following only". Everything else needs just a reload.
        if page.tab == .home && previous.followingOnly != current.followingOnly { page.loadRoot() } else { page.reload() }
    }

    /// Drops every page and opens the first tab fresh.
    private func startOver() {
        visible?.tearDown()
        if let tab = visible?.tab { pages[tab] = nil }
        visible = nil
        dropHiddenPages()
        preloadScheduled = false
        show(installed.startTab)
    }

    // MARK: Coming back to the app

    func appBecameActive() {
        refreshTimeBasedMode()
        pages.values.forEach { $0.reloadIfBlocked() }
        visible?.recover()
    }
}

/// Stacks the tabs' web views and keeps each one the size of the screen area above the bar.
final class PageContainer: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        for view in subviews where view.frame != bounds { view.frame = bounds }
    }
}

struct WebTabs: UIViewRepresentable {
    let container: PageContainer
    func makeUIView(context: Context) -> PageContainer { container }
    func updateUIView(_ uiView: PageContainer, context: Context) {}
}
