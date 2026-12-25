import AppKit
import WebKit

// Runs CloseGram's injected script on a fake Instagram page and checks what the user would see.
// Usage: webtest <folder with page.html and helpers.js> <Settings.swift text, to check the config keys>

/// Stands in for the app's ScriptConfig, so the script can be compiled here on its own.
struct ScriptConfig: Encodable {
    static let defaults: [String: Any] = [
        "blockReels": true, "blockExplore": true, "hideSuggested": true, "hideFeedReels": true,
        "followingOnly": false, "feedCap": 0, "stopAtSeen": false, "hideLikes": false, "hideStories": false,
        "messagesOnly": false, "grayscale": false, "tab": "home", "nativeNav": true,
    ]
    var values = defaults

    struct Key: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        for (name, value) in values {
            let key = Key(stringValue: name)
            switch value {
            case let v as Bool: try box.encode(v, forKey: key)
            case let v as Int: try box.encode(v, forKey: key)
            default: try box.encode(value as? String ?? "", forKey: key)
            }
        }
    }
}

// MARK: Fake Instagram server

/// Feed pages, one letter per post: m friend's post, t friend's post whose caption is "Use the app",
/// o your own post, c reel, a ad, x suggested, n account you don't follow, l ad only its late label gives away.
final class FakeInstagram: NSObject, WKURLSchemeHandler {
    let html: String
    let pages: [String]
    let endless: String?
    private(set) var served: [String: Character] = [:]

    init(html: String, pages: [String], endless: String?) {
        self.html = html
        self.pages = pages
        self.endless = endless
    }

    private func edge(_ kind: Character, page: Int, index: Int) -> [String: Any] {
        let id = "p\(page)_\(index)"
        served[id] = kind
        let names: [Character: String] = ["m": "media", "t": "media", "o": "own", "c": "clips", "a": "ad", "x": "explore", "n": "notFollowed", "l": "lateAd"]
        let media: [String: Any] = [
            "pk": id, "id": id, "code": "C\(id)", "media_type": kind == "c" ? 2 : 1,
            "product_type": kind == "c" ? "clips" : "feed", "inventory_source": "media_or_ad",
            "user": [
                "pk": kind == "o" ? "me" : "u\(index)", "username": kind == "o" ? "test_person" : "friend\(page)\(index)",
                "friendship_status": ["following": !"xno".contains(kind)],
            ] as [String: Any],
            "video_dash_manifest": String(repeating: "x", count: 900),
            "test_kind": names[kind]!, "test_height": 380 + (page * 7 + index * 3) % 5 * 90,
            "test_caption": kind == "t" ? "Use the app" : "A caption",
        ]
        var node: [String: Any] = ["__typename": "XDTFeedItem"]
        for key in ["media", "ad", "explore_story", "end_of_feed_demarcator", "stories_netego", "suggested_users",
                    "bloks_netego", "abra_icebreakers_in_feed_unit", "ad4ad_in_webfeed"] { node[key] = NSNull() }
        switch kind {
        case "a": node["ad"] = ["items": [media], "ad_id": id] as [String: Any]
        case "x": node["explore_story"] = ["media": media, "title": "Suggested for you"] as [String: Any]
        default: node["media"] = media
        }
        return ["node": node, "cursor": "cur\(page)"]
    }

    private func connection(_ page: Int) -> [String: Any] {
        let kinds = page <= pages.count ? pages[page - 1] : (endless ?? "")
        return ["xdt_api__v1__feed__timeline__connection": [
            "edges": kinds.enumerated().map { edge($1, page: page, index: $0) },
            "page_info": ["has_next_page": page < pages.count || endless != nil, "end_cursor": "\(page + 1)",
                          "has_previous_page": false, "start_cursor": NSNull()] as [String: Any],
        ] as [String: Any]]
    }

    private func json(_ object: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }

