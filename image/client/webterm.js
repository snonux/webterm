// webterm client additions to ttyd's page (see head.html). ttyd's client is
// built for a desktop: nothing follows the on-screen keyboard, and a phone
// keyboard has no Esc, Tab, Ctrl or arrow keys. This script adds:
//
// - page height from visualViewport, so the prompt stays above the keyboard
//   (iOS does not resize the layout), and a refit whenever the terminal's
//   box changes size, not only on a window resize;
// - on touch devices a key bar (Esc, Tab, one-shot Ctrl and Alt, arrows
//   with hold-to-repeat, paste, common shell characters); a key fires
//   when the finger lifts, so the bar can be dragged sideways;
// - swipe to scroll in full-screen programs (tmux, less, vim) by handing
//   xterm.js wheel events; plain scrollback already follows touch;
// - pinch to change the font size, remembered per browser.
//
// It uses ttyd's window.term (the xterm.js Terminal) and its websocket
// protocol: an input frame is the byte '0' followed by the typed bytes, a
// preferences frame from the server starts with '2'.
(function () {
  'use strict';

  var ESC = '\x1b';
  var FONT_KEY = 'webterm.fontSize';
  var FONT_MIN = 8, FONT_MAX = 40;
  // label, kind, value, repeats while held. Kinds: send (the bytes as they
  // are), mod (one-shot Ctrl or Alt), cursor (final letter of a cursor
  // key), tilde (number of a CSI ~ key), paste.
  var KEYS = [
    ['esc', 'send', ESC], ['tab', 'send', '\t'], ['ctrl', 'mod'], ['alt', 'mod'],
    ['←', 'cursor', 'D', true], ['↓', 'cursor', 'B', true],
    ['↑', 'cursor', 'A', true], ['→', 'cursor', 'C', true],
    ['paste', 'paste'], ['|', 'send', '|'], ['/', 'send', '/'], ['-', 'send', '-'],
    ['~', 'send', '~'], ['pgup', 'tilde', '5', true], ['pgdn', 'tilde', '6', true],
    ['home', 'cursor', 'H'], ['end', 'cursor', 'F']
  ];
  var armed = { ctrl: false, alt: false };
  var buttons = {};

  function term() { return window.term; }

  function disarm() {
    armed.ctrl = armed.alt = false;
    Object.keys(buttons).forEach(function (name) {
      buttons[name].classList.remove('webterm-armed');
    });
  }

  // ctrlByte maps a typed byte to its control code: a..z and @[\]^_ lose
  // their upper bits, space becomes NUL, '?' becomes DEL.
  function ctrlByte(b) {
    if (b === 0x3f) { return 0x7f; }
    if (b === 0x20 || (b >= 0x40 && b <= 0x7e)) { return b & 0x1f; }
    return b;
  }

  // modified applies the armed Ctrl/Alt to one typed byte.
  function modified(b) {
    var out = [armed.ctrl ? ctrlByte(b) : b];
    if (armed.alt) { out.unshift(0x1b); }
    return out;
  }

  // rewriteInput turns the next single typed ASCII byte (keyboard input
  // reaches ttyd's socket as '0' + bytes) into its Ctrl/Alt form. Longer
  // frames (pastes, escape sequences) pass unchanged and keep the modifier.
  function rewriteInput(data) {
    if (!armed.ctrl && !armed.alt) { return data; }
    if (!(data instanceof Uint8Array) || data.length !== 2 || data[0] !== 0x30 || data[1] > 0x7e) {
      return data;
    }
    var out = Uint8Array.from([0x30].concat(modified(data[1])));
    disarm();
    return out;
  }

  // ttyd overwrites the font size with the server's preferences on every
  // connect; the remembered pinch size is put back right after.
  // Storage can be blocked (private mode, site settings): then the size
  // is simply not remembered.
  function storedFontSize() {
    try { return parseInt(localStorage.getItem(FONT_KEY), 10); } catch (e) { return NaN; }
  }

  function restoreFontSize() {
    var size = storedFontSize();
    if (term() && size >= FONT_MIN && size <= FONT_MAX && term().options.fontSize !== size) {
      term().options.fontSize = size;
      term().fit();
    }
  }

  function followTheme() {
    var bg = term() && term().options.theme && term().options.theme.background;
    if (!bg) { return; }
    document.documentElement.style.background = bg;
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) { meta.content = bg; }
  }

  // ttyd creates its socket after this script ran, so it gets this class.
  var NativeWebSocket = window.WebSocket;
  window.WebSocket = class extends NativeWebSocket {
    constructor(url, protocols) {
      super(url, protocols);
      this.addEventListener('message', function (ev) {
        var binary = ev.data instanceof ArrayBuffer && ev.data.byteLength > 0;
        var first = binary ? new Uint8Array(ev.data, 0, 1)[0] : 0;
        // Deferred: ttyd's own handler applies the preferences first.
        if (first === 0x32) { setTimeout(function () { restoreFontSize(); followTheme(); }, 0); }
      });
    }
    send(data) { super.send(rewriteInput(data)); }
  };

  // sequence builds what a cursor or tilde key sends. With Ctrl or Alt
  // armed that is the xterm modifier form (parameter 5 Ctrl, 3 Alt, 7
  // both); a plain cursor key is SS3 in application cursor mode, else CSI.
  function sequence(kind, value) {
    var mod = (armed.ctrl ? 4 : 0) + (armed.alt ? 2 : 0);
    if (kind === 'tilde') { return ESC + '[' + value + (mod ? ';' + (mod + 1) : '') + '~'; }
    if (mod) { return ESC + '[1;' + (mod + 1) + value; }
    return ESC + (term().modes.applicationCursorKeysMode ? 'O' : '[') + value;
  }

  // Reading the clipboard needs HTTPS (or localhost), and not every
  // browser lets a page do it; without it there is no paste key.
  function canPaste() {
    return !!(navigator.clipboard && navigator.clipboard.readText);
  }

  function paste() {
    navigator.clipboard.readText().then(function (text) {
      if (text) { term().paste(text); }
    }, function () { /* permission denied: nothing to paste */ });
  }

  // press handles one key of the bar. It returns the bytes it sent, so a
  // held key can repeat exactly those (Ctrl stays applied while an arrow
  // repeats, although the modifier itself is one-shot), or null.
  function press(key) {
    var name = key[0], kind = key[1], value = key[2];
    if (!term()) { return null; }
    if (kind === 'mod') {
      armed[name] = !armed[name];
      buttons[name].classList.toggle('webterm-armed', armed[name]);
      return null;
    }
    if (kind === 'paste') { paste(); return null; }
    if (kind === 'send') {
      // One byte: rewriteInput applies and disarms Ctrl/Alt, as for typing.
      term().input(value);
      return value;
    }
    var seq = sequence(kind, value);
    disarm();
    term().input(seq);
    return seq;
  }

  // holdRepeat repeats a held key: after 400ms, then every 70ms. sent is
  // what the press on the way down already sent (mouse), or null when the
  // key has not been pressed yet (touch presses on release). It returns
  // {stop, fired}; fired() tells whether a repeat happened, so that a
  // touch release does not press once more.
  function holdRepeat(key, sent) {
    var fired = false;
    var interval = null;
    var timeout = setTimeout(function () {
      fired = true;
      var seq = sent || press(key);
      if (sent) { term().input(seq); }
      interval = setInterval(function () { if (seq && term()) { term().input(seq); } }, 70);
    }, 400);
    return {
      stop: function () { clearTimeout(timeout); clearInterval(interval); },
      fired: function () { return fired; }
    };
  }

  // bindTouch: a key is pressed when the finger lifts without having
  // moved, so a drag scrolls the bar (or slides off the key) instead of
  // typing. The lift is also the user gesture a clipboard read needs.
  // preventDefault on touchend suppresses the emulated mouse events, so
  // the focus (and with it the on-screen keyboard) stays on the terminal.
  function bindTouch(button, key) {
    var start = null, moved = false, hold = null;
    function release() {
      button.classList.remove('webterm-held');
      if (hold) { hold.stop(); }
    }
    button.addEventListener('touchstart', function (ev) {
      start = { x: ev.touches[0].clientX, y: ev.touches[0].clientY };
      moved = false;
      button.classList.add('webterm-held');
      hold = key[3] ? holdRepeat(key, null) : null;
    }, { passive: true });
    button.addEventListener('touchmove', function (ev) {
      var dx = ev.touches[0].clientX - start.x, dy = ev.touches[0].clientY - start.y;
      if (Math.abs(dx) > 8 || Math.abs(dy) > 16) { moved = true; release(); }
    }, { passive: true });
    button.addEventListener('touchend', function (ev) {
      // Not cancelable once the browser has scrolled the bar.
      if (ev.cancelable) { ev.preventDefault(); }
      release();
      if (!moved && !(hold && hold.fired())) { press(key); }
    });
    button.addEventListener('touchcancel', release);
  }

  // bindMouse: a mouse presses on the way down, like a real key.
  // preventDefault keeps the focus on the terminal.
  function bindMouse(button, key) {
    var hold = null;
    function release() { if (hold) { hold.stop(); hold = null; } }
    button.addEventListener('mousedown', function (ev) {
      ev.preventDefault();
      release();
      var sent = press(key);
      hold = key[3] && sent ? holdRepeat(key, sent) : null;
    });
    button.addEventListener('mouseup', release);
    button.addEventListener('mouseleave', release);
  }

  function buildKeyBar() {
    var bar = document.createElement('div');
    bar.id = 'webterm-keys';
    KEYS.forEach(function (key) {
      if (key[1] === 'paste' && !canPaste()) { return; }
      var button = document.createElement('button');
      button.type = 'button';
      button.tabIndex = -1;
      button.textContent = key[0];
      buttons[key[0]] = button;
      bindTouch(button, key);
      bindMouse(button, key);
      bar.appendChild(button);
    });
    document.body.appendChild(bar);
  }

  // The page is as high as the visible area: with the keyboard open that
  // is less than the layout viewport on iOS. The page itself must not be
  // scrolled up behind the keyboard either. A zoomed-in desktop page also
  // has a smaller visual viewport; times its scale that is the full
  // height again, so zooming does not resize the terminal.
  function followViewport() {
    var vv = window.visualViewport;
    if (!vv) { return; }
    function apply() {
      var height = Math.round(vv.height * vv.scale);
      document.documentElement.style.setProperty('--webterm-h', height + 'px');
      window.scrollTo(0, 0);
    }
    vv.addEventListener('resize', apply);
    vv.addEventListener('scroll', apply);
    apply();
  }

  // ttyd refits only on a window resize. The key bar, the keyboard and a
  // rotation change the container without one.
  function refitOnResize(container) {
    var pending = 0;
    new ResizeObserver(function () {
      cancelAnimationFrame(pending);
      pending = requestAnimationFrame(function () { if (term()) { term().fit(); } });
    }).observe(container);
  }

  function setFontSize(size) {
    size = Math.max(FONT_MIN, Math.min(FONT_MAX, Math.round(size)));
    if (size === term().options.fontSize) { return; }
    term().options.fontSize = size;
    term().fit();
    try { localStorage.setItem(FONT_KEY, String(size)); } catch (e) { /* not remembered */ }
  }

  function distance(touches) {
    return Math.hypot(touches[0].clientX - touches[1].clientX, touches[0].clientY - touches[1].clientY);
  }

  // A full-screen program has no scrollback for xterm.js to scroll. A
  // wheel event makes xterm.js do what a mouse wheel does there: report
  // it to a program that tracks the mouse, send arrow keys otherwise.
  function wheelNeeded() {
    return term().buffer.active.type === 'alternate' || term().modes.mouseTrackingMode !== 'none';
  }

  function sendWheel(touch, deltaY) {
    term().element.dispatchEvent(new WheelEvent('wheel', {
      deltaY: deltaY, deltaMode: 0, clientX: touch.clientX, clientY: touch.clientY,
      bubbles: true, cancelable: true
    }));
  }

  // bindGestures: two fingers pinch the font size, one finger scrolls a
  // full-screen program.
  function bindGestures(container) {
    var pinch = null, lastY = null;
    container.addEventListener('touchstart', function (ev) {
      if (!term()) { return; }
      pinch = ev.touches.length === 2
        ? { dist: distance(ev.touches), size: term().options.fontSize } : null;
      lastY = ev.touches.length === 1 ? ev.touches[0].clientY : null;
    }, { passive: true });
    container.addEventListener('touchmove', function (ev) {
      if (pinch && ev.touches.length === 2) {
        setFontSize(pinch.size * distance(ev.touches) / pinch.dist);
      } else if (lastY !== null && ev.touches.length === 1 && wheelNeeded()) {
        var y = ev.touches[0].clientY;
        if (Math.abs(lastY - y) >= 8) {
          sendWheel(ev.touches[0], lastY - y);
          lastY = y;
        }
      }
    }, { passive: true });
  }

  function init() {
    var container = document.getElementById('terminal-container');
    if (!container) { return void setTimeout(init, 50); }
    if (window.matchMedia('(pointer: coarse)').matches) {
      document.body.classList.add('webterm-touch');
    }
    buildKeyBar();
    followViewport();
    refitOnResize(container);
    bindGestures(container);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
