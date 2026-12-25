import Foundation

/// The JavaScript that runs inside instagram.com at document start.
/// It does all the in-page work: hiding Reels, Explore, suggested posts, likes, stories, promos and
/// "use the app" prompts, the following-only and messages-only route guards, the feed stop, and the
/// link between Instagram's pages and the app's own tab bar.
/// Instagram's class names are obfuscated, so nearly everything matches on URLs, structure and visible text.
///
/// Two rules keep scrolling smooth. Both were measured on the live site:
/// - Never `display:none` a feed post. Instagram's feed only keeps nearby posts in the page and measures
///   them; a post with no box reports position 0,0, and the feed gets stuck showing blank space.
///   Hidden posts keep a 1px box instead.
/// - Hide in the MutationObserver callback itself, which runs before the screen is drawn. Hiding later
///   makes the page jump when the post is above what you are looking at.
enum InjectedScript {
    static func source(_ config: ScriptConfig) -> String {
        let json = (try? JSONEncoder().encode(config)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return "window.__qgCfg = \(json);\n" + body
    }

    private static let body = #"""
    (function () {
      if (window.__qgInstalled) { return; }
      // Login with Facebook and Accounts Centre are other sites with their own paths. Leave them alone.
      if (location.hostname !== 'www.instagram.com') { return; }
      window.__qgInstalled = true;
      var cfg = window.__qgCfg || {};

      function post(msg) { try { window.webkit.messageHandlers.qg.postMessage(msg); } catch (e) {} }
      function log() { post({ type: 'log', text: Array.prototype.join.call(arguments, ' ') }); }
      // Counts for the on-device stats screen. Nothing leaves the phone.
      function stat(kind) { post({ type: 'stat', kind: kind }); }

      // Instagram remembers dismissed "use the app" banners and "add to Home Screen" prompts here.
      // Marking them dismissed up front means they are never shown.
      try {
        ['ig_uta_b', 'ig_aib_du', 'ig_a2hs_dismiss'].forEach(function (key) { localStorage.setItem(key, 'true'); });
      } catch (e) {}

      // ---- 1. Static CSS -------------------------------------------------
      var css = [];
      if (cfg.blockReels) {
        css.push('a[href="/reels/"]{display:none!important}');
        // One reel at a time: section 2 marks the list (one) and the video in it that you opened (only).
        css.push('[data-qg-one]{overflow:hidden!important;overscroll-behavior:none!important}' +
                 '[data-qg-only]~*,[data-qg-one] :has(~[data-qg-only]){visibility:hidden!important;pointer-events:none!important}' +
                 '[data-qg-one] [aria-label="Navigate to next Reel"],[data-qg-one] [aria-label="Navigate to previous Reel"]{display:none!important}');
      }
      if (cfg.messagesOnly) {
        css.push('a[href="/"],a[href="/explore/"],a[href="/reels/"]{display:none!important}');
      }
      if (cfg.hideLikes) {
        css.push('a[href$="/liked_by/"]{display:none!important}');
      }
      if (cfg.grayscale) {
        css.push('html{filter:grayscale(1)!important}');
      }
      css.push('[data-qg-hidden="1"]{display:none!important}');
      // Browsers that hold the scroll position themselves get it wrong here: they react to the full height
      // a post has for a moment before it is hidden, and move the feed back by one post, over and over.
      css.push('html[data-qg-route="home"]{overflow-anchor:none!important}');
      // Instagram pins its header to the screen. iOS can lose track of a pinned bar while the page's height
      // changes, as it does when posts load, and leave it in the middle of the feed. On Home it stays at the
      // top of the page instead, and scrolls away with it.
      css.push('html[data-qg-route="home"] body>* header:not(article header){position:absolute!important}');
      css.push('article[data-qg-post="hidden"]{display:block!important;height:0!important;min-height:0!important;' +
               'margin:0!important;padding:0!important;border:0!important;overflow:hidden!important;visibility:hidden!important}' +
               'article[data-qg-post="hidden"][data-qg-past]{height:1px!important}' +
               'article[data-qg-post="hidden"]>*{display:none!important}');
      // The Explore grid is clipped to the space below the search bar, so the page has nothing to scroll
      // and Instagram stops fetching pages nobody can see. The box still fills that space, because
      // otherwise the search bar slides to the middle of the screen.
      css.push('[data-qg-grid="1"]{flex:1 1 auto!important;height:1px!important;min-height:0!important;overflow:hidden!important;visibility:hidden!important}');
      // Instagram's in-page promotions ("Edit your videos on a bigger screen"). Login and security
      // screens are built from the same parts but never use this wrapper.
      css.push('div._a9_9:has(> div._a9_b){display:none!important}');
      css.push('.qg-stop{padding:56px 24px 72px;text-align:center;font:15px/1.4 -apple-system,system-ui,sans-serif;color:inherit}' +
               '.qg-stop b{display:block;font-size:20px;margin-bottom:6px}' +
               '.qg-stop span{opacity:.6}' +
               '.qg-stop button{display:block;margin:20px auto 0;padding:11px 22px;border:0;border-radius:22px;' +
               'font:600 15px -apple-system,system-ui,sans-serif;color:inherit;background:rgba(128,128,128,.25)}');
      // Shown when everything loaded so far is hidden, instead of an empty screen.
      css.push('html[data-qg-waiting] body::after{position:fixed;left:32px;right:32px;top:45%;text-align:center;opacity:.6;' +
               'font:15px/1.4 -apple-system,system-ui,sans-serif;pointer-events:none}' +
               'html[data-qg-waiting="looking"] body::after{content:"Looking for posts from people you follow…"}' +
               'html[data-qg-waiting="done"] body::after{content:"Nothing new from people you follow right now. Scroll to look further."}');
      css.push('html[data-qg-search="empty"] body::after{content:"Search for people.\\A The Explore grid is hidden.";white-space:pre-line;' +
               'position:fixed;left:32px;right:32px;top:40%;text-align:center;opacity:.6;font:15px/1.5 -apple-system,system-ui,sans-serif;pointer-events:none}');
      // Make the website feel like an app: no long-press callout, no text selection outside fields,
      // no double-tap zoom, and anything you press dims at once.
      css.push('*{-webkit-tap-highlight-color:transparent!important;-webkit-touch-callout:none!important}');
      css.push('body{-webkit-user-select:none;user-select:none;touch-action:manipulation}');
      css.push('input,textarea,[contenteditable="true"],[contenteditable="true"] *{-webkit-user-select:text!important;user-select:text!important}');
      css.push('a:active,button:active,[role="button"]:active,[role="link"]:active{opacity:.6}');
      // iOS only applies :active when the page listens for touches.
      document.addEventListener('touchstart', function () {}, { passive: true });

      function addStyle() {
        if (document.getElementById('qg-style')) { return; }
        var style = document.createElement('style');
        style.id = 'qg-style';
        style.textContent = css.join('\n');
        (document.head || document.documentElement).appendChild(style);
      }

      // Lock the zoom level. Instagram sets its own viewport tag, so this also runs when one is added.
      var VIEWPORT = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
      function lockViewport() {
        var meta = document.querySelector('meta[name="viewport"]');
        if (!meta) {
          if (!document.head) { return; }
          meta = document.createElement('meta');
          meta.name = 'viewport';
          document.head.appendChild(meta);
        }
        if (meta.content !== VIEWPORT) { meta.content = VIEWPORT; }
      }
      addStyle();
      document.addEventListener('DOMContentLoaded', function () { addStyle(); lockViewport(); });

      // ---- 2. Tabs and routes (Instagram is a single-page app) --------------
      // The app shows one web view per tab. cfg.tab says which one this page is.
      var tabbed = !!(cfg.nativeNav && cfg.tab);
      var me = null;   // your own profile path, "/name/"
      try {
        // On the login page nobody is signed in, and the next account may be a different one.
        if (/^\/accounts\/login/.test(location.pathname)) { localStorage.removeItem('qgMe'); }
        me = localStorage.getItem('qgMe');
      } catch (e) {}

      function slashed(path) { return path.charAt(path.length - 1) === '/' ? path : path + '/'; }
      function rootPath(tab) {
        return { home: '/', search: '/explore/', reels: '/reels/', messages: '/direct/inbox/', profile: me }[tab] || null;
      }
      function tabFor(path) {
        path = slashed(path);
        if (path === '/') { return 'home'; }
        if (path === '/explore/') { return 'search'; }
        if (path === '/reels/') { return cfg.blockReels ? null : 'reels'; }
        if (path === '/direct/inbox/') { return 'messages'; }
        return me && path === me ? 'profile' : null;
      }

      // Runs `action` unless it already ran in the last few seconds, so two redirects can't chase each other.
      function onceInAWhile(key, action) {
        var last = 0;
        try { last = +sessionStorage.getItem(key) || 0; } catch (e) {}
        if (Date.now() - last <= 5000) { return false; }
        try { sessionStorage.setItem(key, String(Date.now())); } catch (e) {}
        action();
        return true;
      }

      // Paths allowed in messages-only mode: the inbox and threads, a post or reel someone
      // sent you, and the login and account pages.
      var MESSAGES_OK = /^\/(direct|accounts|challenge|two_factor|auth_platform|p|reel)(\/|$)/;
      var route = 'other';
      var lastPath = null;

      // -- One reel at a time, while Block Reels is on. A reel someone sent you opens in Instagram's endless
      //    viewer: a tall list of videos you swipe through. /reel/<id>/ leads there too now, so no address
      //    gives a reel on its own except /p/<id>/, the plain post page. The viewer stays, held on the video
      //    you opened, because loading another page is slow. If it can't be held, /p/<id>/ opens instead.
      var REEL_PATH = /^\/(?:[^\/]+\/)?reels?\/(?!audio\/)([^\/]+)(?:\/|$)/;
      var openReel = null;    // the reel you opened, from the address
      var viewer = null;      // { box: the scrolling list, slide: the one video shown, told: counted for the stats }
      var tappedReel = { code: null, at: 0 };
      var viewerTimer = null;
      function reelCode(path) { var m = path.match(REEL_PATH); return m ? m[1] : null; }

      // Called on every address change. True when the viewer moved on by itself and was sent back.
      function keepReel(path, how) {
        var code = reelCode(path);
        var tapped = code && code === tappedReel.code && Date.now() - tappedReel.at < 5000;
        if (code && openReel && code !== openReel && viewer && how !== 'pop' && how !== 'load' && !tapped) {
          blockedSwipe();
          holdReel();
          var want = openReel;
          setTimeout(function () {
            var now = reelCode(location.pathname);
            if (openReel === want && now && now !== want) { location.replace('/p/' + want + '/'); }
          }, 1500);
          return true;
        }
        if (code !== openReel) { releaseReel(); openReel = code; }
        if (code) { lookForViewer(); }
        return false;
      }

      function blockedSwipe() {
        if (viewer && !viewer.told) { viewer.told = true; stat('reelsTab'); }
      }

      function scrollsDown(el) {
        return el.scrollHeight > el.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(el).overflowY);
      }

      // The list around a large video. Snapping from one video to the next is what makes it a reels viewer,
      // also when it opens over a chat and the address stays the same. Stories and carousels move sideways.
      function findViewer() {
        var videos = document.querySelectorAll('video');
        var best = null;
        for (var i = 0; i < videos.length; i++) {
          var rect = videos[i].getBoundingClientRect();
          if (rect.height < window.innerHeight * 0.4) { continue; }
          var snap = null;
          for (var el = videos[i].parentElement; el; el = el.parentElement) {
            var isPage = el === document.scrollingElement || el === document.body;
            if (!snap && !isPage && getComputedStyle(el).scrollSnapAlign !== 'none') { snap = el; }
            var snaps = /^(y|block|both)/.test(getComputedStyle(el).scrollSnapType);
            var several = openReel && el.querySelectorAll('video').length > 1 && el.scrollHeight > el.clientHeight * 1.2;
            if (!(isPage ? openReel && (snaps || several) : snaps || (several && scrollsDown(el)))) { continue; }
            var middle = Math.abs((rect.top + rect.bottom - window.innerHeight) / 2);
            if (!best || middle < best.middle) {
              best = { box: isPage ? document.scrollingElement : el, slide: snap || slideOf(videos[i], el), middle: middle };
            }
            break;
          }
        }
        if (best) {
          // Up to the level where the other videos are its neighbours.
          while (best.slide.parentElement !== best.box && best.slide.parentElement.children.length === 1) { best.slide = best.slide.parentElement; }
        }
        return best;
      }

      function slideOf(video, box) {
        var el = video;
        while (el.parentElement !== box && el.parentElement.querySelectorAll('video').length === 1 &&
               el.parentElement.offsetHeight <= window.innerHeight * 1.25) { el = el.parentElement; }
        return el;
      }

      function lookForViewer() {
        if (viewer) {
          if (viewer.slide.isConnected && viewer.box.isConnected) { return; }
          dropViewer(); // closed, or redrawn
        }
        var found = findViewer();
        if (!found) { return; }
        viewer = { box: found.box, slide: found.slide, told: false };
        viewer.box.setAttribute('data-qg-one', '1');
        viewer.slide.setAttribute('data-qg-only', '1');
        document.querySelectorAll('video').forEach(function (v) {
          if (!viewer.slide.contains(v) && viewer.box.contains(v) && !v.paused) { v.pause(); }
        });
        holdReel();
        if (!openReel) { startWithSound('over the chat ' + Date.now(), 'push'); }
        ['touchstart', 'touchmove', 'touchend', 'touchcancel', 'wheel'].forEach(function (type) {
          window.addEventListener(type, holdDrag, { capture: true, passive: false });
        });
        window.addEventListener('keydown', holdKeys, true);
        window.addEventListener('scroll', holdReel, true);
        window.addEventListener('play', holdPlay, true);
      }

      function dropViewer() {
        if (!viewer) { return; }
        viewer.box.removeAttribute('data-qg-one');
        viewer.slide.removeAttribute('data-qg-only');
        viewer = null;
        ['touchstart', 'touchmove', 'touchend', 'touchcancel', 'wheel'].forEach(function (type) {
          window.removeEventListener(type, holdDrag, true);
        });
        window.removeEventListener('keydown', holdKeys, true);
        window.removeEventListener('scroll', holdReel, true);
        window.removeEventListener('play', holdPlay, true);
      }
      function releaseReel() { dropViewer(); openReel = null; }

      // Puts the opened video back whenever something scrolled it away.
      function holdReel() {
        if (!viewer || !viewer.slide.isConnected) { return; }
        var box = viewer.box === document.scrollingElement ? 0 : viewer.box.getBoundingClientRect().top;
        if (Math.abs(viewer.slide.getBoundingClientRect().top - box) < 48) { return; }
        viewer.slide.scrollIntoView({ block: /center/.test(getComputedStyle(viewer.slide).scrollSnapAlign) ? 'center' : 'start', behavior: 'instant' });
      }

      // Comments, share sheets and anything else that scrolls by itself keep working.
      function mayDrag(target) {
        if (!target || target.nodeType !== 1 || !viewer.box.contains(target)) { return true; }
        for (var el = target; el && el !== viewer.box; el = el.parentElement) {
          if (scrollsDown(el)) { return true; }
          if (el.getAttribute('role') === 'dialog' && !el.contains(viewer.slide)) { return true; }
        }
        return false;
      }

      var drag = null;
      function holdDrag(event) {
        if (!viewer) { return; }
        if (event.type === 'wheel') {
          if (Math.abs(event.deltaY) <= Math.abs(event.deltaX) || mayDrag(event.target)) { return; }
        } else {
          var touch = event.changedTouches[0];
          if (event.type === 'touchstart') {
            drag = event.touches.length === 1 ? { x: touch.clientX, y: touch.clientY, held: null } : null;
            return;
          }
          if (!drag) { return; }
          if (event.type === 'touchmove' && drag.held === null) {
            var dx = Math.abs(touch.clientX - drag.x), dy = Math.abs(touch.clientY - drag.y);
            if (dx < 4 && dy < 4) { return; }
            drag.held = dy > dx && !mayDrag(event.target);
          }
          if (!drag.held) { return; } // a tap or a sideways swipe
        }
        if (event.cancelable) { event.preventDefault(); }
        event.stopImmediatePropagation();
        blockedSwipe();
      }

      function holdKeys(event) {
        var at = event.target;
        if (!/^(ArrowDown|ArrowUp|PageDown|PageUp|Home|End| )$/.test(event.key) || !at.closest ||
            at.closest('input,textarea,[contenteditable="true"]') || (event.key === ' ' && at.closest('button,[role="button"]')) ||
            (at !== document.body && mayDrag(at))) { return; }
        event.preventDefault();
        event.stopImmediatePropagation();
        blockedSwipe();
      }

      function holdPlay(event) {
        if (viewer && viewer.box.contains(event.target) && !viewer.slide.contains(event.target)) { event.target.pause(); }
      }

      if (cfg.blockReels) {
        window.addEventListener('click', function (event) {
          var link = event.isTrusted && event.target.closest && event.target.closest('a[href]');
          var code = link && reelCode(link.pathname || '');
          if (code) { tappedReel = { code: code, at: Date.now() }; }
        }, true);
        // The viewer is drawn after the address changes, and over a chat the address may not change at all.
        new MutationObserver(function (changes) {
          if (location.pathname === '/' || (viewer && viewer.slide.isConnected && viewer.box.isConnected)) { return; }
          var hasVideo = viewer || changes.some(function (change) {
            return Array.prototype.some.call(change.addedNodes, function (n) {
              return n.nodeType === 1 && (n.tagName === 'VIDEO' || n.getElementsByTagName('video').length > 0);
            });
          });
          if (hasVideo) { lookForViewer(); }
          if (openReel && !viewer && !viewerTimer) {
            // Not laid out yet, perhaps. Look again a few times.
            var tries = 0;
            viewerTimer = setInterval(function () {
              if (openReel) { lookForViewer(); }
              if (viewer || !openReel || ++tries >= 20) { clearInterval(viewerTimer); viewerTimer = null; }
            }, 250);
          }
        }).observe(document, { childList: true, subtree: true });
      }

      // -- Sound. The website starts every video muted. A reel or video post you opened starts with sound on,
      //    by pressing Instagram's own speaker button once, so its icon stays right. If you mute it, it stays
      //    muted. Videos in the feed are not touched.
      var soundFor = null;
      var soundTimer = null;
      function openedPost(path) {
        var m = path.match(/^\/(?:[^\/]+\/)?(?:p|reels?)\/(?!audio\/)([^\/]+)(?:\/|$)/);
        return m ? m[1] : null;
      }
      function openedVideo() {
        var videos = (viewer ? viewer.slide : document).querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
          var rect = videos[i].getBoundingClientRect();
          if (rect.height > window.innerHeight * 0.25 && rect.top < window.innerHeight && rect.bottom > 0) { return videos[i]; }
        }
        return null;
      }
      function mutedIcon(video) {
        for (var el = video.parentElement; el && el.querySelectorAll('video').length === 1; el = el.parentElement) {
          var icon = el.querySelector('svg[aria-label="Audio is muted"]');
          if (icon) { return icon; }
        }
        return null;
      }
      function startWithSound(code, how) {
        if (code === soundFor) { return; }
        var swiped = code && soundFor && how === 'replace'; // on to the next reel, with Block Reels off: keep the sound as it is
        soundFor = code;
        if (swiped) { return; }
        clearInterval(soundTimer);
        if (!code) { return; }
        var tries = 0;
        soundTimer = setInterval(function () {
          var video = visible && openedVideo();
          var icon = video && mutedIcon(video);
          if (icon) { icon.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })); }
          else if (video && video.muted && tries > 20) { video.muted = false; } // no speaker button found
          else if (++tries < 24 && !(video && !video.muted && tries > 8)) { return; }
          clearInterval(soundTimer);
        }, 250);
      }

      // how: 'load', 'push', 'replace' or 'pop'
      function onRoute(how) {
        var path = location.pathname;
        var isNewPath = path !== lastPath;

        if (cfg.blockReels && keepReel(path, how)) { return; }
        if (cfg.messagesOnly && !MESSAGES_OK.test(path) && !reelCode(path)) {
          stat('messagesOnly');
          location.replace('/direct/inbox/');
          return;
        }
        if (cfg.blockReels) {
          if (/^\/reels\/?$/.test(path)) {
            stat('reelsTab');
            if (how === 'push') { setTimeout(function () { history.back(); }, 0); } else { location.replace(rootPath(cfg.tab) || '/'); }
            return;
          }
        }
        // Another tab's home screen: show that tab and leave this page where it was.
        var owner = tabbed ? tabFor(path) : null;
        if (owner && owner !== cfg.tab && !cfg.messagesOnly) {
          if (how === 'push') {
            post({ type: 'openTab', tab: owner, path: path });
            setTimeout(function () { history.back(); }, 0);
            return;
          }
          // After login Instagram opens the feed in every tab; go to the page this tab is for.
          if (how === 'load' && rootPath(cfg.tab) &&
              onceInAWhile('qgTabRedirect', function () { location.replace(rootPath(cfg.tab)); })) { return; }
        }

        startWithSound(openedPost(path), how);
        if (isNewPath) { releaseHeight(); }
        lastPath = path;
        route = path === '/' ? 'home' : /^\/explore\/?(search\/?)?$/.test(path) ? 'explore' : 'other';
        if (document.documentElement) { document.documentElement.setAttribute('data-qg-route', route); }
        if (isNewPath) {
          post({ type: 'route', path: path });
          if (cfg.blockExplore && /^\/explore\/?$/.test(path)) { stat('explore'); }
        }
        if (cfg.followingOnly && path === '/' && !/[?&]variant=following/.test(location.search)) {
          // Guarded against a loop if Instagram ever strips the parameter again.
          if (onceInAWhile('qgFollowRedirect', function () { location.replace('/?variant=following'); })) { return; }
          log('following-only: redirect skipped, Instagram dropped the parameter again');
        }
        document.documentElement.removeAttribute('data-qg-waiting');
        document.documentElement.removeAttribute('data-qg-search');
        addStyle();
        lockViewport();
        if (document.body) { sweep(); }
      }

      [['pushState', 'push'], ['replaceState', 'replace']].forEach(function (pair) {
        var original = history[pair[0]];
        history[pair[0]] = function () {
          var result = original.apply(this, arguments);
          onRoute(pair[1]);
          return result;
        };
      });
      window.addEventListener('popstate', function () { onRoute('pop'); });

      // A tap on a link to another tab's home screen switches tabs before Instagram starts loading it.
      // Only real taps: __cg.go below clicks these links on purpose.
      document.addEventListener('click', function (event) {
        if (!event.isTrusted || !event.target.closest) { return; }
        var link = event.target.closest('a[href^="/"]');
        if (!link) { return; }
        var path = slashed(link.getAttribute('href').split(/[?#]/)[0]);
        var blocked = cfg.blockReels && path === '/reels/';
        var owner = tabbed && !cfg.messagesOnly ? tabFor(path) : null;
        if (!blocked && (!owner || owner === cfg.tab)) { return; }
        event.preventDefault();
        event.stopImmediatePropagation();
        if (blocked) { stat('reelsTab'); } else { post({ type: 'openTab', tab: owner, path: path }); }
      }, true);

      // -- Instagram's own bottom bar. The app has its own, so this one is hidden but stays in the page:
      //    it holds the unread count and your profile link.
      var nav = null;
      var NOT_A_PROFILE = /^\/(explore|reels|direct|accounts|notifications|p|reel|stories|create|your_activity|professional_dashboard)\//;
      function isProfilePath(path) { return /^\/[A-Za-z0-9._]+\/$/.test(path) && !NOT_A_PROFILE.test(path); }

      function findNav() {
        if (nav && nav.isConnected) { return; }
        nav = null;
        var links = document.querySelectorAll('a[href="/explore/"]');
        for (var i = 0; i < links.length && !nav; i++) {
          var el = links[i].parentElement;
          while (el && el !== document.body &&
                 !(el.querySelector('a[href="/"]') && el.querySelector('a[href="/direct/inbox/"], a[href="/reels/"]'))) {
            el = el.parentElement;
          }
          if (!el || el === document.body || el.querySelector('main, article')) { continue; }
          nav = el;
          for (var up = el, n = 0; up && up !== document.body && n < 6 && !up.querySelector('main, article'); up = up.parentElement, n++) {
            if (isPinned(up)) { nav = up; break; }
          }
        }
        if (!nav) { return; }
        if (cfg.nativeNav) { nav.setAttribute('data-qg-hidden', '1'); }
        if (cfg.blockReels) {
          nav.querySelectorAll('a[href="/reels/"]').forEach(function (a) {
            collapseToWrapper(a).setAttribute('data-qg-hidden', '1'); // leaves no gap between the other icons
          });
        }
        readNav();
        new MutationObserver(readNav).observe(nav, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['aria-label', 'href'] });
      }

      var sentUnread = null;
      var sentProfile = null;
      function readNav() {
        if (!nav) { return; }
        var inbox = nav.querySelector('a[href="/direct/inbox/"]') || document.querySelector('a[href="/direct/inbox/"]');
        if (inbox) {
          // The label has the exact number ("13 new notifications"); the bubble may only say "9+".
          var label = inbox.querySelector('[aria-label*="notification"]');
          var digits = ((label && label.getAttribute('aria-label')) || '').match(/\d+/);
          if (!digits) {
            var bubble = Array.prototype.filter.call(inbox.querySelectorAll('span'), function (s) { return /^\d+\+?$/.test(s.textContent.trim()); })[0];
            digits = bubble && bubble.textContent.match(/\d+/);
          }
          var unread = digits ? +digits[0] : 0;
          if (unread !== sentUnread) { sentUnread = unread; post({ type: 'badge', messages: unread }); }
        }
        var links = nav.querySelectorAll('a[href]');
        for (var i = links.length - 1; i >= 0; i--) {
          var path = links[i].getAttribute('href');
          if (isProfilePath(path)) {
            if (path !== sentProfile) {
              sentProfile = me = path;
              try { localStorage.setItem('qgMe', path); } catch (e) {}
              post({ type: 'profile', path: path });
            }
            break;
          }
        }
      }

      // The round Messages button that floats over the page.
      function hideMessagesBubble() {
        document.querySelectorAll('svg[aria-label="Messages"]').forEach(function (icon) {
          if (icon.closest('a[href], [data-qg-hidden="1"]')) { return; }
          var box = pinnedBox(icon);
          // Only a box with nothing else in it, so a page header with a Messages icon is left alone.
          if (box && box.offsetHeight < 90 && box.querySelectorAll('svg[aria-label], input').length === 1) { box.setAttribute('data-qg-hidden', '1'); }
        });
      }

      // ---- 3. Feed helpers -------------------------------------------------
      function isPinned(el) {
        var position = getComputedStyle(el).position;
        return position === 'fixed' || position === 'sticky';
      }

      // The nearest fixed or sticky box around an element, unless that box holds the page itself.
      function pinnedBox(el) {
        for (; el && el !== document.body; el = el.parentElement) {
          if (el.getAttribute('role') === 'dialog' || el.querySelector('main, article, [role="dialog"]')) { return null; }
          if (isPinned(el)) { return el; }
        }
        return null;
      }

      function collapseToWrapper(el, stopAt) {
        // Climb while the parent holds nothing but this element, so no empty box is left behind.
        while (el.parentElement && el.parentElement !== stopAt && el.parentElement.children.length === 1) {
          el = el.parentElement;
        }
        return el;
      }

      function postId(article) {
        var link = article.querySelector('a[href*="/p/"], a[href*="/reel/"]');
        var m = link && (link.getAttribute('href') || '').match(/\/(?:p|reel)\/([^\/?#]+)/);
        return m ? m[1] : null;
      }

      // Ads have no post link, so they are recognised by their first link and pictures.
      function postKey(article) {
        var id = postId(article);
        if (id) { return id; }
        var link = article.querySelector('a[href]');
        var key = link ? (link.getAttribute('href') || '').split('?')[0] : '';
        var images = article.querySelectorAll('img');
        for (var i = 0; i < images.length && i < 2; i++) { key += '|' + (images[i].getAttribute('src') || '').split('?')[0]; }
        return key || null;
      }

      // -- Suggested posts and ads
      // Ads carry a small "Ad" or "Sponsored" label and link through Meta's ad redirect.
      // Posts from accounts you already follow have no Follow button in the header.
      var SUGGESTED = /Suggested for you|Suggested post/;
      var AD_LABEL = /^(Ad|Sponsored)$/;
      function isSuggested(article) {
        if (article.querySelector('a[href*="/ads/"], a[href*="a_mpk="], a[href*="enable_persistent_cta"]')) { return true; }
        // Reads text nodes only: innerText would make the browser lay out the whole page.
        var walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT);
        for (var node = walker.nextNode(); node; node = walker.nextNode()) {
          if (node.data.length > 60) { continue; }
          var text = node.data.trim();
          if (SUGGESTED.test(text)) { return true; }
          var parent = node.parentElement;
          if (AD_LABEL.test(text) && parent.children.length === 0 && /^(SPAN|DIV)$/.test(parent.tagName)) { return true; }
          if (text === 'Follow') {
            var button = parent.closest('button, [role="button"]');
            if (button && button.textContent.trim() === 'Follow') { return true; }
          }
        }
        return false;
      }

      // -- Reels inside the home feed: a post that links to itself as /reels/<id>/, or /reel/<id>/ in
      //    Instagram's older markup. Photos with music only link to /reels/audio/<id>/.
      var REEL_LINK = /\/reels?\/(?!audio\/)[^\/?#]+\/?(?:[?#]|$)/;
      function isFeedReel(article) {
        var links = article.querySelectorAll('a[href*="/reel/"], a[href*="/reels/"]');
        for (var i = 0; i < links.length; i++) {
          if (REEL_LINK.test(links[i].getAttribute('href') || '')) { return true; }
        }
        return false;
      }

      // -- Hiding posts. Instagram drops posts far off screen and builds them again when you scroll back,
      //    so what was hidden is remembered: it is hidden again at once, and counted once.
      var hiddenPosts = {};
      var hiddenCount = { suggested: 0, feedReel: 0 };
      var shownPosts = {};
      var shownCount = 0;

      // Instagram reserves 800px for a post it hasn't drawn yet. When that post turns out to be hidden the
      // page gets shorter, and at the bottom of the feed that would throw you back up. While you scroll, the
      // page is kept at least as tall as where you already are, so you stay in place until more posts load.
      // The height moves in steps of about 400px, so scrolling costs nothing.
      var heldHeight = 0;
      function holdHeight() {
        var bottom = window.scrollY + window.innerHeight;
        if (route !== 'home' || cutReason || bottom <= heldHeight || !document.body) { return; }
        heldHeight = Math.ceil(Math.min(bottom + 400, document.documentElement.scrollHeight));
        document.body.style.minHeight = heldHeight + 'px';
      }
      function releaseHeight() {
        if (heldHeight) { heldHeight = 0; document.body.style.minHeight = ''; }
      }

      // -- Loading ahead. Instagram asks for more posts when you are close to the end, which is too late when
      //    most of them get hidden: you would wait at a spinner for nearly every post. Its feed component has
      //    a function for "next page", and this calls it the way Instagram does when you scroll, only sooner:
      //    while less than about seven screens of posts you'll actually see are waiting below.
      var filtering = cfg.hideSuggested || cfg.hideFeedReels;
      var visible = true;            // false while the app shows another tab
      var SCREENS_AHEAD = 20;
      var pageLogged = true;
      var PAGES_ALONE = 20;          // pages loaded in a row without you touching the screen
      var pagesAlone = 0;
      var nudges = 0;
      var polls = 0;
      var lastPageAt = 0;
      var aheadTimer = null;

      function feedComponent() {
        var article = document.querySelector('article');
        var name = article && Object.keys(article).filter(function (key) { return key.indexOf('__reactFiber$') === 0; })[0];
        var fiber = name ? article[name] : null;
        for (var i = 0; fiber && i < 60; i++, fiber = fiber.return) {
          if (fiber.memoizedProps && typeof fiber.memoizedProps.onNextPage === 'function') { return fiber.memoizedProps; }
        }
        return null;
      }

      // Screens of posts still to come: the ones drawn below, plus the share of the undrawn ones that will
      // probably be shown, going by what this feed has been like so far.
      function screensAhead() {
        var below = 0;
        var articles = document.querySelectorAll('article:not([data-qg-post="hidden"])');
        for (var i = 0; i < articles.length; i++) {
          var box = articles[i].getBoundingClientRect();
          below += Math.max(0, box.bottom - Math.max(box.top, window.innerHeight));
        }
        var known = shownCount + hiddenCount.suggested + hiddenCount.feedReel;
        var share = known < 6 ? 0.3 : Math.max(0.05, shownCount / known);
        var first = document.querySelector('article');
        var undrawn = first ? (parseFloat(first.parentElement.style.paddingBottom) || 0) / 800 : 0;
        return (below + undrawn * share * 750) / window.innerHeight;
      }

      function showWaiting(gaveUp) {
        var articles = document.querySelectorAll('article:not([data-qg-post="hidden"])');
        var last = articles[articles.length - 1];
        var empty = route === 'home' && !cutReason && !!document.querySelector('article') &&
          !(last && last.getBoundingClientRect().bottom > 80);
        if (empty) { document.documentElement.setAttribute('data-qg-waiting', gaveUp ? 'done' : 'looking'); }
        else { document.documentElement.removeAttribute('data-qg-waiting'); }
        return last;
      }

      // Instagram draws three posts past the screen, and one more for each post it measures as 0 high. So
      // hidden posts below you are 0 high: three real posts are always drawn, with their pictures loading.
      // Once above you they go to 1px, or every post since the top would stay drawn and slow the page down.
      function markPassed() {
        var hidden = document.querySelectorAll('article[data-qg-post="hidden"]:not([data-qg-past])');
        for (var i = 0; i < hidden.length; i++) {
          if (hidden[i].getBoundingClientRect().top < -40) { hidden[i].setAttribute('data-qg-past', '1'); }
        }
      }

      function loadAhead(wait) {
        if (aheadTimer) { return; }
        aheadTimer = setTimeout(function () {
          aheadTimer = null;
          try {
            markPassed();
            var feed = route === 'home' ? feedComponent() : null;
            var last = showWaiting(feed ? !feed.hasNextPage || pagesAlone >= PAGES_ALONE : nudges >= 12);
            // Goes on while you are in another tab, so there is plenty here when you come back.
            if (route !== 'home' || cutReason || !document.querySelector('article')) { return; }
            if (!feed) { if (visible) { nudge(last); } return; }
            if (!feed.hasNextPage || pagesAlone >= PAGES_ALONE || polls > 80 || screensAhead() >= SCREENS_AHEAD) { return; }
            polls++;
            if (lastPageAt && !feed.isFetching && !pageLogged) {
              pageLogged = true;
              log('page in ' + (Date.now() - lastPageAt) + 'ms, ahead ' + screensAhead().toFixed(1) + ' screens, shown ' + shownCount + ' of ' +
                  (shownCount + hiddenCount.suggested + hiddenCount.feedReel));
            }
            if (!feed.isFetching && Date.now() - lastPageAt >= 150) {
              lastPageAt = Date.now();
              pageLogged = false;
              polls = 0;
              pagesAlone++;
              feed.onNextPage();
            }
            loadAhead(250);
          } catch (e) {}
        }, wait);
      }

      // For when the component can't be found. Instagram also loads when the page scrolls near its end, but
      // with a whole batch hidden there may be nothing left to scroll and it would wait forever. So while
      // less than a screen of posts is left, this tells it the page scrolled.
      function nudge(last) {
        if (!filtering) { return; }
        if (last && last.getBoundingClientRect().bottom > window.innerHeight * 2) { nudges = 0; return; }
        if (nudges >= 12) { return; }
        nudges++;
        window.dispatchEvent(new Event('scroll'));
        loadAhead(900);
      }

      function touched(event) {
        if (!event.isTrusted) { return; }
        nudges = pagesAlone = polls = 0;
        loadAhead(150);
      }
      window.addEventListener('scroll', touched, { passive: true });
      window.addEventListener('touchstart', touched, { passive: true });
      if (filtering) { window.addEventListener('scroll', holdHeight, { passive: true }); }

      // Once the feed has stopped and its card is on screen, Instagram isn't told about scrolling, or it
      // would load more posts nobody will see each time you reach the bottom.
      if (cfg.feedCap > 0 || cfg.stopAtSeen) {
        window.addEventListener('scroll', function (event) {
          var card = cutReason && route === 'home' && document.querySelector('.qg-stop');
          if (card && card.getBoundingClientRect().top < window.innerHeight * 2) { event.stopImmediatePropagation(); }
        }, { capture: true, passive: true });
      }

      function checkPost(article, isNew) {
        var key = postKey(article);
        if (article.getAttribute('data-qg-post') === 'hidden') {
          if (!key || hiddenPosts[key]) { return; }
          article.removeAttribute('data-qg-post'); // this element now shows a different post
        }
        var kind = key && hiddenPosts[key];
        if (!kind) {
          if (cfg.hideSuggested && isSuggested(article)) { kind = 'suggested'; }
          else if (cfg.hideFeedReels && isFeedReel(article)) { kind = 'feedReel'; }
          if (!kind) {
            if (key && !shownPosts[key]) { shownPosts[key] = true; shownCount++; }
            return;
          }
          // A label can arrive after the post was drawn. If the post already starts above the screen,
          // shrinking it would pull everything you are looking at, so it stays.
          if (!isNew && article.getBoundingClientRect().top < 0) { return; }
        }
        article.setAttribute('data-qg-post', 'hidden');
        if (key && hiddenPosts[key]) { return; }
        if (key) { hiddenPosts[key] = kind; }
        if (key && shownPosts[key]) { shownPosts[key] = false; shownCount--; }
        hiddenCount[kind]++;
        stat(kind);
      }

      // -- Likes and other counts. Instagram shows a bare number beside the heart, comment
      //    and repost buttons, and a "Liked by … and others" line that links to /liked_by/.
      var COUNT = /^[\d.,]+\s*[KkMm]?$/;
      var likesHidden = 0;
      function hideLikes(article) {
        if (article.getAttribute('data-qg-post') === 'hidden') { return; }
        var numbers = [];
        var walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT);
        for (var node = walker.nextNode(); node; node = walker.nextNode()) {
          var parent = node.parentElement;
          if (node.data.length < 12 && COUNT.test(node.data.trim()) && parent.children.length === 0 &&
              /^(SPAN|DIV)$/.test(parent.tagName) && !parent.hasAttribute('data-qg-hidden')) { numbers.push(parent); }
        }
        article.querySelectorAll('a[href$="/liked_by/"]').forEach(function (link) {
          // Climb to the whole "Liked by … and others" line, stopping before the button row.
          var line = link;
          while (line.parentElement && line.parentElement !== article &&
                 !line.parentElement.querySelector('svg') &&
                 (line.parentElement.textContent || '').length < 160) {
            line = line.parentElement;
          }
          if (!line.hasAttribute('data-qg-hidden')) { numbers.push(line); }
        });
        numbers.forEach(function (el) { el.setAttribute('data-qg-hidden', '1'); likesHidden++; });
      }

      // -- Seen posts, for "stop at posts I've already seen"
      function loadSeen() {
        try { return JSON.parse(localStorage.getItem('qgSeen') || '{}'); } catch (e) { return {}; }
      }
      var seenBefore = cfg.stopAtSeen ? loadSeen() : {};   // snapshot at page load: posts seen in earlier visits
      var seenNow = cfg.stopAtSeen ? loadSeen() : {};      // updated as you scroll
      var saveTimer = null;
      function saveSeen() {
        if (saveTimer) { return; }
        saveTimer = setTimeout(function () {
          saveTimer = null;
          var ids = Object.keys(seenNow).sort(function (a, b) { return seenNow[b] - seenNow[a]; }).slice(0, 3000);
          var trimmed = {};
          ids.forEach(function (id) { trimmed[id] = seenNow[id]; });
          seenNow = trimmed;
          try { localStorage.setItem('qgSeen', JSON.stringify(trimmed)); } catch (e) {}
        }, 1000);
      }
      var observed = new WeakSet();
      var seenObserver = cfg.stopAtSeen && ('IntersectionObserver' in window) ? new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
          if (!entry.isIntersecting || entry.intersectionRatio < 0.5) { return; }
          var id = postId(entry.target);
          if (id && !seenNow[id]) { seenNow[id] = Date.now(); saveSeen(); }
        });
      }, { threshold: [0.5] }) : null;

      // -- Feed stop. The rest of the feed is clipped at the first post past the stop, not removed:
      //    Instagram's "load more" marker ends up out of view, so it also stops loading.
      //    Posts allowed so far are remembered, because Instagram drops old ones from the page.
      var kept = {};
      var keptCount = 0;
      var stopAt = cfg.feedCap;   // grows each time you ask for more
      var showSeen = false;       // you asked to go on past posts you've seen
      var cutReason = null;
      var firstCut = null;
      var clipped = null;
      var feedResize = ('ResizeObserver' in window) ? new ResizeObserver(function () { clipFeed(); }) : null;

      function stopCard() {
        var card = document.querySelector('.qg-stop') || document.createElement('div');
        if (card.className) { return card; }
        card.className = 'qg-stop';
        var title = document.createElement('b');
        var text = document.createElement('span');
        var more = document.createElement('button');
        title.textContent = cutReason === 'seen' ? "You're caught up" : "That's " + stopAt + ' posts';
        text.textContent = cutReason === 'seen'
          ? "You've seen everything new since your last visit."
          : 'A good place to stop.';
        more.textContent = cutReason === 'seen' ? 'Show older posts' : 'Show ' + cfg.feedCap + ' more';
        more.addEventListener('click', goOn);
        card.appendChild(title);
        card.appendChild(text);
        card.appendChild(more);
        return card;
      }

      // Carries on from the same place. Refreshing would not help: Instagram sends the same posts again.
      function goOn() {
        if (cutReason === 'seen') { showSeen = true; }
        stopAt = keptCount + cfg.feedCap;
        cutReason = null;
        firstCut = null;
        if (feedResize) { feedResize.disconnect(); }
        if (clipped) { clipped.style.removeProperty('height'); clipped.style.removeProperty('overflow'); clipped = null; }
        var card = document.querySelector('.qg-stop');
        if (card) { card.remove(); }
        nudges = pagesAlone = polls = 0;
        sweep();
        loadAhead(0);
      }

      function limitFeed(articles) {
        firstCut = null;
        for (var i = 0; i < articles.length; i++) {
          var article = articles[i];
          if (article.getAttribute('data-qg-post') === 'hidden') { continue; }
          var id = postId(article);
          if (seenObserver && !observed.has(article)) { observed.add(article); seenObserver.observe(article); }
          if (!id || kept[id]) { continue; }
          if (!cutReason) {
            if (cfg.stopAtSeen && !showSeen && seenBefore[id]) { cutReason = 'seen'; }
            else if (cfg.feedCap > 0 && keptCount >= stopAt) { cutReason = 'cap'; }
            if (cutReason) { releaseHeight(); stat('feedStop'); log('feed: stopped,', cutReason, 'after', keptCount, 'posts'); }
          }
          if (cutReason) { firstCut = article; break; }
          kept[id] = true;
          keptCount++;
        }
        clipFeed();
      }

      function clipFeed() {
        if (!firstCut || !firstCut.isConnected) { return; }
        var list = firstCut.parentElement;
        if (!clipped || !clipped.contains(list)) {
          // The outermost box that starts where the posts start: it holds the posts and the loading
          // marker below them, but not the stories bar above.
          var top = list.getBoundingClientRect().top;
          clipped = list;
          while (clipped.parentElement && clipped.parentElement.tagName !== 'MAIN' &&
                 Math.abs(clipped.parentElement.getBoundingClientRect().top - top) < 1) {
            clipped = clipped.parentElement;
          }
          if (feedResize) { feedResize.disconnect(); feedResize.observe(list); }
        }
        // 6px less, because the ring around the next post's profile picture is drawn above the post itself.
        var height = Math.max(0, Math.round(firstCut.getBoundingClientRect().top - clipped.getBoundingClientRect().top) - 6) + 'px';
        if (clipped.style.height !== height) {
          clipped.style.setProperty('height', height, 'important');
          clipped.style.setProperty('overflow', 'hidden', 'important');
        }
        var card = stopCard();
        if (clipped.nextSibling !== card) { clipped.parentElement.insertBefore(card, clipped.nextSibling); }
      }

      // -- Stories bar. Each story is labelled "Story by <name>"; the bar is the sideways
      //    scrolling strip that holds them.
      var storiesBar = null;
      function hideStoriesBar() {
        if (storiesBar && storiesBar.isConnected) { return; }
        var story = document.querySelector('[aria-label^="Story by"]');
        if (!story) { return; }
        var el = story.parentElement;
        while (el && el !== document.body && el.scrollWidth <= el.clientWidth + 20) { el = el.parentElement; }
        if (!el || el === document.body) { return; }
        // Take the box around it too when that only adds the bar's arrows.
        while (el.parentElement && el.parentElement.tagName !== 'MAIN' && !el.parentElement.querySelector('article') &&
               el.parentElement.offsetHeight <= el.offsetHeight + 40) {
          el = el.parentElement;
        }
        storiesBar = el;
        storiesBar.setAttribute('data-qg-hidden', '1');
        log('stories: bar hidden');
      }

      // -- Explore grid, on /explore/ and on /explore/search/, where tapping the search box takes you.
      //    Only the box around the pictures is hidden. It is found by climbing from a picture and stopping
      //    before anything that belongs to search: on the phone the search bar can sit in the same part of
      //    the page, and is sometimes only a button with a magnifier instead of a text field.
      var SEARCH_PARTS = 'input, nav, header, [role="search"], svg[aria-label="Search"]';
      function listsPeople(el) {
        return Array.prototype.some.call(el.querySelectorAll('a[href]'), function (a) { return isProfilePath(a.getAttribute('href')); });
      }
      function gridBox() {
        var main = document.querySelector('main');
        var picture = main && main.querySelector('a[href*="/p/"], a[href*="/reel"]');
        if (!picture) { return null; }
        var box = picture;
        while (box.parentElement && box.parentElement !== main && !box.parentElement.querySelector(SEARCH_PARTS)) { box = box.parentElement; }
        // A list of people is search results, not the grid.
        return box === picture || listsPeople(box) ? null : box;
      }
      function hideExploreGrid() {
        var grid = route === 'explore' ? gridBox() : null;
        document.querySelectorAll('[data-qg-grid]').forEach(function (el) { if (el !== grid) { el.removeAttribute('data-qg-grid'); } });
        if (grid && !grid.hasAttribute('data-qg-grid')) { grid.setAttribute('data-qg-grid', '1'); }
        // With no recent searches on screen, say why the page is empty.
        var main = document.querySelector('main');
        var note = route === 'explore' && /^\/explore\/?$/.test(location.pathname) && main && !listsPeople(main);
        if (!!note !== document.documentElement.hasAttribute('data-qg-search')) {
          if (note) { document.documentElement.setAttribute('data-qg-search', 'empty'); }
          else { document.documentElement.removeAttribute('data-qg-search'); }
        }
        openRecents();
      }

      // Opens Instagram's own recent searches once each time the Search tab is shown. The search box is told
      // it was focused, without really focusing it, so the keyboard stays down until you tap.
      var recentsOpened = false;
      function openRecents() {
        if (recentsOpened || !visible || !cfg.blockExplore || !/^\/explore\/?$/.test(location.pathname)) { return; }
        var input = document.querySelector('main input, header input, nav input');
        if (!input) { return; }
        recentsOpened = true;
        setTimeout(function () {
          if (input.isConnected && !input.value) { input.dispatchEvent(new FocusEvent('focusin', { bubbles: true })); }
        }, 300); // after Instagram has attached its handlers
      }

      // -- "Use the app" prompts that the dismissed flags above don't cover. The wording is Instagram's own.
      var APP_PROMPT = /^(Use the app|Go to the App|Switch to the App|Open Instagram|Open app|Get app|Get the app|Get the Instagram app|Open Instagram app|Download on the App Store)$/i;
      var STORE_LINK = 'a[href*="apps.apple.com"], a[href*="itunes.apple.com"], a[href^="instagram://"]';
      function hideAppPrompts(root) {
        root.querySelectorAll('button, a, [role="button"]').forEach(function (el) {
          var text = el.textContent;
          if (!(text.length < 40 && APP_PROMPT.test(text.trim())) && !APP_PROMPT.test(el.getAttribute('aria-label') || '') &&
              !el.matches(STORE_LINK)) { return; }
          if (el.closest('article')) { return; }
          var box = pinnedBox(el);
          if (box && box !== nav) {
            // Inside a header or the search bar, only the prompt itself goes.
            var shared = box.querySelector('input, header, a[href="/direct/inbox/"]') || box.closest('header');
            (shared ? el : box).setAttribute('data-qg-hidden', '1');
            log('app prompt hidden');
          }
        });
      }

      // ---- 4. Watching the page ----------------------------------------------
      // Only the posts that changed are looked at, in the same step as the change.
      function handlePosts(changed, added) {
        changed.forEach(function (article) {
          if (route === 'home') { checkPost(article, added.has(article)); }
          if (cfg.hideLikes) { hideLikes(article); }
        });
        if (route === 'home' && changed.size && (cfg.feedCap > 0 || cfg.stopAtSeen)) {
          limitFeed(document.querySelectorAll('article'));
        }
        if (route === 'home' && changed.size) { loadAhead(100); }
      }

      function handlePage() {
        findNav();
        if (route === 'home' && cfg.hideStories) { hideStoriesBar(); }
        if (cfg.blockExplore && (route === 'explore' || document.querySelector('[data-qg-grid]'))) { hideExploreGrid(); }
      }

      // Everything on the page, after a route change.
      function sweep() {
        var all = new Set(document.querySelectorAll('article'));
        handlePosts(all, new Set());
        handlePage();
        laterCheck();
      }

      new MutationObserver(function (records) {
        var changed = new Set();
        var added = new Set();
        var outside = false;
        for (var i = 0; i < records.length; i++) {
          var target = records[i].target;
          var article = target.closest ? target.closest('article') : null;
          if (article) { changed.add(article); continue; }
          if (records[i].addedNodes.length) { outside = true; }
          for (var j = 0; j < records[i].addedNodes.length; j++) {
            var node = records[i].addedNodes[j];
            if (node.nodeType !== 1) { continue; }
            if (node.tagName === 'ARTICLE') { changed.add(node); added.add(node); continue; }
            if (node.tagName === 'META') { lockViewport(); continue; }
            if (!node.firstElementChild) { continue; }
            node.querySelectorAll('article').forEach(function (a) { changed.add(a); added.add(a); });
            hideAppPrompts(node);
          }
        }
        if (changed.size) { handlePosts(changed, added); }
        if (outside) { handlePage(); laterCheck(); }
      }).observe(document.documentElement || document, { childList: true, subtree: true });

      var laterTimer = null;
      function laterCheck() {
        if (!cfg.nativeNav || laterTimer) { return; }
        laterTimer = setTimeout(function () { laterTimer = null; hideMessagesBubble(); }, 300);
      }

      onRoute('load');

      // ---- 5. What the app can ask for ------------------------------------------
      // While this tab is hidden its videos stay paused; the ones that were playing resume when it returns.
      var resume = [];
      document.addEventListener('play', function (event) { if (!visible) { event.target.pause(); } }, true);

      window.__cg = {
        // Moves inside the page by clicking a link that is already there, which is much faster than a load.
        go: function (path) {
          try {
            var links = document.querySelectorAll('a[href^="/"]');
            for (var i = 0; i < links.length; i++) {
              if (links[i].getAttribute('href') === path && links[i].target !== '_blank') { links[i].click(); return true; }
            }
          } catch (e) {}
          return false;
        },
        // For a tap on Search while you are already there.
        openRecents: function () {
          try { recentsOpened = false; openRecents(); } catch (e) {}
        },
        setVisible: function (now) {
          try {
            if (!!now === visible) { return; }
            visible = !!now;
            if (visible) {
              resume.forEach(function (video) { if (video.isConnected) { var p = video.play(); if (p) { p.catch(function () {}); } } });
              resume = [];
              loadAhead(150);
              recentsOpened = false;
              if (cfg.blockExplore && route === 'explore') { hideExploreGrid(); }
            } else {
              resume = Array.prototype.filter.call(document.querySelectorAll('video'), function (video) { return !video.paused; });
              resume.forEach(function (video) { video.pause(); });
            }
          } catch (e) {}
        }
      };

      // A short report for debugging, sent a few seconds after each page load.
      setTimeout(function () {
        log('report tab=' + (cfg.tab || '-'), 'path=' + location.pathname,
            'articles=' + document.querySelectorAll('article').length,
            'suggestedHidden=' + hiddenCount.suggested,
            'feedReelsHidden=' + hiddenCount.feedReel,
            'likesHidden=' + likesHidden,
            'kept=' + keptCount, 'cut=' + (cutReason || 'none'),
            'nav=' + (nav ? 'found' : 'not found'),
            'stories=' + (storiesBar ? 'hidden' : 'shown'));
      }, 6000);
    })();
    """#
}
