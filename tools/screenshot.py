#!/usr/bin/env python3
"""Regenerates assets/screenshot.png from a running local webterm.

It starts headless Chrome on the terminal URL, types a few commands
through the DevTools protocol (so they really run in the shell), and saves
a PNG. The websocket client is the one in e2e/webterm_e2e.py.

    just run          # in another terminal: local webterm on :17681
    just screenshot   # writes assets/screenshot.png

argv: terminal URL, output PNG. Needs google-chrome (or $CHROME).
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'e2e'))
import webterm_e2e as e2e  # noqa: E402

CDP_PORT = 9333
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


def main(url, out):
    profile = tempfile.mkdtemp(prefix='webterm-shot-')
    chrome = subprocess.Popen(
        [os.environ.get('CHROME', 'google-chrome'), '--headless=new',
         '--remote-debugging-port=%d' % CDP_PORT, '--user-data-dir=' + profile,
         '--window-size=1100,640', '--hide-scrollbars', url],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        cdp = CDP(page_ws_path())
        time.sleep(3)  # let xterm.js connect and fish draw its prompt
        for kind in ('mousePressed', 'mouseReleased'):
            cdp.call('Input.dispatchMouseEvent', type=kind, x=500, y=300,
                     button='left', clickCount=1)
        for cmd in COMMANDS:
            cdp.type_line(cmd)
            time.sleep(1.2)
        time.sleep(1.5)
        shot = cdp.call('Page.captureScreenshot', format='png')
        with open(out, 'wb') as fh:
            fh.write(base64.b64decode(shot['data']))
        print('screenshot: wrote', out)
    finally:
        chrome.terminate()


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
