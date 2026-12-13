#!/usr/bin/env python3
"""Regenerates assets/screenshot.png from a running local webterm.

It starts headless Chrome on the terminal URL, types a few commands
through the DevTools protocol (so they really run in the shell), and
captures the page. Headless Chrome has no window UI, so the same browser
then renders a drawn browser frame (tab, toolbar, address bar) around that
capture and saves the result as a PNG with a transparent margin. The
websocket client is the one in e2e/webterm_e2e.py.

    just run          # in another terminal: local webterm on :17681
    just screenshot   # writes assets/screenshot.png

argv: terminal URL, output PNG, and optionally the address to show in the
address bar (default: the terminal URL's host). The address is only
painted: it lets the picture show a deployment-like name without
publishing a real one. Needs google-chrome (or $CHROME).
"""
import base64
import html as htmllib
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'e2e'))
import webterm_e2e as e2e  # noqa: E402

CDP_PORT = 9333
HERE = os.path.dirname(os.path.abspath(__file__))
FRAME_HTML = os.path.join(HERE, 'browser-frame.html')
LOGO = os.path.join(HERE, '..', 'assets', 'logo.svg')
MARGIN = 24  # transparent border around the window, room for its shadow
CHROME_BAR = 84  # tab strip + toolbar height in browser-frame.html
COMMANDS = [
    'uname -srm',
    'id',
    'ttyd --version; fish --version; tmux -V',
    'sudo -n whoami',
    'ls /usr/share/licenses/ttyd/',
    'set_color green; echo "hello from your browser 👋"; set_color normal',
]


def page_ws_path():
    """Waits for Chrome's DevTools endpoint; returns the page's ws path."""
    for _ in range(50):
        try:
            url = 'http://127.0.0.1:%d/json' % CDP_PORT
            tabs = json.load(urllib.request.urlopen(url))
            page = [t for t in tabs if t['type'] == 'page'][0]
            return page['webSocketDebuggerUrl'].split(str(CDP_PORT), 1)[1]
        except (OSError, IndexError, ValueError):
            time.sleep(0.2)
    raise SystemExit('screenshot: Chrome DevTools did not come up')


class CDP:
    """A minimal DevTools client: one websocket, synchronous calls."""

    def __init__(self, path):
        self.ss = e2e.Target('http://127.0.0.1:%d' % CDP_PORT).connect()
        key = base64.b64encode(os.urandom(16)).decode()
        self.ss.sendall((
            'GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n'
            'Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n'
            'Sec-WebSocket-Version: 13\r\n\r\n' % (path, CDP_PORT, key)).encode())
        _head, rest = e2e.read_head(self.ss, bytearray(), 'DevTools upgrade')
        self.buf = bytearray(rest)
        self.next_id = 0

    def call(self, method, **params):
        """Sends one command and returns its result, skipping events."""
        self.next_id += 1
        msg = {'id': self.next_id, 'method': method, 'params': params}
        self.ss.sendall(e2e.encode_frame(1, json.dumps(msg).encode()))
        while True:
            _op, data = e2e.read_frame(self.ss, self.buf)
            reply = json.loads(data)
            if reply.get('id') == self.next_id:
                return reply.get('result', {})

    def type_line(self, text):
        """Types text and presses Enter in the focused terminal."""
        self.call('Input.insertText', text=text)
        for kind in ('rawKeyDown', 'char', 'keyUp'):
            event = dict(type=kind, key='Enter', code='Enter', windowsVirtualKeyCode=13)
            if kind == 'char':
                event['text'] = '\r'
            self.call('Input.dispatchKeyEvent', **event)


def capture_terminal(cdp):
    """Clicks into the terminal, runs COMMANDS and returns the page PNG."""
    time.sleep(3)  # let xterm.js connect and fish draw its prompt
    for kind in ('mousePressed', 'mouseReleased'):
        cdp.call('Input.dispatchMouseEvent', type=kind, x=500, y=300,
                 button='left', clickCount=1)
    for cmd in COMMANDS:
        cdp.type_line(cmd)
        time.sleep(1.2)
    time.sleep(1.5)
    return base64.b64decode(cdp.call('Page.captureScreenshot', format='png')['data'])


def png_size(png):
    """Width and height from a PNG's IHDR chunk."""
    return int.from_bytes(png[16:20], 'big'), int.from_bytes(png[20:24], 'big')


def frame_page(png, title, address):
    """Returns the browser frame HTML filled with this capture."""
    with open(FRAME_HTML) as fh:
        html = fh.read()
    with open(LOGO, 'rb') as fh:
        logo = 'data:image/svg+xml;base64,' + base64.b64encode(fh.read()).decode()
    shot = 'data:image/png;base64,' + base64.b64encode(png).decode()
    # Images are data URIs: the page sits in a temp dir, away from assets/.
    values = (('TITLE', htmllib.escape(title)), ('ADDRESS', htmllib.escape(address)),
              ('LOGO', logo), ('SHOT', shot))
    for key, value in values:
        html = html.replace('{{%s}}' % key, value)
    return html


def render_frame(cdp, png, title, address):
    """Renders the framed capture at its exact size, transparent outside."""
    width, height = png_size(png)
    cdp.call('Emulation.setDeviceMetricsOverride', mobile=False,
             deviceScaleFactor=1, width=width + 2 * MARGIN,
             height=height + CHROME_BAR + 2 * MARGIN)
    cdp.call('Emulation.setDefaultBackgroundColorOverride',
             color=dict(r=0, g=0, b=0, a=0))
    # Replace the terminal document in place: navigating the tab to a file://
    # URL swaps renderer processes and stalls this DevTools connection.
    frame_id = cdp.call('Page.getFrameTree')['frameTree']['frame']['id']
    cdp.call('Page.setDocumentContent', frameId=frame_id,
             html=frame_page(png, title, address))
    time.sleep(1.5)  # wait for the data-URI images, layout and fonts
    return base64.b64decode(cdp.call('Page.captureScreenshot', format='png')['data'])


def main(url, out, address=None):
    profile = tempfile.mkdtemp(prefix='webterm-shot-')
    address = address or urllib.parse.urlsplit(url).netloc
    chrome = subprocess.Popen(
        [os.environ.get('CHROME', 'google-chrome'), '--headless=new',
         '--remote-debugging-port=%d' % CDP_PORT, '--user-data-dir=' + profile,
         '--window-size=1100,640', '--hide-scrollbars', url],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        cdp = CDP(page_ws_path())
        png = capture_terminal(cdp)
        title = cdp.call('Runtime.evaluate', expression='document.title',
                         returnByValue=True)['result'].get('value') or 'webterm'
        with open(out, 'wb') as fh:
            fh.write(render_frame(cdp, png, title, address))
        print('screenshot: wrote', out)
    finally:
        chrome.terminate()


if __name__ == '__main__':
    main(*sys.argv[1:4])
