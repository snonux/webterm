// webterm client additions to ttyd's page (see head.html). ttyd's client is
// built for a desktop: nothing follows the on-screen keyboard, and a phone
// keyboard has no Esc, Tab, Ctrl or arrow keys. This script adds:
//
// - page height from visualViewport, so the prompt stays above the keyboard
//   (iOS does not resize the layout), and a refit whenever the terminal's
//   box changes size, not only on a window resize;
// - on touch devices a key bar (Esc, Tab, one-shot Ctrl and Alt, arrows
//   with hold-to-repeat, paste, common shell characters);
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
  function restoreFontSize() {
    var size = parseInt(localStorage.getItem(FONT_KEY), 10);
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
        var first = ev.data instanceof ArrayBuffer ? new Uint8Array(ev.data, 0, 1)[0] : 0;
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

  // bindKey wires one button. preventDefault on touchstart/mousedown keeps
  // the focus (and with it the on-screen keyboard) on the terminal.
  function bindKey(button, name, bytes, repeats) {
    var timer = null;
    function stop() {
      clearTimeout(timer);
      clearInterval(timer);
      timer = null;
      button.classList.remove('webterm-held');
    }
    function start(ev) {
      ev.preventDefault();
      stop();
      button.classList.add('webterm-held');
      press(name, bytes);
      if (!repeats) { return; }
      timer = setTimeout(function () {
        timer = setInterval(function () { press(name, bytes); }, 70);
      }, 400);
    }
    button.addEventListener('touchstart', start, { passive: false });
    button.addEventListener('mousedown', start);
    ['touchend', 'touchcancel', 'mouseup', 'mouseleave'].forEach(function (type) {
      button.addEventListener(type, stop);
    });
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
      bindKey(button, key[0], key[1], key[2]);
      bar.appendChild(button);
    });
    document.body.appendChild(bar);
  }

  // The page is as high as the visible area: with the keyboard open that
  // is less than the layout viewport on iOS. The page itself must not be
  // scrolled up behind the keyboard either.
  function followViewport() {
    var vv = window.visualViewport;
    if (!vv) { return; }
    function apply() {
      document.documentElement.style.setProperty('--webterm-h', vv.height + 'px');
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
    localStorage.setItem(FONT_KEY, String(size));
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