    private func firstPage() -> String {
        // The nesting Instagram uses for data that ships inside the page.
        let result: [String: Any] = ["__bbox": ["complete": true, "result": ["data": connection(1)]] as [String: Any]]
        let inner: [Any] = ["RelayPrefetchedStreamCache", "next", [], ["adp_PolarisFeedRoot", result] as [Any]]
        let outer: [Any] = ["ScheduledServerJS", "handle", NSNull(), [["__bbox": ["require": [inner]]]]]
        return "<script type=\"application/json\" data-sjs>\(json(["require": [outer]]))</script>"
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        if url.path == "/graphql/query" {
            let page = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value ?? "") ?? 1
            let body = json(["data": connection(page), "extensions": ["is_final": true]] as [String: Any])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.reply(task, body, "application/json") }
        } else {
            reply(task, html.replacingOccurrences(of: "<!--FIRST_PAGE-->", with: url.path == "/" ? firstPage() : ""), "text/html")
        }
    }
    private var stopped = Set<ObjectIdentifier>()
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }
    private func reply(_ task: WKURLSchemeTask, _ body: String, _ type: String) {
        guard !stopped.contains(ObjectIdentifier(task)) else { return }
        let data = Data(body.utf8)
        task.didReceive(HTTPURLResponse(url: task.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": type + "; charset=utf-8"])!)
        task.didReceive(data)
        task.didFinish()
    }
}

// MARK: One web view showing the fake page

@MainActor
final class Page: NSObject, WKScriptMessageHandler {
    let server: FakeInstagram
    let webView: WKWebView
    private let window: NSWindow
    private(set) var messages: [[String: Any]] = []

    /// Times everything the injected script does in its callbacks.
    private static let timingBefore = """
    (function () {
      var M = window.__m = { ms: 0, max: 0, calls: 0 }, depth = 0;
      function timed(fn) {
        if (typeof fn !== 'function') { return fn; }
        return function () {
          var outer = depth++, t = performance.now();
          try { return fn.apply(this, arguments); } finally {
            depth--;
            if (!outer) { var d = performance.now() - t; M.ms += d; M.calls++; if (d > M.max) { M.max = d; } }
          }
        };
      }
      ['setTimeout', 'setInterval', 'requestAnimationFrame', 'requestIdleCallback', 'queueMicrotask'].forEach(function (name) {
        var was = window[name];
        if (!was) { return; }
        window[name] = function (fn) {
          if (depth) { arguments[0] = timed(fn); }
          return was.apply(window, arguments);
        };
      });
      ['MutationObserver', 'IntersectionObserver', 'ResizeObserver'].forEach(function (name) {
        var Was = window[name];
        window[name] = class extends Was { constructor(fn, o) { super(depth ? timed(fn) : fn, o); } };
      });
      var add = EventTarget.prototype.addEventListener;
      EventTarget.prototype.addEventListener = function (type, fn, o) {
        return add.call(this, type, depth ? timed(fn) : fn, o);
      };
      M.stop = function () { depth--; };
      depth++;
    })();
    """

    init(_ config: [String: Any] = [:], path: String = "/", pages: [String] = ["mm"], endless: String? = nil,
         script: Bool = true, options: String = "{}", before: String = "") {
        let html = try! String(contentsOfFile: folder + "/page.html", encoding: .utf8)
        let helpers = try! String(contentsOfFile: folder + "/helpers.js", encoding: .utf8)
        server = FakeInstagram(html: html, pages: pages, endless: endless)

        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.setURLSchemeHandler(server, forURLScheme: "ig")
        func add(_ source: String) {
            setup.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        add("window.__fakeOpts = \(options);\n\(before)\n\(helpers)")
        if script {
            var values = ScriptConfig.defaults
            values.merge(config) { $1 }
            add(Self.timingBefore)
            add(InjectedScript.source(ScriptConfig(values: values)))
            add("window.__m.stop();")
        }
        let size = NSRect(x: 0, y: 0, width: 390, height: 760)
        webView = WKWebView(frame: size, configuration: setup)
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

        // On screen but see-through, so WebKit runs it at full speed without getting in the way.
        window = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = webView
        super.init()
        setup.userContentController.add(self, name: "qg")
        let occlusion = Selector(("_setWindowOcclusionDetectionEnabled:"))
        if webView.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(webView.method(for: occlusion), to: Setter.self)(webView, occlusion, false)
        }
        window.orderFrontRegardless()
        webView.load(URLRequest(url: URL(string: "ig://www.instagram.com" + path)!))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }

    func sent(_ type: String) -> [[String: Any]] { messages.filter { $0["type"] as? String == type } }

    /// The same with a time limit, for a page that may keep reloading itself: that never answers.
    func js(_ body: String, within seconds: Double) async -> Any? {
        await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            var answered = false
            func answer(_ value: Any?) { if !answered { answered = true; done.resume(returning: value) } }
            Task { @MainActor in answer(await self.js(body)) }
            Task { @MainActor in await pause(seconds); answer("no answer") }
        }
    }

    /// Runs the body of an async function in the page and returns its value.
    func js(_ body: String) async -> Any? {
        do {
            return try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
        } catch {
            return "JS error: \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error)"
        }
    }
    func bool(_ expression: String) async -> Bool { await js("return !!(\(expression));") as? Bool ?? false }
    func int(_ expression: String) async -> Int { (await js("return Number(\(expression));") as? NSNumber)?.intValue ?? -1 }
    func text(_ expression: String) async -> String { String(describing: await js("return String(\(expression));") ?? "nil") }

    func ready() async {
        for _ in 0..<100 {
            if await js("return !!(window.__fake && window.__fake.appBarDecided);", within: 2) as? Bool == true { break }
            await pause(0.1)
        }
        await pause(0.4)
    }
    func close() {
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        window.orderOut(nil)
        window.contentView = nil
    }
}

