/*
 * Insta rule engine, injected into every instagram.com page.
 *
 * This file holds no selectors: they all live in rules.json (built-in rules)
 * and in the user's custom rules. Flutter runs this file after every page
 * load, then calls:
 *
 *   window.__insta.init(config, baseCss)
 *
 * config = {
 *   rules: [{ id, onlyOn?, hide: [strategy, ...] }],  // enabled rules only
 *   blockPatterns: ["^/reels/", ...],                   // regex on pathname
 *   grayscale: bool,
 *   watchLogin: bool,
 *   faceIdButton: bool,     // show "Log in with Face ID" on the login form
 *   faceIdLabel: string
 * }
 *
 * A strategy finds elements, then picks the element to hide (the target):
 *   find:    { css: "selector" }  or  { text: ["Label", ...] }
 *            scope?:   only keep matches inside this selector
 *            exclude?: drop matches inside this selector
 *   target:  "self" (default) | "group" | "screen"
 *            | { closest: "sel" } | { up: n } | { siblingOf: "sel" }
 *
 * Messages to Flutter (JavaScriptChannel "InstaBridge", JSON):
 *   blocked {path} · username {value} · auth {loggedIn}
 *   loginForm · faceIdTap · credentials {username,password}
 *   scroll {dir: "up"|"down"}   // drives the tab bar shrink
 *   picked {css|text, up, matches, label} · pickCancelled
 */
