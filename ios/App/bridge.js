/* Runs before the game's own scripts, inside the iOS app only.
   It gives the page what its Android app gives it, and fills in what a web
   view on iOS leaves out. The game's files are not changed for iOS except for
   the store's name (tools/ios-web.cjs). */
(function () {
  'use strict';
  var setup = window.__iosSetup || {};
  delete window.__iosSetup;
  var native = window.webkit.messageHandlers.native;
  function send(message) { try { native.postMessage(message); } catch (e) { } }

  window.addEventListener('error', function (e) {
    if (e.message) send({ op: 'error', text: e.message + ' (' + e.filename + ':' + e.lineno + ')' });
  });
  window.addEventListener('unhandledrejection', function (e) {
    send({ op: 'error', text: 'unhandled: ' + (e.reason && e.reason.message || e.reason) });
  });

  // ---- saves: keep a second copy in the app, and use it if this one is gone ----
  try {
    if (setup.saves && localStorage.length === 0 && !sessionStorage.getItem('__iosRestored')) {
      var kept = JSON.parse(setup.saves);
      Object.keys(kept).forEach(function (k) { localStorage.setItem(k, kept[k]); });
    }
    sessionStorage.setItem('__iosRestored', '1');
  } catch (e) { }
  var last = null;
  function saveNow() {
    try {
      var all = {};
      for (var i = 0; i < localStorage.length; i++) { var k = localStorage.key(i); all[k] = localStorage.getItem(k); }
      var json = JSON.stringify(all);
      if (json !== last) { last = json; send({ op: 'save', data: json }); }
    } catch (e) { }
  }
  window.__iosSaveNow = saveNow;
  window.addEventListener('pagehide', saveNow);
  document.addEventListener('visibilitychange', function () { if (document.hidden) saveNow(); });
  setInterval(saveNow, 10000);

  // ---- the store, under the names the page's billing code looks for ----
  if (setup.bridge === 'AndroidBilling') {
    window.AndroidBilling = {
      start: function () { send({ op: 'store', call: 'start' }); },
      buy: function () { send({ op: 'store', call: 'buy' }); },
      restore: function () { send({ op: 'store', call: 'restore' }); }
    };
  } else if (setup.bridge === 'ElderonPlay') {
    window.ElderonPlay = {
      query: function (id) { send({ op: 'store', call: 'query', id: id }); },
      buy: function (id) { send({ op: 'store', call: 'buy', id: id }); }
    };
  }

  // ---- sound: a call or Siri leaves the audio "interrupted"; start it again on return ----
  try { if (navigator.audioSession) navigator.audioSession.type = setup.audio; } catch (e) { }
  var AC = window.AudioContext || window.webkitAudioContext, contexts = [];
  if (AC) {
    var Tracked = class extends AC { constructor(options) { super(options); contexts.push(this); } };
    window.AudioContext = Tracked;
    if (window.webkitAudioContext) window.webkitAudioContext = Tracked;
  }
  function wake() {
    contexts.forEach(function (c) { if (c.state === 'interrupted') c.resume().catch(function () { }); });
  }
  document.addEventListener('visibilitychange', function () { if (!document.hidden) wake(); });
  document.addEventListener('touchend', wake, true);

  // ---- things a web view does not have ----
  if (!navigator.vibrate) {
    navigator.vibrate = function (pattern) {
      send({ op: 'haptic', ms: Array.isArray(pattern) ? pattern[0] || 0 : pattern });
      return true;
    };
  }
  if (!navigator.clipboard) {
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: function (text) { send({ op: 'copy', text: String(text) }); return Promise.resolve(); } }
    });
  }

  function sendFile(blob, name) {
    var reader = new FileReader();
    reader.onload = function () { send({ op: 'file', name: name, data: String(reader.result).split(',')[1] || '' }); };
    reader.readAsDataURL(blob);
  }
  if (!navigator.share) {
    navigator.canShare = function () { return true; };
    navigator.share = function (what) {
      if (what.files && what.files.length) sendFile(what.files[0], what.files[0].name);
      else send({ op: 'share', text: [what.text, what.url].filter(Boolean).join('\n') });
      return Promise.resolve();
    };
  }

  // "Save file" links: a web view has no downloads, so the share sheet
  // (which has Save to Files) opens with the file instead.
  var blobs = {}, make = URL.createObjectURL, drop = URL.revokeObjectURL;
  URL.createObjectURL = function (b) { var u = make.call(URL, b); if (b instanceof Blob) blobs[u] = b; return u; };
  URL.revokeObjectURL = function (u) { delete blobs[u]; drop.call(URL, u); };
  function saveLink(a) {
    if (!a || !a.hasAttribute('download') || !blobs[a.href]) return false;
    sendFile(blobs[a.href], a.getAttribute('download') || 'file');
    return true;
  }
  var click = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () { if (!saveLink(this)) click.call(this); };
  document.addEventListener('click', function (e) {
    var a = e.target && e.target.closest && e.target.closest('a[download]');
    if (saveLink(a)) e.preventDefault();
  }, true);

  // ---- iPad: the app says how wide to lay the page out, and how much larger to show it ----
  window.__iosFit = function (width, scale) {
    var meta = document.querySelector('meta[name=viewport]');
    if (!meta) return;
    var content = 'width=' + Math.round(width) + ', initial-scale=' + scale + ', minimum-scale=' + scale +
      ', maximum-scale=' + scale + ', viewport-fit=cover';
    if (meta.content !== content) meta.content = content;
  };

  // ---- a game, not a web page: no text selection, no long-press menus ----
  var css = '*{-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent}' +
    'html{-webkit-user-select:none;user-select:none;-webkit-text-size-adjust:100%}' +
    'input,textarea{-webkit-user-select:text;user-select:text}';
  try {   // not blocked by a page's own content security policy
    var sheet = new CSSStyleSheet();
    sheet.replaceSync(css);
    document.adoptedStyleSheets = [sheet];
  } catch (e) {   // before iOS 16.4
    document.addEventListener('DOMContentLoaded', function () {
      var style = document.createElement('style');
      style.textContent = css;
      document.head.appendChild(style);
    });
  }
})();