func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

// MARK: Reporting

/// Scenarios run side by side, so each one collects its lines and prints them together at the end.
@MainActor final class Report {
    private(set) var lines: [String] = []
    private(set) var failed = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append((ok ? "  pass  " : "  FAIL  ") + name + (detail.isEmpty ? "" : "   [\(detail)]"))
        if !ok { failed += 1 }
    }
}
struct Run { var jumps = -1, biggest = -1, blank = -1, y = -1, steps = 0
    init(_ any: Any?) {
        guard let d = any as? [String: Any] else { print("scroll run failed: \(String(describing: any))"); return }
        func n(_ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? -1 }
        (jumps, biggest, blank, y, steps) = (n("jumps"), n("biggest"), n("blank"), n("y"), n("steps"))
    }
    var smooth: Bool { jumps == 0 }
    var detail: String { "\(jumps) jumps, biggest \(biggest)px, \(blank) blank of \(steps) steps" }
}

// MARK: Scenarios

/// A feed as it really looks: about four in five items are reels, ads or suggestions. Pages 3 and 4 have nothing to show.
let realisticFeed = ["mcatcxcm", "calmcomncc", "ccccaccccc", "accxccccac", "mcclcmcacc", "cmcaccmxcc", "ccmacclccm", "cxcmccaccm", "mccmcaccnc", "ccmccamccl"]
let folder = CommandLine.arguments[1]

@MainActor func scrollBothWays(_ page: Page) async -> (down: Run, up: Run) {
    await pause(1)
    let down = Run(await page.js("return await window.__t.scroll(45, 500, 240);"))
    let up = Run(await page.js("return await window.__t.scroll(80, -500, 240);"))
    return (down, up)
}

@MainActor func controlScenario(_ report: Report) async {
    // Without the script nothing may jump, or the checks below would blame the script for the page's own faults.
    let page = Page(pages: realisticFeed, script: false)
    await page.ready()
    let run = await scrollBothWays(page)
    report.check("control: fake page alone is smooth going down", run.down.smooth && run.down.blank == 0, run.down.detail)
    report.check("control: fake page alone is smooth going up", run.up.smooth && run.up.blank == 0, run.up.detail)
    page.close()
}

@MainActor func scrollScenario(_ report: Report) async {
    let page = Page(pages: realisticFeed)
    await page.ready()
    report.check("scroll: a caption reading \"Use the app\" is left alone",
          await page.bool("Array.from(document.querySelectorAll('article span')).some(function (s) { return s.textContent === 'Use the app' && window.__t.shown(s) && window.__t.shown(s.closest('article')); })"))

    let start = await page.int("performance.now()")
    let before = await page.int("window.__m.ms")
    let run = await scrollBothWays(page)
    let wall = await page.int("performance.now()") - start
    let spent = await page.int("window.__m.ms") - before
    let longest = await page.int("Math.round(window.__m.max)")

    // A pinned header can get stuck in the middle of the feed on a real iPhone, so it must scroll away.
    _ = await page.js("scrollTo(0, 900); await window.__t.sleep(200);")
    let header = await page.text("Math.round(document.querySelector('header.top').getBoundingClientRect().top)")
    _ = await page.js("scrollTo(0, 0); await window.__t.sleep(200);")
    report.check("scroll: Instagram's header scrolls away with the page", header == "-900", "top at \(header)")
    report.check("scroll: no jumps going down", run.down.smooth, run.down.detail)
    report.check("scroll: no blank screen going down", run.down.blank == 0, "\(run.down.blank) of \(run.down.steps) steps")
    report.check("scroll: no jumps going up", run.up.smooth, run.up.detail)
    report.check("scroll: no blank screen going up", run.up.blank == 0, "\(run.up.blank) of \(run.up.steps) steps")
    for (when, test) in [("on first load", "/^p1_/.test(id)"), ("on later pages", "!/^p1_/.test(id)")] {
        let made = await page.int("Object.keys(window.__fake.mountedIds).filter(function (id) { return \(test) && ['ad', 'clips', 'explore', 'notFollowed'].indexOf(window.__fake.mountedIds[id]) >= 0; }).length")
        let drawn = await page.text("Object.keys(window.__fake.painted).filter(function (id) { return \(test); }).map(function (id) { return id + ' ' + window.__fake.painted[id]; }).join(', ')")
        report.check("scroll: unwanted posts hidden before they are first drawn, \(when)", made > 0 && drawn.isEmpty, drawn.isEmpty ? "\(made) created" : "drawn: \(drawn)")
    }
    let total = realisticFeed.count
    let last = await page.text("window.__fake.requests + 1")
    report.check("scroll: reached the last page of the feed", last == "\(total)", "page \(last) of \(total)")
    report.check("scroll: your own post is kept", await page.bool("Object.values(window.__fake.seen).indexOf('own') >= 0"))

    let kinds = page.server.served.values
    let suggested = page.sent("stat").filter { $0["kind"] as? String == "suggested" }.count
    let reels = page.sent("stat").filter { $0["kind"] as? String == "feedReel" }.count
    let maxSuggested = kinds.filter { "axnl".contains($0) }.count, maxReels = kinds.filter { $0 == "c" }.count
    report.check("scroll: each hidden post is counted once", suggested > 0 && suggested <= maxSuggested && reels > 0 && reels <= maxReels,
          "suggested \(suggested) of \(maxSuggested), reels \(reels) of \(maxReels)")
    report.check("scroll: script uses under 2% of the main thread", Double(spent) < Double(wall) * 0.02,
          "\(spent)ms of \(wall)ms")
    report.check("scroll: no single script task over 8ms", longest <= 8, "longest \(longest)ms")
    report.check("scroll: no page errors", await page.int("window.__fake.errors.length") == 0, await page.text("window.__fake.errors.slice(0, 2).join(' | ')"))
    page.close()
}

