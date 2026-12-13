#!/usr/bin/env python3
"""Regenerates assets/screenshot.png from a running local webterm.

It starts headless Chrome on the terminal URL, types a few commands
through the DevTools protocol (so they really run in the shell), and
captures the page (the DevTools client is e2e/devtools.py). Headless Chrome has no window UI, so the same browser
then renders a drawn browser frame (tab, toolbar, address bar) around that
capture and saves the result as a PNG with a transparent margin. The
websocket framing is the one in e2e/webterm_e2e.py.

    just run          # in another terminal: local webterm on :17681
    just screenshot   # writes assets/screenshot.png

argv: terminal URL, output PNG, and optionally the address to show in the
address bar (default: the terminal URL's host). The address is only
painted: it lets the picture show a deployment-like name without
publishing a real one. Needs google-chrome (or $CHROME).
"""
import base64
import html as htmllib
import os
import sys
import time
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'e2e'))
import devtools  # noqa: E402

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
    return cdp.screenshot()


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
    return cdp.screenshot()


def main(url, out, address=None):
    address = address or urllib.parse.urlsplit(url).netloc
    chrome = devtools.Chrome(url, '--window-size=1100,640')
    try:
        cdp = chrome.cdp
        png = capture_terminal(cdp)
        title = cdp.call('Runtime.evaluate', expression='document.title',
                         returnByValue=True)['result'].get('value') or 'webterm'
        with open(out, 'wb') as fh:
            fh.write(render_frame(cdp, png, title, address))
        print('screenshot: wrote', out)
    finally:
        chrome.close()


if __name__ == '__main__':
    main(*sys.argv[1:4])
