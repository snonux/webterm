"""Tests for image/webterm-session against a private tmux server.

TMUX_TMPDIR points tmux at a socket of its own, so the tests never see
or touch the sessions of whoever runs them.
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / 'image' / 'webterm-session'


@unittest.skipUnless(shutil.which('tmux'), 'needs tmux')
class Session(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.env = {k: v for k, v in os.environ.items() if k != 'TMUX'}
        self.env.update(TMUX_TMPDIR=tmp.name, WEBTERM_SESSION_SHELL='/bin/sh')
        self.addCleanup(lambda: self.tmux('kill-server'))

    def tmux(self, *args):
        return subprocess.run(['tmux', *args], env=self.env, capture_output=True, text=True)

    def api(self, *args):
        """Runs one request; returns (exit status, decoded reply)."""
        done = subprocess.run(['sh', str(SCRIPT), *args], env=self.env,
                              capture_output=True, text=True, stdin=subprocess.DEVNULL)
        lines = [ln for ln in done.stdout.splitlines() if ln.startswith('WEBTERM-API:')]
        self.assertEqual(len(lines), 1, done.stdout + done.stderr)
        return done.returncode, json.loads(lines[0][len('WEBTERM-API:'):])

    def test_info(self):
        self.assertEqual(self.api('info'), (0, {'ok': True, 'api': 1, 'sessions': True}))

    def test_list_without_a_tmux_server_is_empty(self):
        self.assertEqual(self.api('list'), (0, {'ok': True, 'sessions': []}))

    def test_list_names_sessions_and_skips_unsafe_names(self):
        self.tmux('new-session', '-d', '-s', 'main')
        self.tmux('new-session', '-d', '-s', 'work-2')
        self.tmux('new-session', '-d', '-s', 'has "quote')
        _status, reply = self.api('list')
        self.assertEqual([s['name'] for s in reply['sessions']], ['main', 'work-2'])
        self.assertEqual(reply['sessions'][0]['windows'], 1)
        self.assertGreater(reply['sessions'][0]['created'], 1_000_000_000)

    def test_kill_ends_exactly_that_session(self):
        self.tmux('new-session', '-d', '-s', 'main')
        self.tmux('new-session', '-d', '-s', 'main2')
        self.assertEqual(self.api('kill', 'main'), (0, {'ok': True}))
        _status, reply = self.api('list')
        self.assertEqual([s['name'] for s in reply['sessions']], ['main2'])
        # "mai" is a prefix of main2: it must not match.
        self.assertEqual(self.api('kill', 'mai')[1], {'ok': False, 'error': 'no such session'})

    def test_bad_names_and_unknown_requests_run_nothing(self):
        marker = Path(self.env['TMUX_TMPDIR']) / 'pwned'
        for args in (('attach', 'a;touch %s' % marker), ('attach', '$(touch %s)' % marker),
                     ('kill', '../x'), ('attach', 'x' * 33), ('attach',),
                     ('sh', '-c', 'touch %s' % marker), ('--help',)):
            status, reply = self.api(*args)
            self.assertEqual((status, reply['ok']), (2, False), args)
        self.assertFalse(marker.exists())
        self.assertEqual(self.api('list')[1]['sessions'], [])

    def test_no_argument_runs_the_shell(self):
        done = subprocess.run(['sh', str(SCRIPT)], env=dict(self.env, WEBTERM_SESSION_SHELL='/bin/echo'),
                              capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stdout), (0, '\n'))

    def test_attach_creates_the_session_with_the_shell_and_mouse(self):
        # tmux needs a terminal to attach: script(1) provides one.
        if not shutil.which('script'):
            self.skipTest('needs script(1)')
        cmd = 'sh %s attach made mouse' % SCRIPT
        proc = subprocess.Popen(['script', '-qec', cmd, '/dev/null'], env=self.env,
                                stdin=subprocess.PIPE, stdout=subprocess.DEVNULL)
        self.addCleanup(proc.kill)
        for _ in range(50):
            if self.api('list')[1]['sessions']:
                break
            subprocess.run(['sleep', '0.1'])
        self.assertEqual([s['name'] for s in self.api('list')[1]['sessions']], ['made'])
        self.assertEqual(self.tmux('show-options', '-t', 'made', '-v', 'mouse').stdout.strip(), 'on')
        shell = self.tmux('show-options', '-g', '-v', 'default-shell').stdout.strip()
        self.assertEqual(shell, '/bin/sh')


    def on_terminal(self, *args):
        """Starts a request on a terminal of its own, as ttyd runs it;
        script -e passes the request's exit status on."""
        if not shutil.which('script'):
            self.skipTest('needs script(1)')
        cmd = ' '.join(['sh', str(SCRIPT), *args])
        proc = subprocess.Popen(['script', '-qec', cmd, '/dev/null'],
                                env=dict(self.env, WEBTERM_API_LINGER='0'),
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(proc.kill)
        return proc

    def test_under_ttyd_a_refused_request_still_ends_cleanly(self):
        # ttyd turns a failing program into an abnormal close, which a
        # client takes for a lost link and answers by connecting again.
        proc = self.on_terminal('attach', "'a;b'")
        out, _ = proc.communicate(timeout=10)
        self.assertIn('"error":"bad session name"', out)
        self.assertEqual(proc.returncode, 0)

    def test_under_ttyd_a_killed_tmux_server_ends_the_session_cleanly(self):
        proc = self.on_terminal('attach', 'gone')
        for _ in range(50):
            if self.api('list')[1]['sessions']:
                break
            subprocess.run(['sleep', '0.1'])
        self.tmux('kill-server')
        self.assertEqual(proc.wait(timeout=10), 0)


if __name__ == '__main__':
    unittest.main()