@MainActor func hiddenRunScenario(_ report: Report, _ name: String, options: String) async {
    // Many hidden posts in a row. Instagram reserves 800px for each before it is created and all of that goes
    // away at once; when they are created again, a browser that holds its place above them can throw you back.
    let layouts = [
        ("mid-page", ["mmm", "mmccccccccmmmm", "mmmm"]),
        ("at the end of a page", ["mmm", "mmmacccxcc", "ccccmmmm", "mmm"]),
        ("in the order that looped on the live site", ["mmmmmmmm", "mmcmcccmmmccmmmm", "mmmm"]),
    ]
    await withTaskGroup(of: Void.self) { group in
        for (place, pages) in layouts {
            group.addTask { @MainActor in
                let page = Page(pages: pages, options: options)
                await page.ready()
                await pause(1)
                let down = Run(await page.js("return await window.__t.scroll(36, 450, 200);"))
                let last = await page.bool("Object.keys(window.__fake.seen).some(function (id) { return /^p\(pages.count)_/.test(id); })")
                let up = Run(await page.js("return await window.__t.scroll(50, -450, 200);"))
                let again = Run(await page.js("return await window.__t.scroll(24, 450, 200);"))
                let turned = Run(await page.js("return await window.__t.scroll(12, -450, 200);"))
                let runs = [("down", down), ("up", up), ("down again", again), ("up again", turned)]
                let bad = runs.filter { !$1.smooth || $1.blank > 0 }.map { "\($0): \($1.detail)" }
                report.check("\(name): smooth both ways, hidden posts \(place)", bad.isEmpty, bad.joined(separator: "; "))
                report.check("\(name): gets past hidden posts \(place)", last, "page \(await page.int("window.__fake.requests + 1")) of \(pages.count)")
                page.close()
            }
        }
    }
}

@MainActor func stallScenario(_ report: Report) async {
    // One post, then five pages with nothing to show. No scrolling: the next page has to be asked for anyway.
    let page = Page(pages: ["m", "ccacc", "aacxc", "ccccc", "xxacc", "ccccc", "mmm"])
    await page.ready()
    _ = await page.js("window.scrollBy(0, 5000);")
    let reached = await page.js("return await window.__t.until(function () { return Object.keys(window.__fake.seen).some(function (id) { return /^p7_/.test(id); }); }, 6000);") as? Bool ?? false
    report.check("stall: loading gets past pages with nothing to show", reached, "page \(await page.int("window.__fake.requests + 1")) of 7")
    page.close()
}

@MainActor func aheadScenario(_ report: Report) async {
    // With Instagram's feed component on the page, posts are asked for well before the end.
    let page = Page(pages: ["mc"], endless: "mcacmcccmc", options: "{component: true}")
    await page.ready()
    let early = await page.js("return await window.__t.until(function () { return window.__fake.waiting() >= 4; }, 4000);") as? Bool ?? false
    report.check("ahead: more pages load before the first scroll", early, "\(await page.int("window.__fake.requests")) pages, \(await page.text("window.__fake.waiting().toFixed(1)")) screens waiting")
    let least = await page.js("""
    var least = Infinity;
    for (var i = 0; i < 16; i++) { window.scrollBy(0, innerHeight); await window.__t.sleep(500); least = Math.min(least, window.__fake.waiting()); }
    return least;
    """) as? Double ?? -1
    report.check("ahead: next page is requested several screens before the end", least >= 2, String(format: "at least %.1f screens waiting while scrolling", least))
    let before = await page.int("window.__fake.requests")
    await pause(2.5)
    let after = await page.int("window.__fake.requests")
    report.check("ahead: loading rests once enough is waiting", after - before <= 2, "\(after - before) more pages in 2.5 s")
    page.close()

    // A feed with nothing to show must not load forever by itself.
    let empty = Page(pages: ["m"], endless: "ccacc", options: "{component: true}")
    await empty.ready()
    await pause(14)
    let alone = await empty.int("window.__fake.requests")
    await pause(3)
    let later = await empty.int("window.__fake.requests")
    report.check("ahead: stops by itself when there is nothing to show", alone >= 1 && alone <= 20 && later == alone,
                 "\(alone) pages, then \(later - alone) more in 3 s")
    empty.close()
}

