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
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'tools'))
import screenshot  # noqa: E402  (the DevTools client lives there)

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


class CDP(screenshot.CDP):
    """The DevTools client, accepting dialogs while it waits for a reply.

    ttyd asks before leaving a page that was touched. Nobody can answer
    that dialog in a headless browser, and Page.navigate would never return.
    """

    def call(self, method, **params):
        self.next_id += 1
        mine = self.next_id
        self.send(mine, method, params)
        while True:
            _op, data = screenshot.e2e.read_frame(self.ss, self.buf)
            reply = json.loads(data)
            if reply.get('id') == mine:
                return reply.get('result', {})
            if reply.get('method') == 'Page.javascriptDialogOpening':
                self.next_id += 1
                self.send(self.next_id, 'Page.handleJavaScriptDialog', dict(accept=True))

    def send(self, msg_id, method, params):
        msg = {'id': msg_id, 'method': method, 'params': params}
        self.ss.sendall(screenshot.e2e.encode_frame(1, json.dumps(msg).encode()))


class Browser:
    """One headless Chrome on URL with the given device metrics."""

    def __init__(self, metrics):
        profile = tempfile.mkdtemp(prefix='webterm-client-')
        self.chrome = subprocess.Popen(
            [os.environ.get('CHROME', 'google-chrome'), '--headless=new',
             '--remote-debugging-port=%d' % screenshot.CDP_PORT,
             '--user-data-dir=' + profile, '--hide-scrollbars', 'about:blank'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.cdp = CDP(screenshot.page_ws_path())
        self.cdp.call('Page.enable')  # dialog events
        self.cdp.call('Emulation.setDeviceMetricsOverride', **metrics)
        if metrics['mobile']:
            self.cdp.call('Emulation.setTouchEmulationEnabled', enabled=True, maxTouchPoints=5)
        try:
            self.load()
        except BaseException:
            self.close()  # setUpClass failed: tearDownClass will not run
            raise

    def load(self):
        """(Re)loads the page and waits for a shell prompt."""
        self.cdp.call('Page.navigate', url=page_url())
        self.wait(lambda: self.js('!!window.term') and self.screen().strip(), 'a prompt')
        self.js('term.focus()')  # headless Chrome does not focus the page itself

    def close(self):
        self.chrome.terminate()
        self.chrome.wait()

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

    def tap_key(self, label):
        """Taps the key bar button with this label."""
        box = self.js(
            '(() => { const b = [...document.querySelectorAll("#webterm-keys button")]'
            '.find(b => b.textContent === %s); if (!b) return null;'
            'b.scrollIntoView({inline: "center"}); const r = b.getBoundingClientRect();'
            'return [r.x + r.width / 2, r.y + r.height / 2]; })()' % json.dumps(label))
        assert box, 'no key ' + label
        self.touch('touchStart', [box])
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
        b.wait(lambda: '300' in b.screen(), 'seq')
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


if __name__ == '__main__':
    unittest.main()