(function () {
  'use strict';
  if (window.__insta) return; // already installed on this page

  // Climbing never goes above or onto these, so no rule can hide the page.
  const STOP_TAGS = new Set(['BODY', 'HTML', 'MAIN', 'NAV', 'SECTION']);
  const MAX_CLIMB = 20;
  const MAX_TEXT_LEN = 40;
  // Your avatar in Instagram's own nav, used to learn your username.
  const OWN_PROFILE_IMG = 'nav a[href^="/"] img[alt$="profile picture"]';
  // The Face ID button goes right under this link on the login form.
  const FORGOT_PASSWORD = 'a[href*="/accounts/password/reset"]';
  const FACE_ID_SVG =
    '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" ' +
    'stroke-width="1.8" stroke-linecap="round" aria-hidden="true">' +
    '<path d="M3 8V5a2 2 0 0 1 2-2h3M16 3h3a2 2 0 0 1 2 2v3M21 16v3a2 2 0 0 1-2 2h-3M8 21H5a2 2 0 0 1-2-2v-3"/>' +
    '<path d="M8.5 9v1.5M15.5 9v1.5M12 9v4.5h-1M9 16.2c1.8 1.3 4.2 1.3 6 0"/></svg>';

  let cfg = {
    rules: [], blockPatterns: [], grayscale: false, watchLogin: true,
    faceIdButton: false, faceIdLabel: 'Log in with Face ID',
  };
  let blockRegexes = [];
  let usernameSent = null;

  function notify(msg) {
    try {
      if (window.InstaBridge && window.InstaBridge.postMessage) {
        window.InstaBridge.postMessage(JSON.stringify(msg));
      }
    } catch (_) { /* channel missing */ }
  }

  // ===========================================================================
  // Navigation blocking. Instagram is a single-page app, so most page changes
  // never reach Flutter's NavigationDelegate. Block them here.
  // ===========================================================================

  function isBlocked(pathname) {
    const p = pathname.endsWith('/') ? pathname : pathname + '/';
    return blockRegexes.some((r) => r.test(p));
  }

  function blockedTarget(rawUrl) {
    try {
      const u = new URL(rawUrl, location.href);
      if (!/(^|\.)instagram\.com$/.test(u.hostname)) return null;
      return isBlocked(u.pathname) ? u.pathname : null;
    } catch (_) {
      return null;
    }
  }

  document.addEventListener('click', function (e) {
    if (picker) return; // the picker handles its own clicks
    const a = e.target && e.target.closest && e.target.closest('a[href]');
    if (!a) return;
    const path = blockedTarget(a.getAttribute('href'));
    if (path) {
      e.preventDefault();
      e.stopImmediatePropagation();
      notify({ type: 'blocked', path: path });
    }
  }, true);

  ['pushState', 'replaceState'].forEach(function (fn) {
    const orig = history[fn];
    history[fn] = function (state, title, url) {
      if (url != null) {
        const path = blockedTarget(String(url));
        if (path) {
          notify({ type: 'blocked', path: path });
          return;
        }
      }
      return orig.apply(this, arguments);
    };
  });

  // ===========================================================================
  // Rule engine
  // ===========================================================================

  function cssAttr(v) {
    return String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
  }

  function mark(el, id) {
    if (!el || el.nodeType !== 1 || STOP_TAGS.has(el.tagName)) return;
    // Safety: never hide a block that contains feed posts, unless the rule
    // hides a post itself (the target is the article).
    if (el.tagName !== 'ARTICLE' && el.querySelector('article')) return;
    const cur = (el.getAttribute('data-insta-hide') || '').split(' ').filter(Boolean);
    if (!cur.includes(id)) {
      cur.push(id);
      el.setAttribute('data-insta-hide', cur.join(' '));
    }
  }

  // Short visible text nodes, indexed by lower-cased text. Built once per scan.
  function buildTextIndex() {
    const index = new Map();
    if (!document.body) return index;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    let t;
    while ((t = walker.nextNode())) {
      const text = t.nodeValue.trim();
      if (!text || text.length > MAX_TEXT_LEN) continue;
      const parent = t.parentElement;
      if (!parent || parent.closest('script,style')) continue;
      const key = text.toLowerCase();
      let list = index.get(key);
      if (!list) index.set(key, (list = []));
      list.push(parent);
    }
    return index;
  }

  function find(s, textIndex) {
    let els = [];
    if (s.css) {
      els = Array.from(document.querySelectorAll(s.css));
    } else if (s.text) {
      s.text.forEach(function (label) {
        const hits = textIndex.get(String(label).toLowerCase());
        if (hits) els = els.concat(hits);
      });
    }
    if (s.scope) els = els.filter((e) => e.closest(s.scope));
    if (s.exclude) els = els.filter((e) => !e.closest(s.exclude));
    return els;
  }

  function commonAncestor(els) {
    let node = els[0];
    while (node && !els.every((e) => node.contains(e))) node = node.parentElement;
    return node;
  }

  // Grow through single-child wrappers so no empty padding is left behind.
  function climbWrappers(el) {
    let node = el;
    for (let i = 0; i < MAX_CLIMB; i++) {
      const p = node.parentElement;
      if (!p || STOP_TAGS.has(p.tagName) || p.children.length !== 1) break;
      node = p;
    }
    return node;
  }

  function resolve(el, target) {
    if (!target || target === 'self') return el;
    if (target === 'screen') {
      // Climb to the full-screen item (one reel in the reels viewer).
      let node = el;
      for (let i = 0; i < MAX_CLIMB && node; i++) {
        if (node.offsetHeight >= window.innerHeight * 0.8) return node;
        node = node.parentElement;
      }
      return null;
    }
    if (target.closest) return el.closest(target.closest);
    if (target.up != null) {
      let node = el;
      for (let i = 0; i < target.up && node.parentElement; i++) {
        if (STOP_TAGS.has(node.parentElement.tagName)) break;
        node = node.parentElement;
      }
      return node;
    }
    if (target.siblingOf) {
      // Climb until the parent also contains `siblingOf` elements: the node is
      // then the whole block that sits next to them (e.g. next to posts).
      let node = el;
      for (let i = 0; i < MAX_CLIMB; i++) {
        const p = node.parentElement;
        if (!p || STOP_TAGS.has(p.tagName)) return null;
        if (p.querySelector(target.siblingOf)) return node;
        node = p;
      }
      return null;
    }
    return el;
  }

  // Strategies that need no logic become plain CSS, so they never flicker.
  function isPureCss(rule, s) {
    return !rule.onlyOn && s.css && !s.scope && !s.exclude &&
      (!s.target || s.target === 'self');
  }

  function buildCss() {
    const out = [];
    cfg.rules.forEach(function (rule) {
      out.push('[data-insta-hide~="' + cssAttr(rule.id) + '"]{display:none!important}');
      (rule.hide || []).forEach(function (s) {
        if (isPureCss(rule, s)) out.push(s.css + '{display:none!important}');
      });
    });
    // One rule per line: an invalid selector only drops its own line.
    return out.join('\n');
  }

  function applyRules() {
    const path = location.pathname;
    let textIndex = null;
    cfg.rules.forEach(function (rule) {
      if (rule.onlyOn && !new RegExp(rule.onlyOn).test(path)) return;
      (rule.hide || []).forEach(function (s) {
        if (isPureCss(rule, s)) return;
        try {
          if (s.text && !textIndex) textIndex = buildTextIndex();
          const els = find(s, textIndex);
          if (!els.length) return;
          if (s.target === 'group') {
            const g = commonAncestor(els);
            if (g) mark(climbWrappers(g), rule.id);
          } else {
            els.forEach((e) => mark(resolve(e, s.target), rule.id));
          }
        } catch (err) {
          console.warn('[Insta] rule ' + rule.id + ' failed', err);
        }
      });
    });
  }

  // ===========================================================================
  // Username and login
  // ===========================================================================

  function detectUsername() {
    const img = document.querySelector(OWN_PROFILE_IMG);
    const a = img && img.closest('a[href]');
    if (!a) return;
    const m = a.getAttribute('href').match(/^\/([A-Za-z0-9._]+)\/?$/);
    if (m && m[1] !== usernameSent) {
      usernameSent = m[1];
      notify({ type: 'username', value: m[1] });
    }
  }

  function loginInputs() {
    const u = document.querySelector('input[name="username"], input[name="email"]');
    const p = document.querySelector('input[name="password"], input[type="password"]');
    return u && p ? { u: u, p: p } : null;
  }

  let loginFormReported = null;
  function detectLoginForm() {
    if (!cfg.watchLogin) return;
    const f = loginInputs();
    if (f && loginFormReported !== f.p) {
      loginFormReported = f.p;
      notify({ type: 'loginForm' });
    }
  }

  // Offer to save the login when the user logs in by hand.
  function reportCredentials() {
    if (!cfg.watchLogin) return;
    const f = loginInputs();
    if (f && f.u.value && f.p.value) {
      notify({ type: 'credentials', username: f.u.value, password: f.p.value });
    }
  }
  document.addEventListener('submit', reportCredentials, true);
  document.addEventListener('click', function (e) {
    const b = e.target && e.target.closest && e.target.closest('button[type="submit"]');
    if (b) reportCredentials();
  }, true);

  // React ignores plain `.value = x`, so use the native setter plus an event.
  function setNativeValue(input, value) {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    setter.call(input, value);
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
  }

  function fillLogin(username, password) {
    const f = loginInputs();
    if (!f) return false;
    setNativeValue(f.u, username);
    setNativeValue(f.p, password);
    setTimeout(function () {
      const form = f.p.closest('form');
      const btn = (form || document).querySelector('button[type="submit"]');
      if (btn && !btn.disabled) btn.click();
      else if (form && form.requestSubmit) form.requestSubmit();
    }, 400);
    return true;
  }

  // Puts "Log in with Face ID" under "Forgot password?" so it looks like part
  // of Instagram's own login form. Re-added if Instagram re-renders the form.
  function ensureFaceIdButton() {
    const existing = document.getElementById('insta-faceid');
    const f = loginInputs();
    if (!cfg.faceIdButton || !f) {
      if (existing) existing.remove();
      return;
    }
    if (existing) {
      existing.querySelector('span').textContent = cfg.faceIdLabel;
      return;
    }
    const wrap = document.createElement('div');
    wrap.id = 'insta-faceid';
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.innerHTML = FACE_ID_SVG + '<span></span>';
    btn.querySelector('span').textContent = cfg.faceIdLabel;
    btn.addEventListener('click', function (e) {
      e.preventDefault();
      e.stopPropagation();
      notify({ type: 'faceIdTap' });
    });
    wrap.appendChild(btn);

    const forgot = document.querySelector(FORGOT_PASSWORD);
    const form = f.p.closest('form');
    if (forgot) {
      climbWrappers(forgot).insertAdjacentElement('afterend', wrap);
    } else if (form) {
      form.appendChild(wrap);
    }
  }

  // Tell Flutter whether you are logged in (it hides the tab bar until you
  // are). Only reports when the page gives a clear signal either way.
  let authSent = null;
  function detectAuth() {
    let state = null;
    if (loginInputs() || /^\/accounts\/(login|emailsignup)/.test(location.pathname)) {
      state = false;
    } else if (/(?:^|;\s*)ds_user_id=/.test(document.cookie) ||
        document.querySelector(OWN_PROFILE_IMG) ||
        location.pathname.startsWith('/direct/')) {
      // Instagram sends logged-out visitors from /direct/ to the login page.
      state = true;
    }
    if (state !== null && state !== authSent) {
      authSent = state;
      notify({ type: 'auth', loggedIn: state });
    }
  }

  // ===========================================================================
  // Always on, not rules: Insta replaces Instagram's own tab bar and never
  // wants the "use the app" nags, no zoom, no sideways scrolling.
  // ===========================================================================

  const CORE = {
    // Links in Instagram's own bottom tab bar. The bar is the full-width strip
    // at the bottom of the screen that contains them.
    navLinks: 'a[href="/explore/"], a[href^="/reels/"], a[href^="/direct/inbox"]',
    // "Use the app" banners and sheets.
    appLinks: 'a[href*="apps.apple.com"], a[href*="itunes.apple.com"], ' +
      'a[href*="play.google.com"], a[href^="intent:"], a[href^="instagram://"]',
    appLabels: ['Open app', 'Open App', 'Use the app', 'Use the App',
      'Get the app', 'Get the App', 'Open Instagram', 'Switch to the app',
      'See this post in the app', 'Open in app'],
    dismissLabels: ['Not now', 'Not Now', 'Close', 'Cancel', 'Continue on web'],
    viewport: 'width=device-width, initial-scale=1, minimum-scale=1, ' +
      'maximum-scale=1, user-scalable=no',
  };

  // Logging in must always stay possible: the logged-out start page puts
  // "Open Instagram" / "Use the app" right next to the Log in button.
  const LOGIN_CONTROLS = 'input, textarea, form, a[href*="/accounts/login"], ' +
    'a[href*="/accounts/emailsignup"], a[href*="/accounts/signup"], button[type="submit"]';
  const LOGIN_LABELS = ['log in', 'login', 'sign up', 'create new account', 'switch accounts'];

  function holdsLogin(el) {
    if (el.matches(LOGIN_CONTROLS) || el.querySelector(LOGIN_CONTROLS)) return true;
    for (const b of el.querySelectorAll('button, [role="button"], a')) {
      const t = (b.textContent || '').trim().toLowerCase();
      if (LOGIN_LABELS.some((l) => t === l || t.startsWith(l + ' '))) return true;
    }
    return false;
  }

  function markCore(el) {
    if (!el || ['HTML', 'BODY', 'MAIN'].includes(el.tagName)) return false;
    if (el.querySelector('main, article') || holdsLogin(el)) return false;
    if (el.getAttribute('data-insta-core') !== 'hide') el.setAttribute('data-insta-core', 'hide');
    return true;
  }

  function isFullWidthStrip(el, maxH) {
    const r = el.getBoundingClientRect();
    return r.width >= window.innerWidth * 0.9 && r.height >= 30 && r.height <= maxH;
  }

  // Climb while the parent is still just the bar: a short full-width strip
  // at the bottom of the screen with no page content in it.
  function outermostBottomStrip(node) {
    for (let p = node.parentElement; p; p = p.parentElement) {
      if (['BODY', 'HTML', 'MAIN'].includes(p.tagName) || p.querySelector('article')) break;
      const r = p.getBoundingClientRect();
      if (r.width < window.innerWidth * 0.9 || r.height > 160 ||
          r.bottom < window.innerHeight - 8) break;
      node = p;
    }
    return node;
  }


  // Instagram's bottom bar and "Use the app" banner sit in wrappers that
  // draw their own border line or white background. Once what's inside is
  // hidden, those wrappers are empty strips: find them along the bottom of
  // the screen and hide them too.
  function looksEmpty(el) {
    for (const d of el.querySelectorAll('*')) {
      const r = d.getBoundingClientRect();
      if (r.width > 3 && r.height > 3) return false;
    }
    return true;
  }
  function drawsSomething(el) {
    const cs = getComputedStyle(el);
    return cs.borderTopWidth !== '0px' || cs.borderBottomWidth !== '0px' || cs.boxShadow !== 'none' ||
      (cs.backgroundColor !== 'rgba(0, 0, 0, 0)' && cs.backgroundColor !== 'transparent');
  }
  // Instagram's tab bar and app banners are pinned to the screen. Feed posts
  // scroll with the page: they're never touched here, or posts that are still
  // loading (empty placeholders) would be hidden and the feed would jump.
  function isPinned(el) {
    for (let n = el; n && n !== document.body; n = n.parentElement) {
      const pos = getComputedStyle(n).position;
      if (pos === 'fixed' || pos === 'sticky') return true;
    }
    return false;
  }

  function hideBarLeftovers() {
    const H = window.innerHeight, W = window.innerWidth;
    // Wrappers left around what we already hid (can be just 1px tall).
    document.querySelectorAll('[data-insta-core="hide"]').forEach(function (hidden) {
      for (let p = hidden.parentElement; p; p = p.parentElement) {
        if (['BODY', 'HTML', 'MAIN', 'ARTICLE'].includes(p.tagName) || p.hasAttribute('data-insta-core')) break;
        const r = p.getBoundingClientRect();
        if (r.width < W * 0.9 || r.height > 160 || !looksEmpty(p)) break;
        if (drawsSomething(p)) markCore(p);
      }
    });
    const seen = new Set();
    for (let y = H - 1; y > H - 170; y -= 3) {
      [W * 0.08, W * 0.92].forEach(function (x) {
        document.elementsFromPoint(x, y).forEach(function (el) {
          if (seen.has(el)) return;
          seen.add(el);
          if (['BODY', 'HTML', 'MAIN'].includes(el.tagName) || el.id === 'insta-pick-box') return;
          if (el.hasAttribute('data-insta-core')) return;
          const r = el.getBoundingClientRect();
          if (r.width < W * 0.9 || r.height > 160) return;
          // Leave anything you can read, tap, type in or watch.
          if (el.matches('input, textarea, [contenteditable], video, img') || !looksEmpty(el)) return;
          if (el.closest('article') || !isPinned(el)) return;
          if (drawsSomething(el)) markCore(el);
        });
      });
    }
  }

  // Reels: Instagram makes its reel scroller (a fixed, full-width box that
  // scrolls) shorter than the screen to leave room for its own tab bar,
  // which we hide. Stretch it to the full height so videos fill the screen.
  function fitReels() {
    if (!/^\/reels?\//.test(location.pathname)) return;
    const H = window.innerHeight;
    document.querySelectorAll('main div').forEach(function (el) {
      if (el.hasAttribute('data-insta-fit')) return;
      const r = el.getBoundingClientRect();
      if (r.top > 2 || r.height >= H - 1 || r.height < H - 120 || r.width < window.innerWidth * 0.9) return;
      const cs = getComputedStyle(el);
      if (cs.position !== 'fixed' || (cs.overflowY !== 'scroll' && cs.overflowY !== 'auto')) return;
      el.setAttribute('data-insta-fit', '');
    });
  }


  function hideInstagramTabBar() {
    const seen = new Set();
    document.querySelectorAll(CORE.navLinks).forEach(function (a) {
      let node = a.parentElement;
      for (let i = 0; node && i < 12; i++, node = node.parentElement) {
        if (['BODY', 'HTML', 'MAIN'].includes(node.tagName)) break;
        if (seen.has(node)) return;
        const r = node.getBoundingClientRect();
        // Two or more tab links, full width, short, touching the bottom.
        if (node.querySelectorAll(CORE.navLinks).length >= 2 &&
            isFullWidthStrip(node, 160) && r.bottom >= window.innerHeight - 8) {
          seen.add(node);
          usernameFromTabBar(node);
          // Hide the bar's outer wrappers too: one of them draws the thin
          // border line, which otherwise stays on screen.
          markCore(outermostBottomStrip(node));
          return;
        }
      }
    });
  }

  // The avatar link in Instagram's tab bar points at /<your username>/.
  const NOT_USERNAMES = new Set(['explore', 'reels', 'direct', 'accounts', 'stories', 'p', 'reel']);
  function usernameFromTabBar(bar) {
    bar.querySelectorAll('a[href] img').forEach(function (img) {
      const m = img.closest('a').getAttribute('href').match(/^\/([A-Za-z0-9._]+)\/?$/);
      if (m && !NOT_USERNAMES.has(m[1]) && m[1] !== usernameSent) {
        usernameSent = m[1];
        notify({ type: 'username', value: m[1] });
      }
    });
  }

  let coreTextIndex = null;
  function hideAppNags() {
    let els = Array.from(document.querySelectorAll(CORE.appLinks));
    coreTextIndex = coreTextIndex || buildTextIndex();
    CORE.appLabels.forEach(function (l) {
      const hits = coreTextIndex.get(l.toLowerCase());
      if (hits) els = els.concat(hits);
    });
    els.forEach(function (el) {
      // A sheet or dialog: press its own "Not now" so the page unlocks.
      const dialog = el.closest('[role="dialog"]');
      if (dialog) {
        if (dialog.getAttribute('data-insta-core') === 'dismissed') return;
        const btn = Array.from(dialog.querySelectorAll('button, [role="button"], a'))
          .find((b) => CORE.dismissLabels.includes((b.textContent || '').trim()) ||
            b.querySelector('svg[aria-label="Close"]'));
        dialog.setAttribute('data-insta-core', 'dismissed');
        if (btn) btn.click(); else markCore(dialog);
        return;
      }
      // A banner: the full-width strip around the link. If that strip also
      // holds the login buttons (logged-out start page), hide only the
      // "use the app" button itself.
      const button = el.closest('a, button, [role="button"]') || el;
      let node = el;
      for (let i = 0; node && i < 10; i++, node = node.parentElement) {
        if (['BODY', 'HTML', 'MAIN', 'ARTICLE'].includes(node.tagName)) break;
        if (isFullWidthStrip(node, 220)) {
          if (markCore(node)) return;
          break;
        }
      }
      markCore(button);
    });
    coreTextIndex = null;
  }

  function ensureViewport() {
    if (!document.head) return;
    let m = document.querySelector('meta[name="viewport"]');
    if (!m) {
      m = document.createElement('meta');
      m.name = 'viewport';
      document.head.appendChild(m);
    }
    if (m.content !== CORE.viewport) m.content = CORE.viewport;
  }

  // iOS pinch-zoom gestures.
  ['gesturestart', 'gesturechange', 'gestureend'].forEach(function (t) {
    document.addEventListener(t, function (e) { e.preventDefault(); }, { passive: false });
  });

  // Report scroll direction so Insta can shrink its tab bar. Works for the
  // page and for Instagram's inner scrolling panes (like the chat list).
  const lastTop = new WeakMap();
  let scrollAcc = 0;
  let scrollDir = null;
  let scrollPath = location.pathname;
  function sendScroll(dir) {
    if (scrollPath !== location.pathname) {
      scrollPath = location.pathname;
      scrollDir = null;
    }
    if (dir !== scrollDir) {
      scrollDir = dir;
      notify({ type: 'scroll', dir: dir });
    }
  }
  document.addEventListener('scroll', function (e) {
    const el = e.target === document
      ? (document.scrollingElement || document.documentElement) : e.target;
    if (!el || el.scrollHeight - el.clientHeight < 200) return;
    const top = el.scrollTop;
    const prev = lastTop.get(el);
    lastTop.set(el, top);
    if (prev == null || top === prev) return; // first event or sideways
    if (top < 40) {
      sendScroll('up'); // back at the top: show the bar again
      return;
    }
    const d = top - prev;
    scrollAcc = Math.sign(d) === Math.sign(scrollAcc) ? scrollAcc + d : d;
    if (Math.abs(scrollAcc) > 24) {
      sendScroll(scrollAcc > 0 ? 'down' : 'up');
      scrollAcc = 0;
    }
  }, { capture: true, passive: true });

  // ===========================================================================
  // Picker: "Hide something on the page"
  // ===========================================================================

  let picker = null; // { anchor: Element, desc: {css|text}, up: n }

  function stableSelector(el) {
    const tag = el.tagName.toLowerCase();
    const label = el.getAttribute('aria-label');
    if (label) return tag + '[aria-label="' + cssAttr(label) + '"]';
    const href = el.getAttribute('href');
    if (tag === 'a' && href) return 'a[href="' + cssAttr(href.split('?')[0]) + '"]';
    const alt = el.getAttribute('alt');
    if (tag === 'img' && alt) return 'img[alt="' + cssAttr(alt) + '"]';
    const role = el.getAttribute('role');
    if (role && !['button', 'link', 'presentation', 'none'].includes(role)) {
      return '[role="' + cssAttr(role) + '"]';
    }
    return null;
  }

  function ownShortText(el) {
    for (const n of el.childNodes) {
      if (n.nodeType === 3) {
        const t = n.nodeValue.trim();
        if (t && t.length <= MAX_TEXT_LEN) return t;
      }
    }
    return null;
  }

  // Find the nearest element (the tapped one or an ancestor) that can be
  // described with a stable selector or a short text label.
  function describe(el) {
    let node = el;
    for (let i = 0; i < 12 && node && !STOP_TAGS.has(node.tagName); i++) {
      const sel = stableSelector(node);
      if (sel) return { anchor: node, desc: { css: sel } };
      const text = ownShortText(node);
      if (text) return { anchor: node, desc: { text: [text] } };
      node = node.parentElement;
    }
    return null;
  }

  function pickTarget() {
    return resolve(picker.anchor, { up: picker.up });
  }

  function highlight(el) {
    let box = document.getElementById('insta-pick-box');
    if (!box) {
      box = document.createElement('div');
      box.id = 'insta-pick-box';
      document.documentElement.appendChild(box);
    }
    const r = el.getBoundingClientRect();
    box.style.left = r.left + 'px';
    box.style.top = r.top + 'px';
    box.style.width = r.width + 'px';
    box.style.height = r.height + 'px';
  }

  function countMatches(desc) {
    if (desc.css) return document.querySelectorAll(desc.css).length;
    const hits = buildTextIndex().get(desc.text[0].toLowerCase());
    return hits ? hits.length : 0;
  }

  function reportPick() {
    const t = pickTarget();
    highlight(t);
    notify(Object.assign({
      type: 'picked',
      up: picker.up,
      matches: countMatches(picker.desc),
      label: picker.desc.css || ('Text "' + picker.desc.text[0] + '"'),
      size: Math.round(t.offsetWidth) + '×' + Math.round(t.offsetHeight),
    }, picker.desc));
  }

  function onPickClick(e) {
    if (!picker) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    const d = describe(e.target);
    if (!d) {
      notify({ type: 'pickFailed' });
      return;
    }
    picker.anchor = d.anchor;
    picker.desc = d.desc;
    picker.up = 0;
    reportPick();
  }

  function stopPicker() {
    picker = null;
    const box = document.getElementById('insta-pick-box');
    if (box) box.remove();
    document.removeEventListener('click', onPickClick, true);
  }

  // ===========================================================================
  // Scan loop
  // ===========================================================================

  function scan() {
    try {
      document.documentElement.toggleAttribute('data-insta-reels',
        /^\/reels?\//.test(location.pathname));
      applyRules();
      detectUsername();
      detectLoginForm();
      ensureFaceIdButton();
      detectAuth();
      ensureViewport();
      hideInstagramTabBar();
      hideBarLeftovers();
      fitReels();
      hideAppNags();
    } catch (e) {
      console.warn('[Insta] scan failed', e);
    }
  }

  // Instagram re-renders all the time: run at most one scan every 300 ms.
  let scheduled = false;
  function scheduleScan() {
    if (scheduled) return;
    scheduled = true;
    setTimeout(function () {
      scheduled = false;
      scan();
    }, 300);
  }

  function setStyle(id, text) {
    let style = document.getElementById(id);
    if (!style) {
      style = document.createElement('style');
      style.id = id;
      (document.head || document.documentElement).appendChild(style);
    }
    style.textContent = text;
  }

  new MutationObserver(scheduleScan).observe(document.documentElement, {
    childList: true,
    subtree: true,
  });

  window.__insta = {
    init: function (config, baseCss) {
      cfg = Object.assign({}, cfg, config || {});
      blockRegexes = [];
      (cfg.blockPatterns || []).forEach(function (p) {
        try { blockRegexes.push(new RegExp(p)); } catch (e) { console.warn('[Insta] bad pattern', p); }
      });
      // Clear marks of rules that were just turned off. Marks of rules still
      // on stay, so hidden posts don't flash back in (and shift the feed).
      const on = new Set(cfg.rules.map((r) => r.id));
      document.querySelectorAll('[data-insta-hide]').forEach(function (el) {
        const keep = el.getAttribute('data-insta-hide').split(' ').filter((id) => on.has(id));
        if (keep.length) el.setAttribute('data-insta-hide', keep.join(' '));
        else el.removeAttribute('data-insta-hide');
      });
      if (baseCss != null) setStyle('insta-base', baseCss);
      setStyle('insta-rules', buildCss());
      if (cfg.grayscale) document.documentElement.setAttribute('data-insta-grayscale', '');
      else document.documentElement.removeAttribute('data-insta-grayscale');
      scan();
    },
    isBlocked: isBlocked,
    fillLogin: fillLogin,
    // Tells Flutter (message "ready") once the page has drawn its content and
    // the rules have run, so the loading screen can lift. Gives up waiting
    // after 4 s and reports ready anyway.
    whenReady: function () {
      const start = Date.now();
      (function check() {
        const main = document.querySelector('main');
        const drawn = (main && main.querySelector('article, img, video, a[href]')) || loginInputs();
        if (drawn || Date.now() - start > 4000) {
          scan();
          requestAnimationFrame(function () { notify({ type: 'ready' }); });
        } else {
          setTimeout(check, 100);
        }
      })();
    },
    startPicker: function () {
      stopPicker();
      picker = { anchor: null, desc: null, up: 0 };
      document.addEventListener('click', onPickClick, true);
    },
    pickBigger: function (delta) {
      if (!picker || !picker.anchor) return;
      picker.up = Math.max(0, picker.up + delta);
      // Don't climb past what resolve() allows.
      const t = pickTarget();
      if (delta > 0 && t === resolve(picker.anchor, { up: picker.up - 1 })) picker.up -= 1;
      reportPick();
    },
    stopPicker: stopPicker,
  };
})();