@MainActor func stopScenario(_ report: Report, _ name: String, _ config: [String: Any], options: String = "{}", before: String = "", words: String, most: Int) async {
    let page = Page(config, pages: ["mcmc"], endless: "mcacmcccmc", options: options, before: before)
    await page.ready()
    _ = await page.js("await window.__t.scroll(40, 1200, 120);")
    await pause(1)
    let requests = await page.int("window.__fake.requests")
    _ = await page.js("await window.__t.scroll(4, -300, 120); await window.__t.scroll(12, 1200, 120); await window.__t.sleep(1500);")
    let later = await page.int("window.__fake.requests")
    report.check("\(name): loading stops", later == requests, "\(requests) requests, then \(later)")
    let shown = await page.int("Object.keys(window.__fake.seen).length")
    report.check("\(name): only the allowed posts are shown", shown > 0 && shown <= most, "\(shown) shown, at most \(most)")
    let card = await page.bool("Array.from(document.querySelectorAll('body *')).some(function (n) { var r = n.getBoundingClientRect(); return n.children.length === 0 && n.textContent.indexOf(\(words)) >= 0 && window.__t.shown(n) && r.top < innerHeight && r.bottom > 0; })")
    report.check("\(name): the end card is on screen at the bottom", card)

    // The button carries on from the same place: new posts, no jump back up.
    let y = await page.int("Math.round(scrollY)")
    _ = await page.js("document.querySelector('.qg-stop button').click(); await window.__t.sleep(400);")
    let yAfter = await page.int("Math.round(scrollY)")
    _ = await page.js("await window.__t.scroll(40, 900, 120); await window.__t.sleep(500);")
    let more = await page.int("Object.keys(window.__fake.seen).length")
    report.check("\(name): the button shows more posts from the same place", more > shown && abs(yAfter - y) < 5, "\(shown) shown, then \(more); moved \(yAfter - y)px")
    if config["feedCap"] != nil {
        let next = await page.text("(document.querySelector('.qg-stop b') || {}).textContent || ''")
        report.check("\(name): and stops again after as many", more <= most * 2 && next == "That's \(most * 2) posts", "\(more) shown, card says \(next)")
    }
    page.close()
}

@MainActor func bannerScenario(_ report: Report) async {
    let natural = Page()
    await natural.ready()
    report.check("banner: Instagram's own dismissed flag is set", !(await natural.bool("window.__t.shown('.appbar')")))
    report.check("banner: promo card hidden on Home", !(await natural.bool("window.__t.shown('._a9_9')")))
    natural.close()

    let forced = Page(options: "{forceAppBar: true}")
    await forced.ready()
    let there = await forced.bool("document.querySelector('.appbar')")
    let shown = await forced.bool("window.__t.shown('.appbar')")
    report.check("banner: still hidden if Instagram ignores the flag", !shown, there ? "" : "banner element was removed")
    report.check("banner: page and header stay visible", await forced.bool("window.__t.shown('main') && window.__t.shown('header.top') && window.__t.postsOnScreen() > 0"))
    forced.close()

    let profile = Page(["tab": "profile"], path: "/test_person/")
    await profile.ready()
    report.check("banner: promo card hidden on Profile", !(await profile.bool("window.__t.shown('._a9_9')")))
    report.check("banner: rest of the profile stays", await profile.bool("window.__t.shown('#profile')"))
    profile.close()

    for path in ["/accounts/login/", "/challenge/abc/"] {
        let login = Page(path: path)
        await login.ready()
        report.check("banner: login screen untouched on \(path)", await login.bool("window.__t.shown('#login') && window.__t.shown('#login input') && window.__t.shown('#login [role=button]') && location.pathname === '\(path)'"))
        login.close()
    }
}

