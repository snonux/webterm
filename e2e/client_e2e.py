#!/usr/bin/env python3
"""Browser check of the webterm page: phone and desktop, in headless Chrome.

webterm_e2e.py speaks ttyd's protocol and never loads the page, so it
cannot see what image/client/ adds. This check loads the page in Chrome
through the DevTools protocol, once emulating a phone (touch, 390x844) and
once as a desktop window, and asserts what a user would notice: readable
width, the key bar and what its keys send, refit without a window resize,
swipe scrolling in a full-screen program, pinch font size.

    just run            # local webterm on :17681, no auth
    just e2e-client     # this file

$WEBTERM_URL overrides the address; $WEBTERM_BASIC_AUTH (user:password) is
put into the URL so Chrome logs in to a deployed instance. Needs google-chrome
(or $CHROME).
"""
import json
import os
import time
import unittest
import urllib.parse

import devtools

URL = os.environ.get('WEBTERM_URL', 'http://127.0.0.1:17681/')
PHONE = dict(width=390, height=844, deviceScaleFactor=3, mobile=True)
DESKTOP = dict(width=1280, height=800, deviceScaleFactor=1, mobile=False)


def page_url():
    """URL with $WEBTERM_BASIC_AUTH as its user:password part.

    Chrome then answers the basic-auth challenge itself and keeps using
    the credentials for the page's own requests, the websocket included.
    An Authorization header set through DevTools is not sent on the
    websocket handshake.
    """
    auth = os.environ.get('WEBTERM_BASIC_AUTH')
    if not auth:
        return URL
    user, _, secret = auth.partition(':')
    parts = urllib.parse.urlsplit(URL)
    userinfo = '%s:%s' % (urllib.parse.quote(user, safe=''), urllib.parse.quote(secret, safe=''))
    return urllib.parse.urlunsplit(parts._replace(netloc=userinfo + '@' + parts.netloc))


class Browser:
    """One headless Chrome on URL with the given device metrics."""

    def __init__(self, metrics, query=''):
        self.query = query  # e.g. '?arg=attach&arg=main', see webterm-session
        self.chrome = devtools.Chrome()
        self.cdp = self.chrome.cdp
        try:
            self.cdp.call('Page.enable')  # dialog events, see devtools.CDP
            self.cdp.call('Emulation.setDeviceMetricsOverride', **metrics)
            if metrics['mobile']:
                self.cdp.call('Emulation.setTouchEmulationEnabled', enabled=True, maxTouchPoints=5)
            self.load()
        except BaseException:
            self.close()  # setUpClass failed: tearDownClass will not run
            raise

    def load(self):
        """(Re)loads the page and waits for a shell prompt."""
        self.cdp.call('Page.navigate', url=page_url() + self.query)
        self.wait(lambda: self.js('!!window.term') and self.screen().strip(), 'a prompt')
        self.js('term.focus()')  # headless Chrome does not focus the page itself

    def close(self):
        self.chrome.close()

    def js(self, expression):
        result = self.cdp.call('Runtime.evaluate', expression=expression, returnByValue=True)
        return result.get('result', {}).get('value')

    def wait(self, cond, what, timeout=15):
        end = time.time() + timeout
        while time.time() < end:
            value = cond()
            if value:
                return value
            time.sleep(0.2)
        raise AssertionError('timed out waiting for ' + what)

    def screen(self):
        """The visible terminal text, one line per row."""
        return self.js(
            '(() => { const b = term.buffer.active, out = [];'
            'for (let i = 0; i < term.rows; i++)'
            ' out.push(b.getLine(b.viewportY + i).translateToString(true));'
            'return out.join("\\n"); })()') or ''

    def touch(self, kind, points):
        self.cdp.call('Input.dispatchTouchEvent', type=kind,
                      touchPoints=[dict(x=x, y=y, id=i) for i, (x, y) in enumerate(points)])

    def key_box(self, label):
        """Scrolls the key bar button with this label into view; its centre."""
        box = self.js(
            '(() => { const b = [...document.querySelectorAll("#webterm-keys button")]'
            '.find(b => b.textContent === %s); if (!b) return null;'
            'b.scrollIntoView({inline: "center"}); const r = b.getBoundingClientRect();'
            'return [r.x + r.width / 2, r.y + r.height / 2]; })()' % json.dumps(label))
        assert box, 'no key ' + label
        return box

    def tap_key(self, label):
        """Taps the key bar button with this label."""
        self.touch('touchStart', [self.key_box(label)])
        self.touch('touchEnd', [])

    def type(self, text):
        self.cdp.call('Input.insertText', text=text)

    def enter(self):
        self.cdp.type_line('')


