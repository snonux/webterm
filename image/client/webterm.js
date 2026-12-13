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
  // label, bytes to send (or a name handled in press()), repeats while held.
  var KEYS = [
    ['esc', ESC], ['tab', '\t'], ['ctrl', 'ctrl'], ['alt', 'alt'],
    ['←', 'D', true], ['↓', 'B', true], ['↑', 'A', true], ['→', 'C', true],
    ['paste', 'paste'], ['|', '|'], ['/', '/'], ['-', '-'], ['~', '~'],
    ['pgup', ESC + '[5~', true], ['pgdn', ESC + '[6~', true],
    ['home', ESC + '[H'], ['end', ESC + '[F']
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

  // arrow builds a cursor key: SS3 in application cursor mode, CSI
  // otherwise, and the xterm modifier form (1;5 Ctrl, 1;3 Alt, 1;7 both).
  function arrow(letter) {
    var mod = (armed.ctrl ? 4 : 0) + (armed.alt ? 2 : 0);
    if (mod) { return ESC + '[1;' + (mod + 1) + letter; }
    return ESC + (term().modes.applicationCursorKeysMode ? 'O' : '[') + letter;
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

  // press handles one key of the bar.
  function press(name, bytes) {
    if (!term()) { return; }
    if (bytes === 'ctrl' || bytes === 'alt') {
      armed[bytes] = !armed[bytes];
      buttons[name].classList.toggle('webterm-armed', armed[bytes]);
    } else if (bytes === 'paste') {
      paste();
    } else if (bytes.length === 1 && 'ABCD'.indexOf(bytes) >= 0) {
      var seq = arrow(bytes);
      disarm();
      term().input(seq);
    } else {
      // A one-byte key goes through rewriteInput like typed input does.
      term().input(bytes);
      if (bytes.length > 1) { disarm(); }
    }
  }

  // holdRepeat presses a key again and again while it is held: after
  // 400ms, then every 70ms. It returns {stop, fired}; fired() tells whether
  // a repeat already happened, so the release must not press once more.
  function holdRepeat(name, bytes) {
    var fired = false;
    var interval = null;
    var timeout = setTimeout(function () {
      fired = true;
      press(name, bytes);
      interval = setInterval(function () { press(name, bytes); }, 70);
    }, 400);
    return {
      stop: function () { clearTimeout(timeout); clearInterval(interval); },
      fired: function () { return fired; }
    };
  }

  // bindTouch: a key is pressed when the finger lifts without having
  // moved, so a sideways drag scrolls the bar instead of typing. The lift
  // is also the user gesture a clipboard read needs. preventDefault on
  // touchend suppresses the emulated mouse events, so the focus (and with
  // it the on-screen keyboard) stays on the terminal.
  function bindTouch(button, name, bytes, repeats) {
    var startX = 0, moved = false, hold = null;
    function release() {
      button.classList.remove('webterm-held');
      if (hold) { hold.stop(); }
    }
    button.addEventListener('touchstart', function (ev) {
      startX = ev.touches[0].clientX;
      moved = false;
      button.classList.add('webterm-held');
      hold = repeats ? holdRepeat(name, bytes) : null;
    }, { passive: true });
    button.addEventListener('touchmove', function (ev) {
      if (Math.abs(ev.touches[0].clientX - startX) > 8) { moved = true; release(); }
    }, { passive: true });
    button.addEventListener('touchend', function (ev) {
      // Not cancelable once the browser has scrolled the bar.
      if (ev.cancelable) { ev.preventDefault(); }
      release();
      if (!moved && !(hold && hold.fired())) { press(name, bytes); }
    });
    button.addEventListener('touchcancel', release);
  }

  // bindMouse: a mouse presses on the way down, like a real key.
  // preventDefault keeps the focus on the terminal.
  function bindMouse(button, name, bytes, repeats) {
    var hold = null;
    function release() { if (hold) { hold.stop(); hold = null; } }
    button.addEventListener('mousedown', function (ev) {
      ev.preventDefault();
      release();
      press(name, bytes);
      hold = repeats ? holdRepeat(name, bytes) : null;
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
      bindTouch(button, key[0], key[1], key[2]);
      bindMouse(button, key[0], key[1], key[2]);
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