@MainActor func navScenario(_ report: Report) async {
    let native = Page()
    await native.ready()
    report.check("nav: Instagram's bar hidden when the app has its own", !(await native.bool("window.__t.shown('.nav')")))
    report.check("nav: floating Messages bubble hidden too", !(await native.bool("window.__t.shown('.bubble')")))
    report.check("nav: header stays", await native.bool("window.__t.shown('header.top') && window.__t.shown('header.top a')"))
    let badges = native.sent("badge").compactMap { ($0["messages"] as? NSNumber)?.intValue }
    report.check("nav: unread badge sent once", badges.count == 1 && (badges[0] == 13 || badges[0] == 9), "\(badges)")
    let profiles = native.sent("profile").compactMap { $0["path"] as? String }
    report.check("nav: own profile path sent once", profiles == ["/test_person/"], "\(profiles)")
    _ = await native.js("window.__fake.setUnread(2); await window.__t.sleep(600); window.__fake.setUnread(2); await window.__t.sleep(600);")
    let after = native.sent("badge").compactMap { ($0["messages"] as? NSNumber)?.intValue }
    report.check("nav: badge sent again only when it changes", after.last == 2 && after.count == badges.count + 1, "\(after)")
    _ = await native.js("window.__fake.setUnread(0); await window.__t.sleep(900);")
    let cleared = native.sent("badge").compactMap { ($0["messages"] as? NSNumber)?.intValue }
    report.check("nav: badge cleared when everything is read", cleared.last == 0, "\(cleared)")
    native.close()

    let web = Page(["nativeNav": false])
    await web.ready()
    report.check("nav: Instagram's bar stays when the app has none", await web.bool("window.__t.shown('.nav') && window.__t.shown('.nav a[href=\"/direct/inbox/\"]')"))
    web.close()
}

@MainActor func tabsScenario(_ report: Report) async {
    // A tap on a link to another tab.
    let home = Page()
    await home.ready()
    _ = await home.js("document.querySelector('.nav a[href=\"/direct/inbox/\"]').click(); await window.__t.sleep(700);")
    let tap = home.sent("openTab").first
    report.check("tabs: tapping a Messages link asks for the tab", tap?["tab"] as? String == "messages" && tap?["path"] as? String == "/direct/inbox/", "\(tap ?? [:])")
    report.check("tabs: and Home stays where it was", await home.bool("location.pathname === '/' && window.__t.postsOnScreen() > 0"), await home.text("location.pathname"))
    _ = await home.js("document.querySelector('header.top a').click(); await window.__t.sleep(300);")
    let opened = await home.text("location.pathname")
    report.check("tabs: ordinary links still open in the tab", opened == "/notifications/", opened)
    home.close()

    // Instagram's own code moving to another tab's page, as the inbox back arrow does.
    let messages = Page(["tab": "messages"], path: "/direct/inbox/")
    await messages.ready()
    let depth = await messages.int("history.length")
    _ = await messages.js("window.__fake.push('/'); await window.__t.sleep(900);")
    let routed = messages.sent("openTab").first
    report.check("tabs: page moving to Home by itself asks for the tab", routed?["tab"] as? String == "home", "\(routed ?? [:])")
    report.check("tabs: and Messages returns to the inbox", await messages.text("location.pathname") == "/direct/inbox/", await messages.text("location.pathname") + ", history was \(depth)")
    _ = await messages.js("window.__fake.push('/direct/t/123/'); await window.__t.sleep(500);")
    let chat = await messages.text("location.pathname")
    report.check("tabs: opening a chat stays in Messages", chat == "/direct/t/123/" && messages.sent("openTab").count <= 1, chat)
    messages.close()

    let search = Page(["tab": "search"], path: "/explore/")
    await search.ready()
    report.check("tabs: opening Search or a post there asks for no other tab", search.sent("openTab").isEmpty, "\(search.sent("openTab"))")
    report.check("tabs: search box stays, grid hidden", await search.bool("window.__t.shown('#search') && !window.__t.shown('main a[href^=\"/p/\"]')"))
    search.close()
}

@MainActor func functionsScenario(_ report: Report) async {
    let page = Page(["tab": "search"], path: "/explore/")
    await page.ready()
    report.check("functions: __cg exists", await page.bool("window.__cg && window.__cg.go && window.__cg.setVisible"))
    _ = await page.js("window.__fake.push('/p/ABC/'); await window.__t.sleep(400);")
    let back = await page.text("window.__cg.go('/explore/')")
    await pause(0.5)
    let path = await page.text("location.pathname")
    report.check("functions: go() moves within the page", back == "true" && path == "/explore/", "returned \(back), now at \(path)")
    report.check("functions: go() doesn't trigger a tab switch", page.sent("openTab").isEmpty, "\(page.sent("openTab"))")
    let missing = await page.text("window.__cg.go('/nobody_has_a_link_here/')")
    let still = await page.text("location.pathname")
    report.check("functions: go() returns false with no such link", missing == "false" && still == "/explore/", "returned \(missing), now at \(still)")
    page.close()

    let home = Page(["hideFeedReels": false], pages: ["cmcmm"])
    await home.ready()
    let playing = "Array.from(document.querySelectorAll('video')).filter(function (v) { return !v.paused; }).length"
    let before = await home.int(playing)
    _ = await home.js("window.__cg.setVisible(false); await window.__t.sleep(200);")
    let hidden = await home.int(playing)
    report.check("functions: setVisible(false) pauses videos", before > 0 && hidden == 0, "\(before) playing, then \(hidden)")
    _ = await home.js("window.__cg.setVisible(true); await window.__t.sleep(200);")
    report.check("functions: page still works after setVisible(true)", await home.bool("window.__t.postsOnScreen() > 0 && window.__fake.errors.length === 0"))
    home.close()
}

