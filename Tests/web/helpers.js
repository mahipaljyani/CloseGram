// Helpers the checks in main.swift call inside the page.
(function () {
  var T = window.__t = {};
  T.sleep = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };
  T.frame = function () { return new Promise(function (r) { requestAnimationFrame(r); }); };
  T.until = async function (fn, ms) {
    var end = performance.now() + ms;
    while (performance.now() < end) { if (fn()) { return true; } await T.sleep(30); }
    return !!fn();
  };
  // Really on screen: laid out, visible, and taller than the 1px box a hidden post keeps.
  T.shown = function (sel) {
    var node = typeof sel === 'string' ? document.querySelector(sel) : sel;
    if (!node) { return false; }
    var r = node.getBoundingClientRect();
    return r.height > 1 && r.width > 1 && getComputedStyle(node).visibility !== 'hidden' && getComputedStyle(node).opacity !== '0';
  };
  function posts() {
    return Array.prototype.filter.call(document.querySelectorAll('article'), function (a) {
      var r = a.getBoundingClientRect();
      return T.shown(a) && r.bottom > 60 && r.top < innerHeight;
    });
  }
  T.postsOnScreen = function () { return posts().length; };
  function pick() {
    var mid = innerHeight / 2, best = null, dist = Infinity;
    posts().forEach(function (a) {
      var r = a.getBoundingClientRect();
      var d = r.top <= mid && r.bottom >= mid ? 0 : Math.min(Math.abs(r.top - mid), Math.abs(r.bottom - mid));
      if (d < dist) { dist = d; best = a; }
    });
    return best;
  }

  // Scrolls in steps and watches one post on screen, from before each step until things settle. If it
  // moves by anything other than the scroll itself, or collapses while in view, the page jumped.
  T.scroll = async function (steps, dy, wait) {
    var out = { steps: 0, jumps: 0, biggest: 0, blank: 0, y: 0 };
    function jump(px) { out.jumps++; out.biggest = Math.max(out.biggest, Math.round(Math.abs(px))); }
    for (var i = 0; i < steps; i++) {
      var anchor = pick();
      window.scrollBy(0, dy);
      var was = anchor && anchor.getBoundingClientRect(), y = scrollY, end = performance.now() + wait;
      out.steps++;
      while (performance.now() < end) {
        await T.frame();
        if (!anchor || !anchor.isConnected) {
          // No post to follow: being thrown back up is still a jump.
          if (dy > 0 && scrollY < y - 3) { jump(y - scrollY); }
          anchor = pick(); was = anchor && anchor.getBoundingClientRect(); y = scrollY;
          continue;
        }
        var now = anchor.getBoundingClientRect();
        if (now.height <= 1 && was.height > 1) { jump(was.height); anchor = pick(); was = anchor && anchor.getBoundingClientRect(); y = scrollY; continue; }
        if (Math.abs(now.top - was.top) > 3) { jump(now.top - was.top); }
        was = now;
        y = scrollY;
      }
      if (!posts().length) { out.blank++; }
      if (dy < 0 && scrollY <= 0) { break; }
    }
    out.y = Math.round(scrollY);
    return out;
  };
})();
