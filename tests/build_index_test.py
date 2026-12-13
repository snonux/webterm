"""Tests for image/webterm-build-index: the page ttyd serves (no ttyd needed).

WEBTERM_TTYD_PAGE stands in for the page the script would otherwise fetch
from a running ttyd.
"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / 'image' / 'webterm-build-index'
CLIENT = ROOT / 'image' / 'client'
# Like ttyd's page: one line, a control byte and a second </head> inside
# its script.
PAGE = b'<html><head><title>t</title></head><body><script>x="\x01</head>"</script></body></html>'


def build(page, client=CLIENT):
    """Runs the script on page; returns (exit status, output bytes or None)."""
    with tempfile.TemporaryDirectory() as tmp:
        src, out = Path(tmp, 'ttyd.html'), Path(tmp, 'out', 'index.html')
        src.write_bytes(page)
        env = dict(os.environ, WEBTERM_TTYD_PAGE=str(src))
        done = subprocess.run(['sh', str(SCRIPT), str(client), str(out)],
                              env=env, capture_output=True)
        return done.returncode, out.read_bytes() if out.exists() else None


class BuildIndex(unittest.TestCase):
    def test_additions_go_before_the_first_head_end(self):
        status, out = build(PAGE)
        self.assertEqual(status, 0)
        before, after = PAGE.split(b'</head>', 1)
        self.assertTrue(out.startswith(before))
        self.assertTrue(out.endswith(b'</head>' + after))
        added = out[len(before):len(out) - len(after) - len(b'</head>')]
        self.assertEqual(added, (CLIENT / 'head.html').read_bytes() + b'<script>\n'
                         + (CLIENT / 'webterm.js').read_bytes() + b'</script>\n')

    def test_script_cannot_end_its_own_tag(self):
        # "</script" inside webterm.js would cut the inline script short.
        self.assertNotIn(b'</script', (CLIENT / 'webterm.js').read_bytes().lower())

    def test_page_without_head_is_refused(self):
        status, out = build(b'<html><body>no head</body></html>')
        self.assertNotEqual(status, 0)
        self.assertIsNone(out)

    def test_missing_client_files_are_refused(self):
        with tempfile.TemporaryDirectory() as empty:
            status, out = build(PAGE, client=empty)
        self.assertNotEqual(status, 0)
        self.assertIsNone(out)


if __name__ == '__main__':
    unittest.main()