@MainActor func optionsScenario(_ report: Report) async {
    let page = Page(["hideLikes": true, "hideStories": true], pages: ["mmmm"])
    await page.ready()
    await pause(0.5)
    report.check("options: like counts hidden", !(await page.bool("Array.from(document.querySelectorAll('article .count, article a[href$=\"/liked_by/\"]')).some(window.__t.shown)")))
    report.check("options: stories bar hidden", !(await page.bool("window.__t.shown('.stories')")))
    report.check("options: posts still shown", await page.bool("window.__t.postsOnScreen() > 0"))
    page.close()

    let plain = Page(["hideSuggested": false, "hideFeedReels": false], pages: ["cxanm"])
    await plain.ready()
    _ = await plain.js("await window.__t.scroll(8, 400, 100);") // the later posts aren't created until you scroll
    let seen = await plain.int("Object.keys(window.__fake.seen).length")
    report.check("options: nothing filtered when the switches are off", seen == 5, "\(seen) of 5 shown")
    plain.close()
}

/// The harness has to send every setting the app sends, or it would test a different script.
@MainActor func configScenario(_ report: Report) {
    let text = (try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)) ?? ""
    guard let start = text.range(of: "struct ScriptConfig") else { report.check("config: ScriptConfig found in Settings.swift", false); return }
    let body = text[start.upperBound...]
    let end = body.range(of: "static func")?.lowerBound ?? body.endIndex
    let names = body[..<end].split(separator: "\n").compactMap { line -> String? in
        let parts = line.trimmingCharacters(in: .whitespaces).split(whereSeparator: { " :".contains($0) })
        return parts.count >= 3 && ["var", "let"].contains(parts[0]) ? String(parts[1]) : nil
    }
    let missing = names.filter { ScriptConfig.defaults[$0] == nil }
    report.check("config: every app setting is covered here", !names.isEmpty && missing.isEmpty, missing.isEmpty ? "\(names.count) settings" : "missing \(missing)")
}

