import SwiftUI
import WebKit

/// One tab's web page. It stays alive while you use the other tabs.
final class TabPage: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    /// Hosts that stay inside the app. Anything else opens in Safari.
    private static let internalHosts = ["instagram.com", "facebook.com", "meta.com", "fbcdn.net", "cdninstagram.com", "fbsbx.com"]

    /// "Get the app" links. They are ignored, because you are already in the app.
    private static let appStoreHosts: Set<String> = ["apps.apple.com", "itunes.apple.com"]

    /// A normal iPhone Safari user agent, so Instagram serves its full mobile site.
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    let tab: AppTab
    let webView: WKWebView
    private weak var model: WebModel?

    private(set) var path: String
    private(set) var canGoBack = false
    /// True once any page has finished loading here.
    private(set) var hasLoaded = false
    /// True while the Profile tab waits to hear which profile is yours.
    private(set) var isWaitingForProfile = false
    /// Set when the page died while hidden or in the background. It reloads the next time it is shown.
    private var needsReload = false
    private var shown = false
    private var mediaPaused = false
    /// True when the Profile tab gave up waiting and opened the account page instead.
    private var usedProfileFallback = false

    private let refresh = UIRefreshControl()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var backObservation: NSKeyValueObservation?

    init(tab: AppTab, model: WebModel, script: String) {
        self.tab = tab
        self.model = model
        path = model.rootPath(for: tab).map(Self.pathOnly) ?? "/"

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = [] // lets a reel you open start with its sound on
        config.websiteDataStore = .default() // persistent: keeps the Instagram session cookie on the device
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        config.userContentController.add(WeakMessageHandler(self), name: "qg")
        install(script)

        webView.customUserAgent = Self.userAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false // long-press should not pop up a Safari link preview
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.navigationDelegate = self
        webView.uiDelegate = self

        // Show Instagram's own background until the page draws, not a white flash.
        webView.isOpaque = false
        webView.backgroundColor = .cgPage
        webView.scrollView.backgroundColor = .cgPage
        webView.underPageBackgroundColor = .cgPage

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        webView.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: webView.centerYAnchor),
        ])

        refresh.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        applyScrollRules()

        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
            DispatchQueue.main.async {
                guard let self, self.canGoBack != view.canGoBack else { return }
                self.canGoBack = view.canGoBack
                self.model?.pageChanged(self)
            }
        }
    }

    /// Stops everything this page is doing. Called before it is thrown away.
    func tearDown() {
        backObservation = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.removeFromSuperview()
    }

    /// Takes effect on the next page load.
    func install(_ script: String) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    // MARK: Showing and hiding

    func setShown(_ value: Bool) {
        shown = value
        webView.isHidden = !value
        setMediaPaused(!value)
        tellPageIfVisible()
        if value { recover() }
    }

    /// Stops videos and sound, for hidden tabs and while a pause or limit screen covers the app.
    /// WebKit counts these calls: two pauses need two resumes. So it only hears about real changes.
    func setMediaPaused(_ paused: Bool) {
        guard paused != mediaPaused else { return }
        mediaPaused = paused
        webView.setAllMediaPlaybackSuspended(paused, completionHandler: nil)
    }

    private func tellPageIfVisible() {
        run("window.__cg&&window.__cg.setVisible(\(shown))")
    }

    /// Brings back a page that iOS stopped to save memory, or whose first load never worked.
    func recover() {
        if needsReload {
            reload()
        } else if hasStarted && webView.url == nil && !webView.isLoading {
            loadRoot()
        }
    }

    // MARK: Loading

    private var hasStarted = false

    func loadRoot() {
        // Signed out, Instagram's front page is mostly a big "Open Instagram" button for the other app.
        // Go straight to the login form. If you are signed in after all, Instagram sends you on to the feed.
        if model?.signedIn == false {
            load("/accounts/login/")
            return
        }
        guard let root = model?.rootPath(for: tab) else {
            waitForProfile()
            return
        }
        load(root)
    }

    func load(_ path: String) {
        guard let url = URL(string: WebModel.origin + path) else { return }
        hasStarted = true
        needsReload = false
        isWaitingForProfile = false
        if !hasLoaded { spinner.startAnimating() }
        webView.load(URLRequest(url: url))
    }

    func reload() {
        needsReload = false
        if webView.url == nil { loadRoot() } else { webView.reload() }
    }

    /// Instagram's page tells us which profile is yours. Until it does, show the spinner;
    /// if it never does, open the account page, which at least leads there.
    private func waitForProfile() {
        guard !isWaitingForProfile else { return }
        isWaitingForProfile = true
        spinner.startAnimating()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.isWaitingForProfile else { return }
            self.load("/accounts/edit/")
            self.usedProfileFallback = true
        }
    }

    /// The app now knows which profile is yours. Goes there if this page was still waiting for it.
    func profileKnown(switched: Bool) {
        let stillOnFallback = usedProfileFallback && path == "/accounts/edit/"
        usedProfileFallback = false
        if isWaitingForProfile || stillOnFallback || switched { loadRoot() }
    }

    // MARK: Moving around

    /// A tap on the tab you are already on: back to the tab's first page, then to the top, then refresh.
    func tappedAgain() {
        guard let model, model.rootPath(for: tab) != nil else { return }
        if webView.url == nil { // the first load failed, for example with no connection
            loadRoot()
            return
        }
        if !model.isRoot(path, of: tab) {
            goToRoot()
            return
        }
        let scroll = webView.scrollView
        let top = -scroll.adjustedContentInset.top
        if scroll.contentOffset.y > top + 4 {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: true)
        } else if tab == .search && model.searchShowsRecents {
            run("window.__cg&&window.__cg.openRecents()") // a reload would only blank the page
        } else if path.hasPrefix("/direct/") {
            // The inbox scrolls inside the page, so the page has to do it. Already at the top: refresh.
            let js = "(function(){var n=0;document.querySelectorAll('div').forEach(function(d){"
                + "if(d.scrollTop>0){n++;d.scrollTo({top:0,behavior:'smooth'})}});return n>0})()"
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                if (result as? Bool) != true { self?.reload() }
            }
        } else {
            refresh.beginRefreshing()
            scroll.setContentOffset(CGPoint(x: 0, y: top - refresh.frame.height), animated: true)
            pulledToRefresh()
        }
    }

    func goToRoot() {
        guard let root = model?.rootPath(for: tab) else { return }
        let rootPath = Self.pathOnly(root)
        guard model?.isRoot(path, of: tab) != true else { return }
        // Going back through history keeps your place in the feed. A fresh load would not.
        if let item = webView.backForwardList.backList.last(where: { model?.isRoot(Self.pathOnly($0.url.path), of: tab) == true }) {
            webView.go(to: item)
            return
        }
        guard root == rootPath else { // the Following feed needs its ?variant, which no link has
            load(root)
            return
        }
        webView.evaluateJavaScript("window.__cg?window.__cg.go(\(Self.quoted(rootPath))):false") { [weak self] result, _ in
            if (result as? Bool) != true { self?.load(root) }
        }
    }

    /// Leaves a chat or story that was opened in this tab, after its back arrow led to another tab.
    /// Otherwise the tab would stay on it, with the bar hidden and no way out.
    func leaveFullScreen() {
        // The page steps back by itself first. Only act if that wasn't enough.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !self.shown, Self.isFullScreen(self.path) else { return }
            if let item = self.webView.backForwardList.backList.last(where: { !Self.isFullScreen(Self.pathOnly($0.url.path)) }) {
                self.webView.go(to: item)
            } else {
                self.loadRoot()
            }
        }
    }

    private static func isFullScreen(_ path: String) -> Bool {
        path.hasPrefix("/direct/") || path.hasPrefix("/stories/")
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func run(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"/\""
    }

    /// "/explore" and "/explore/?x=1" both become "/explore/".
    static func pathOnly(_ path: String) -> String {
        let bare = String(path.prefix { $0 != "?" && $0 != "#" })
        return bare.hasSuffix("/") ? bare : bare + "/"
    }

    private func setPath(_ value: String) {
        path = Self.pathOnly(value)
        applyScrollRules()
        model?.pageChanged(self)
    }

    // MARK: Pull to refresh

    /// No pull-to-refresh or bounce in messages and stories: they scroll inside the page, so dragging
    /// down in a chat pulled the whole page instead and reloaded it.
    private func applyScrollRules() {
        let fixed = path.hasPrefix("/direct/") || path.hasPrefix("/stories/")
        let scroll = webView.scrollView
        if scroll.bounces == fixed { scroll.bounces = !fixed }
        let control = fixed ? nil : refresh
        if scroll.refreshControl !== control {
            endRefreshing()
            scroll.refreshControl = control
        }
    }

    @objc private func pulledToRefresh() {
        reload()
        // Normally ends when the page has loaded. This is only for a load that never finishes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.endRefreshing() }
    }

    private func endRefreshing() {
        if refresh.isRefreshing { refresh.endRefreshing() }
    }

    // MARK: Screen Time blocks

    /// A load that Screen Time blocked, retried once the lock is lifted.
    private var blockedLoads = 0

    func reloadIfBlocked() {
        guard blockedLoads > 0 else { return }
        blockedLoads = 0
        if shown { reload() } else { needsReload = true }
    }

    private func handleFailure(_ error: Error) {
        spinner.stopAnimating()
        endRefreshing()
        // WebKit reports Screen Time and content-filter blocks as codes 104 and 105.
        let nsError = error as NSError
        guard nsError.domain == "WebKitErrorDomain", [104, 105].contains(nsError.code) else { return }
        blockedLoads += 1
        if blockedLoads <= 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.reload() }
        }
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "route":
            if let path = body["path"] as? String {
                setPath(path)
                model?.pageRouted(self)
            }
        case "stat":
            if let kind = body["kind"] as? String { model?.pageStat(kind, from: self) }
        case "openTab":
            if let name = body["tab"] as? String, let tab = AppTab(rawValue: name) { model?.pageWants(tab, from: self) }
        case "badge":
            if let count = body["messages"] as? Int { model?.shell.setUnread(count) }
        case "profile":
            if let path = body["path"] as? String { model?.learnedProfile(path) }
        case "log":
            NSLog("[QG %@] %@", tab.rawValue, (body["text"] as? String) ?? "")
        default:
            break
        }
    }

    // MARK: WKNavigationDelegate

    private static func isInternal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true } // about:blank, blob:, data:
        return internalHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Opens a link to another site in Safari. App Store links go nowhere.
    private static func openOutside(_ url: URL) {
        if let host = url.host?.lowercased(), appStoreHosts.contains(host) { return }
        UIApplication.shared.open(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame ?? true else {
            decisionHandler(.allow)
            return
        }
        if let scheme = url.scheme?.lowercased(), scheme != "http", scheme != "https" {
            // Blocks instagram:// and other app links, so nothing bounces you into the native app.
            decisionHandler(["about", "blob", "data"].contains(scheme) ? .allow : .cancel)
            return
        }
        if !Self.isInternal(url) {
            Self.openOutside(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        spinner.stopAnimating()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        blockedLoads = 0
        hasLoaded = true
        spinner.stopAnimating()
        endRefreshing()
        tellPageIfVisible() // a new page starts out thinking it is visible
        if let path = webView.url?.path { setPath(path) }
        model?.pageLoaded(self)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    /// iOS stops a page's process when memory runs low. Reload it now only if you are looking at it.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if shown && UIApplication.shared.applicationState != .background {
            reload()
        } else {
            needsReload = true
        }
    }

    // MARK: WKUIDelegate

    /// Links that ask for a new window load in the same view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Self.isInternal(url) {
                webView.load(navigationAction.request)
            } else {
                Self.openOutside(url)
            }
        }
        return nil
    }

    /// The system still shows its own camera and microphone prompt the first time.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host.hasSuffix("instagram.com") ? .grant : .deny)
    }
}

/// Breaks the retain cycle between the web view's content controller and its page.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
