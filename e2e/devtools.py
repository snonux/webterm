"""A minimal Chrome DevTools client for the browser checks and the screenshot.

Standard library only, like webterm_e2e.py, whose websocket framing it
reuses. Chrome is started headless on a free loopback port with a
throwaway profile, so two runs (a check and a screenshot, two checks) do
not collide, and the profile is removed afterwards.
"""
import base64
import json
import os
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.request

import webterm_e2e as e2e


def free_port():
    """A loopback TCP port nothing listens on right now."""
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


class CDP:
    """One DevTools websocket to a page: synchronous calls, events skipped.

    A JavaScript dialog is accepted while waiting for a reply (after
    Page.enable): ttyd asks before leaving a page that was touched, nobody
    can answer that in a headless browser, and Page.navigate would never
    return.
    """

    def __init__(self, port):
        self.port = port
        path = self.page_path()  # also waits until Chrome listens
        self.ss = e2e.Target('http://127.0.0.1:%d' % port).connect()
        key = base64.b64encode(os.urandom(16)).decode()
        self.ss.sendall((
            'GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n'
            'Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n'
            'Sec-WebSocket-Version: 13\r\n\r\n' % (path, port, key)).encode())
        _head, rest = e2e.read_head(self.ss, bytearray(), 'DevTools upgrade')
        self.buf = bytearray(rest)
        self.next_id = 0

    def page_path(self):
        """Waits for Chrome's DevTools endpoint; returns the page's ws path."""
        for _ in range(50):
            try:
                tabs = json.load(urllib.request.urlopen('http://127.0.0.1:%d/json' % self.port))
                page = [t for t in tabs if t['type'] == 'page'][0]
                return page['webSocketDebuggerUrl'].split(str(self.port), 1)[1]
            except (OSError, IndexError, ValueError):
                time.sleep(0.2)
        raise SystemExit('devtools: Chrome DevTools did not come up')

    def send(self, msg_id, method, params):
        msg = {'id': msg_id, 'method': method, 'params': params}
        self.ss.sendall(e2e.encode_frame(1, json.dumps(msg).encode()))

    def call(self, method, **params):
        """Sends one command and returns its result."""
        self.next_id += 1
        mine = self.next_id
        self.send(mine, method, params)
        while True:
            _op, data = e2e.read_frame(self.ss, self.buf)
            reply = json.loads(data)
            if reply.get('id') == mine:
                return reply.get('result', {})
            if reply.get('method') == 'Page.javascriptDialogOpening':
                self.next_id += 1
                self.send(self.next_id, 'Page.handleJavaScriptDialog', dict(accept=True))

    def type_line(self, text):
        """Types text and presses Enter in the focused terminal."""
        self.call('Input.insertText', text=text)
        for kind in ('rawKeyDown', 'char', 'keyUp'):
            event = dict(type=kind, key='Enter', code='Enter', windowsVirtualKeyCode=13)
            if kind == 'char':
                event['text'] = '\r'
            self.call('Input.dispatchKeyEvent', **event)

    def screenshot(self):
        """The page as PNG bytes."""
        return base64.b64decode(self.call('Page.captureScreenshot', format='png')['data'])


class Chrome:
    """A headless Chrome ($CHROME or google-chrome) and its DevTools client."""

    def __init__(self, url='about:blank', *flags):
        self.profile = tempfile.mkdtemp(prefix='webterm-chrome-')
        port = free_port()
        self.process = subprocess.Popen(
            [os.environ.get('CHROME', 'google-chrome'), '--headless=new',
             '--remote-debugging-port=%d' % port, '--user-data-dir=' + self.profile,
             '--hide-scrollbars', *flags, url],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            self.cdp = CDP(port)
        except BaseException:
            self.close()
            raise

    def close(self):
        """Stops Chrome and removes its profile."""
        self.process.terminate()
        self.process.wait()
        shutil.rmtree(self.profile, ignore_errors=True)