/// A reel someone sent you opens in an endless viewer. Only that one video may ever be on screen.
@MainActor func reelScenario(_ report: Report) async {
    // Each way of moving on. Every one returns the reel on screen, the address and how many videos show.
    let state = "window.__fake.reel() + ' ' + location.pathname.replace('/reel/', '/reels/') + ' ' + Array.from(document.querySelectorAll('.slide')).filter(function (s) { return window.__t.shown(s); }).length"
    func swipe(_ on: String) -> String {
        """
        (function () {
          var target = document.querySelector('\(on)');
          return ['touchstart', 'touchmove', 'touchmove', 'touchend'].map(function (type, i) {
            var e = new Event(type, { bubbles: true, cancelable: true }), touch = { clientX: 150, clientY: 400 - i * 60 };
            e.changedTouches = [touch]; e.touches = i === 3 ? [] : [touch];
            target.dispatchEvent(e);
            return e.defaultPrevented;
          }).some(Boolean);
        })()
        """
    }
    let moves = [
        ("a swipe", swipe(".slide video")),
        ("the wheel", "document.querySelector('.slide video').dispatchEvent(new WheelEvent('wheel', { deltaY: 300, bubbles: true, cancelable: true }))"),
        ("the arrow key", "document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true, cancelable: true }))"),
        ("Instagram moving on by itself", "window.__fake.nextReel()"),
    ]
    func tryAll(_ page: Page, _ name: String, _ expected: String) async {
        for (what, action) in moves {
            _ = await page.js("\(action); await window.__t.sleep(500);", within: 5)
            let now = String(describing: await page.js("return \(state);", within: 5) ?? "nil")
            report.check("reel: \(name), \(what) changes nothing", now == expected, now)
        }
    }

    let chat = Page(["tab": "messages"], path: "/direct/t/9/")
    await chat.ready()
    _ = await chat.js("window.__same = true; document.querySelector('.card').click(); await window.__t.sleep(700);", within: 5)
    let opened = String(describing: await chat.js("return \(state);", within: 5) ?? "nil")
    report.check("reel: tapping one in a chat opens that one alone", opened == "R2 /reels/R2/ 1", opened)
    guard opened.hasPrefix("R") else { return chat.close() } // it keeps reloading; nothing below could answer
    await tryAll(chat, "opened from a chat", "R2 /reels/R2/ 1")
    let muted = "Array.from(document.querySelectorAll('.slide video')).map(function (v) { return v.muted ? 'm' : 's'; }).join('')"
    let sound = await chat.text(muted)
    report.check("reel: it starts with sound, the others stay muted", sound == "smmmm", sound)
    _ = await chat.js("document.querySelector('#R2 button').click(); await window.__t.sleep(3000);")
    let quiet = await chat.text(muted)
    report.check("reel: muting it by hand sticks", quiet == "mmmmm", quiet)
    report.check("reel: without reloading the page", await chat.bool("window.__same"))
    let comments = await chat.text("(function () { var c = document.querySelector('#R2 .remarks'); c.scrollTop = 100; return c.scrollTop + ' ' + \(swipe("#R2 .remarks div")); })()")
    report.check("reel: comments still scroll", comments == "100 false", comments)
    _ = await chat.js("history.back(); await window.__t.sleep(500); document.querySelectorAll('.card')[1].click(); await window.__t.sleep(700);")
    let second = await chat.text(state)
    report.check("reel: another one from the chat still opens", second == "R4 /reels/R4/ 1", second)
    let secondSound = await chat.text(muted)
    report.check("reel: and starts with sound again", secondSound == "smmmm", secondSound)
    chat.close()

    let over = Page(["tab": "messages"], path: "/direct/t/9/")
    await over.ready()
    _ = await over.js("window.__fake.openOverChat('R3'); await window.__t.sleep(700);")
    await tryAll(over, "over the chat", "R3 /direct/t/9/ 1")
    _ = await over.js("document.querySelector('#over').remove(); await window.__t.sleep(400);")
    report.check("reel: the chat is free again once it is closed", await over.bool("document.body.dispatchEvent(new WheelEvent('wheel', { deltaY: 300, bubbles: true, cancelable: true }))"))
    over.close()

    for (name, path, options) in [("opened as /reel/", "/reel/R1/", "{}"), ("in a viewer that scrolls the page", "/reels/R1/", "{pageViewer: true}")] {
        let page = Page(["tab": "messages", "messagesOnly": true], path: path, options: options)
        await page.ready()
        _ = await page.js("await window.__t.sleep(700);", within: 5)
        await tryAll(page, name, "R1 /reels/R1/ 1")
        page.close()
    }

    let story = Page(path: "/stories/friend1/1/")
    await story.ready()
    report.check("reel: stories are left alone", await story.bool("document.querySelectorAll('.story video').length === 2 && !document.querySelector('[data-qg-one]')"))
    story.close()

    let off = Page(["blockReels": false, "tab": "reels"], path: "/reels/R1/")
    await off.ready()
    _ = await off.js("window.__fake.nextReel(); await window.__t.sleep(700);")
    let moved = await off.text("window.__fake.reel()")
    report.check("reel: nothing is held when Block Reels is off", moved == "R2", moved)
    off.close()
}

@MainActor func runAll() async {
    let only = ProcessInfo.processInfo.environment["ONLY"]
    typealias Scenario = (name: String, body: @MainActor (Report) async -> Void)
    // The long scrolls first, a few at a time so they don't slow each other down; then the quick ones together.
    let groups: [[Scenario]] = [
        [("config", { configScenario($0) }), ("control", controlScenario), ("scroll", scrollScenario), ("run", { await hiddenRunScenario($0, "run", options: "{}") }),
         ("run on old iOS", { await hiddenRunScenario($0, "run on old iOS", options: "{oldSafari: true}") })],
        [
            ("stall", stallScenario), ("ahead", aheadScenario),
            ("cap, loading ahead", { await stopScenario($0, "cap, loading ahead", ["feedCap": 10], options: "{component: true}", words: "\"10 posts\"", most: 10) }),
            ("cap", { await stopScenario($0, "cap", ["feedCap": 10], words: "\"10 posts\"", most: 10) }),
            // Post 0 of page 3 was seen on an earlier visit; 2 posts of page 1 and 3 of page 2 come before it.
            ("seen", { await stopScenario($0, "seen", ["stopAtSeen": true], before: "if (!localStorage.getItem('qgSeen')) { localStorage.setItem('qgSeen', JSON.stringify({ Cp3_0: Date.now() - 86400000 })); }", words: "\"caught up\"", most: 5) }),
            ("reel", reelScenario), ("banner", bannerScenario), ("nav", navScenario), ("tabs", tabsScenario),
            ("functions", functionsScenario), ("options", optionsScenario),
        ],
    ]
    var passed = 0, failed = 0
    for group in groups {
        let tasks = group.filter { only == nil || $0.name.contains(only!) }.map { scenario in
            Task { @MainActor in
                let report = Report()
                await scenario.body(report)
                return (scenario.name, report)
            }
        }
        for task in tasks {
            let (name, report) = await task.value
            print(name)
            report.lines.forEach { print($0) }
            fflush(stdout)
            failed += report.failed
            passed += report.lines.count - report.failed
        }
    }
    print("\n\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}

NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in await runAll() }
NSApplication.shared.run()