class Phone(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.b = Browser(PHONE)

    @classmethod
    def tearDownClass(cls):
        cls.b.close()

    def test_1_layout_is_phone_wide(self):
        # Without a viewport meta Chrome lays the page out 980px wide.
        self.assertEqual(self.b.js('innerWidth'), 390)
        self.assertLess(self.b.js('term.cols'), 80)

    def test_2_key_bar_sits_below_the_terminal(self):
        box = self.b.js(
            '(() => { const k = document.getElementById("webterm-keys").getBoundingClientRect(),'
            ' t = document.getElementById("terminal-container").getBoundingClientRect();'
            'return [t.bottom, k.top, k.bottom, k.height]; })()')
        self.assertGreater(box[3], 30)
        self.assertLessEqual(box[0], box[1] + 0.5)
        self.assertLessEqual(box[2], 844.5)

    def test_3_keys_send_what_they_say(self):
        b = self.b
        # command: not an alias or function called cat. -t: Tab shows as ^I.
        b.type('echo started; command cat -vt')
        b.enter()
        # A line of its own, not the echoed command: cat is running now.
        b.wait(lambda: 'started' in b.screen().split('\n'), 'cat to start')
        b.tap_key('esc')
        b.tap_key('ctrl')
        self.assertTrue(b.js('document.querySelector(".webterm-armed") !== null'))
        b.type('a')  # the on-screen keyboard's "a", with Ctrl armed
        self.assertFalse(b.js('document.querySelector(".webterm-armed") !== null'))
        b.type('b')  # one-shot: this one is a plain b
        b.tap_key('↑')
        b.tap_key('ctrl')
        b.tap_key('→')
        b.tap_key('tab')
        b.enter()  # cat prints the line back; -t shows the Tab as ^I
        b.wait(lambda: '^[^Ab^[[A^[[1;5C^I' in b.screen().replace('\n', ''), 'the key bytes')
        b.tap_key('ctrl')
        b.type('c')
        b.wait(lambda: '^C' in b.screen(), 'Ctrl-C to end cat')

    def hold_key(self, label, seconds):
        """Keeps a finger on a key bar button for a while."""
        box = self.b.key_box(label)
        self.b.touch('touchStart', [box])
        time.sleep(seconds)
        self.b.touch('touchEnd', [])

    def test_3_modified_and_held_keys(self):
        b = self.b
        b.type('echo started2; command cat -vt')
        b.enter()
        b.wait(lambda: 'started2' in b.screen().split('\n'), 'cat to start')
        b.tap_key('alt')
        b.type('x')              # ^[x
        b.tap_key('ctrl')
        b.tap_key('pgup')        # ^[[5;5~
        b.tap_key('alt')
        b.tap_key('home')        # ^[[1;3H
        b.tap_key('end')         # ^[[F
        self.hold_key('←', 1.0)  # at 400ms, then every 70ms; none on release
        time.sleep(0.3)
        b.enter()
        want = '^[x^[[5;5~^[[1;3H^[[F'
        b.wait(lambda: want in b.screen().replace('\n', ''), 'the modified keys')
        lefts = b.screen().replace('\n', '').split(want, 1)[1].count('^[[D') // 2
        self.assertGreaterEqual(lefts, 4)   # echo and cat each show them once
        self.assertLessEqual(lefts, 12)
        b.tap_key('ctrl')
        b.type('c')

    def test_3_dragging_the_bar_scrolls_it_and_types_nothing(self):
        b = self.b
        before = b.screen()
        y = b.js('document.getElementById("webterm-keys").getBoundingClientRect().top + 20')
        b.js('document.getElementById("webterm-keys").scrollLeft = 0')
        b.touch('touchStart', [(300, y)])
        for x in range(280, 60, -20):
            b.touch('touchMove', [(x, y)])
        b.touch('touchEnd', [])
        b.wait(lambda: b.js('document.getElementById("webterm-keys").scrollLeft') > 50,
               'the bar to scroll')
        time.sleep(0.6)  # longer than the hold-to-repeat delay
        self.assertEqual(b.screen(), before)

    def test_4_page_height_follows_the_visible_area(self):
        b = self.b
        rows = b.js('term.rows')
        # What webterm.js does when an on-screen keyboard leaves 500px.
        b.js('document.documentElement.style.setProperty("--webterm-h", "500px")')
        b.wait(lambda: b.js('term.rows') < rows, 'fewer rows above the keyboard')
        bottom = b.js('document.getElementById("webterm-keys").getBoundingClientRect().bottom')
        self.assertLessEqual(bottom, 500.5)
        b.js('document.documentElement.style.setProperty("--webterm-h", innerHeight + "px")')
        b.wait(lambda: b.js('term.rows') == rows, 'the rows to come back')

    def test_4_viewport_height_is_followed(self):
        b = self.b
        rows = b.js('term.rows')
        # A smaller visible area, as when an on-screen keyboard opens.
        b.cdp.call('Emulation.setDeviceMetricsOverride', **dict(PHONE, height=500))
        b.wait(lambda: b.js('document.documentElement.style.getPropertyValue("--webterm-h")')
               == '500px', '--webterm-h to follow the viewport')
        b.wait(lambda: b.js('term.rows') < rows, 'fewer rows')
        b.cdp.call('Emulation.setDeviceMetricsOverride', **PHONE)
        b.wait(lambda: b.js('term.rows') == rows, 'the rows to come back')

    def test_4_refits_without_a_window_resize(self):
        b = self.b
        rows = b.js('term.rows')
        # Hiding the bar grows the terminal's box; no resize event fires.
        b.js('document.body.classList.remove("webterm-touch")')
        b.wait(lambda: b.js('term.rows') > rows, 'more rows without the key bar')
        b.js('document.body.classList.add("webterm-touch")')
        b.wait(lambda: b.js('term.rows') == rows, 'the rows to come back')

    def swipe(self, ys):
        self.b.touch('touchStart', [(200, ys[0])])
        for y in ys[1:]:
            self.b.touch('touchMove', [(200, y)])
        self.b.touch('touchEnd', [])

    def test_5_swipe_scrolls_the_scrollback(self):
        b = self.b
        b.type('seq 1 300')
        b.enter()
        # A line of its own: the echoed command also contains 300, and the
        # history is only there once seq has printed.
        b.wait(lambda: '300' in b.screen().split('\n'), 'seq')
        bottom = b.js('term.buffer.active.viewportY')
        def swiped_back():
            # Repeated: a swipe that lands while seq still prints is lost.
            self.swipe(range(200, 520, 20))  # finger down: back in history
            return b.js('term.buffer.active.viewportY') < bottom
        b.wait(swiped_back, 'the scrollback to move')
        b.js('term.scrollToBottom()')

    def test_5_swipe_scrolls_a_full_screen_program(self):
        b = self.b
        b.type('seq 1 500 | less')
        b.enter()
        b.wait(lambda: b.screen().startswith('1\n'), 'less')
        self.swipe(range(500, 180, -20))  # finger up: further down the file
        b.wait(lambda: not b.screen().startswith('1\n'), 'less to scroll')
        b.type('q')

    def test_6_pinch_sets_a_remembered_font_size(self):
        b = self.b
        size = b.js('term.options.fontSize')
        b.touch('touchStart', [(150, 300), (250, 300)])
        b.touch('touchMove', [(100, 300), (300, 300)])  # twice as far apart
        b.touch('touchEnd', [])
        self.assertEqual(b.js('term.options.fontSize'), size * 2)
        b.load()
        b.wait(lambda: b.js('term.options.fontSize') == size * 2, 'the size after a reload')
        b.js('localStorage.clear()')


class Desktop(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.b = Browser(DESKTOP)

    @classmethod
    def tearDownClass(cls):
        cls.b.close()

    def test_no_key_bar_and_full_window(self):
        b = self.b
        self.assertEqual(b.js('getComputedStyle(document.getElementById("webterm-keys")).display'), 'none')
        bottom = b.js('document.getElementById("terminal-container").getBoundingClientRect().bottom')
        self.assertAlmostEqual(bottom, 800, delta=1)
        self.assertGreater(b.js('term.cols'), 100)

    def test_typing_reaches_the_shell(self):
        b = self.b
        b.type("printf 'webterm-%d\\n' 42")  # no shell arithmetic: any shell
        b.enter()
        b.wait(lambda: 'webterm-42' in b.screen(), 'the command output')


class Sessions(unittest.TestCase):
    """?arg=attach&arg=NAME in the page URL opens a tmux session that
    outlives the page (image/webterm-session)."""

    NAME = 'e2e-web'

    @classmethod
    def setUpClass(cls):
        cls.b = Browser(DESKTOP, '?arg=attach&arg=' + cls.NAME)

    @classmethod
    def tearDownClass(cls):
        try:
            cls.b.type('tmux kill-session -t ' + cls.NAME)
            cls.b.enter()
            time.sleep(0.5)
        finally:
            cls.b.close()

    def test_url_arguments_attach_a_session_that_survives_a_reload(self):
        b = self.b
        b.wait(lambda: '[%s]' % self.NAME in b.screen(), 'the tmux status line')
        b.type("printf 'kept-%d\\n' 7")
        b.enter()
        b.wait(lambda: 'kept-7' in b.screen(), 'the command output')
        b.load()  # a new connection: tmux shows the same screen again
        b.wait(lambda: 'kept-7' in b.screen(), 'the session after a reload')


if __name__ == '__main__':
    unittest.main()
