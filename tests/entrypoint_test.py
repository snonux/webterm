"""Tests for image/webterm-entrypoint with a stub ttyd (no container).

The entrypoint ends in `exec ttyd ...`; a stub named ttyd on PATH records
its arguments instead. HOME is a temp directory, the dotfiles repository
a local git repository.
"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / 'image' / 'webterm-entrypoint'
STUB = '#!/bin/sh\nprintf "%s\\n" "$@" > "$TTYD_ARGS_FILE"\n'


class Box:
    """A temp HOME, a stub ttyd and a helper to run the entrypoint."""

    def __init__(self, tmp):
        self.tmp = Path(tmp)
        self.home = self.tmp / 'home'
        self.home.mkdir()
        bindir = self.tmp / 'bin'
        bindir.mkdir()
        (bindir / 'ttyd').write_text(STUB)
        (bindir / 'ttyd').chmod(0o755)
        self.args_file = self.tmp / 'ttyd-args'
        self.env = dict(os.environ, HOME=str(self.home), TTYD_ARGS_FILE=str(self.args_file),
                        PATH='%s:%s' % (bindir, os.environ['PATH']),
                        WEBTERM_HOME_SKEL=str(self.tmp / 'no-skel'), WEBTERM_INDEX='',
                        WEBTERM_SHELL='/bin/sh', WEBTERM_SESSIONS='false',
                        WEBTERM_CHECK_ORIGIN='false', WEBTERM_INIT='')

    def run(self, *args, **env):
        """Runs the entrypoint; returns (exit status, ttyd arguments or None).
        A variable given as None is unset."""
        merged = {k: v for k, v in dict(self.env, **env).items() if v is not None}
        done = subprocess.run(['sh', str(SCRIPT), *args], env=merged,
                              capture_output=True, text=True)
        ttyd = self.args_file.read_text().split('\n')[:-1] if self.args_file.exists() else None
        return done, ttyd

    def dotfiles_repo(self):
        """A local repository with one commit; returns its path."""
        repo = self.tmp / 'dotfiles.git'
        git = ['git', '-c', 'user.name=t', '-c', 'user.email=t@example.org',
               '-c', 'init.defaultBranch=main']
        subprocess.run(git + ['init', '-q', str(repo)], check=True)
        (repo / 'rc').write_text('hello\n')
        subprocess.run(git + ['-C', str(repo), 'add', 'rc'], check=True)
        subprocess.run(git + ['-C', str(repo), 'commit', '-q', '-m', 'one'], check=True)
        return repo


class Entrypoint(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.box = Box(tmp.name)

    def test_ttyd_arguments(self):
        done, ttyd = self.box.run(WEBTERM_PORT='7000', WEBTERM_TTYD_ARGS='-t fontSize=17')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(ttyd, ['-W', '-i', '0.0.0.0', '-p', '7000', '-t', 'fontSize=17', '/bin/sh'])

    def test_sessions_run_the_wrapper_with_url_arguments(self):
        wrapper = self.box.tmp / 'bin' / 'webterm-session'
        wrapper.write_text('#!/bin/sh\n')
        wrapper.chmod(0o755)
        _done, ttyd = self.box.run(WEBTERM_SESSIONS='true')
        self.assertEqual(ttyd, ['-W', '-i', '0.0.0.0', '-p', '7681', '-a', 'webterm-session'])

    def test_sessions_without_the_wrapper_fall_back_to_the_shell(self):
        _done, ttyd = self.box.run(WEBTERM_SESSIONS='true')
        self.assertEqual(ttyd[-1], '/bin/sh')
        self.assertNotIn('-a', ttyd)

    def test_websockets_from_other_origins_are_refused_by_default(self):
        _done, ttyd = self.box.run(WEBTERM_CHECK_ORIGIN=None)
        self.assertEqual(ttyd, ['-W', '-i', '0.0.0.0', '-p', '7681', '-O', '/bin/sh'])

    def test_the_origin_check_can_be_turned_off(self):
        _done, ttyd = self.box.run(WEBTERM_CHECK_ORIGIN='false')
        self.assertNotIn('-O', ttyd)

    def test_ttyd_runs_under_tini_when_the_image_has_it(self):
        # ttyd is process 1 in a container and does not reap processes it
        # did not start (tmux servers, orphaned clients): tini does.
        tini = self.box.tmp / 'bin' / 'tini'
        tini.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$TINI_ARGS_FILE"\n[ "$1" = -- ] && shift\nexec "$@"\n')
        tini.chmod(0o755)
        seen = self.box.tmp / 'tini-args'
        done, ttyd = self.box.run(TINI_ARGS_FILE=str(seen), WEBTERM_INIT=None)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(seen.read_text().split('\n')[:2], ['--', 'ttyd'])
        self.assertEqual(ttyd, ['-W', '-i', '0.0.0.0', '-p', '7681', '/bin/sh'])

    def test_a_missing_init_is_not_fatal(self):
        done, ttyd = self.box.run(WEBTERM_INIT='no-such-init')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(ttyd[-1], '/bin/sh')

    def test_index_is_served_with_dash_i(self):
        index = self.box.tmp / 'index.html'
        index.write_text('<html></html>')
        _done, ttyd = self.box.run(WEBTERM_INDEX=str(index))
        self.assertEqual(ttyd[4:7], ['7681', '-I', str(index)])

    def test_missing_index_is_fatal(self):
        done, ttyd = self.box.run(WEBTERM_INDEX=str(self.box.tmp / 'nope.html'))
        self.assertNotEqual(done.returncode, 0)
        self.assertIsNone(ttyd)

    def test_container_arguments_do_not_reach_ttyd(self):
        _done, ttyd = self.box.run('--credential', 'x:y')
        self.assertNotIn('--credential', ttyd)

    def test_skeleton_is_copied_but_never_over_newer_files(self):
        skel = self.box.tmp / 'skel'
        skel.mkdir()
        (skel / 'tool').write_text('from image\n')
        (skel / 'config').write_text('image default\n')
        mine = self.box.home / 'config'
        mine.write_text('my edit\n')
        os.utime(skel / 'config', (1, 1))  # the image's copy is older
        done, _ttyd = self.box.run(WEBTERM_HOME_SKEL=str(skel))
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual((self.box.home / 'tool').read_text(), 'from image\n')
        self.assertEqual(mine.read_text(), 'my edit\n')

    def test_dotfiles_are_cloned_then_fast_forwarded(self):
        repo = self.box.dotfiles_repo()
        done, ttyd = self.box.run(WEBTERM_DOTFILES_URL=str(repo))
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual((self.box.home / 'dotfiles' / 'rc').read_text(), 'hello\n')
        self.assertIsNotNone(ttyd)
        (repo / 'rc').write_text('newer\n')
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.org',
                        '-C', str(repo), 'commit', '-q', '-am', 'two'], check=True)
        self.box.run(WEBTERM_DOTFILES_URL=str(repo))
        self.assertEqual((self.box.home / 'dotfiles' / 'rc').read_text(), 'newer\n')

    def test_a_directory_that_is_not_a_checkout_is_never_deleted(self):
        # A persistent home: WEBTERM_DOTFILES_DIR names a directory with
        # someone's files in it and no .git. The start must fail, loudly,
        # with the files still there.
        repo = self.box.dotfiles_repo()
        work = self.box.home / 'work'
        work.mkdir()
        (work / 'thesis.txt').write_text('years of work\n')
        done, ttyd = self.box.run(WEBTERM_DOTFILES_URL=str(repo), WEBTERM_DOTFILES_DIR=str(work))
        self.assertEqual((work / 'thesis.txt').read_text(), 'years of work\n')
        self.assertNotEqual(done.returncode, 0)
        self.assertIsNone(ttyd)

    def test_an_empty_checkout_directory_is_cloned_into(self):
        repo = self.box.dotfiles_repo()
        (self.box.home / 'dotfiles').mkdir()
        done, _ttyd = self.box.run(WEBTERM_DOTFILES_URL=str(repo))
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertTrue((self.box.home / 'dotfiles' / 'rc').exists())

    def test_failing_setup_stops_before_ttyd(self):
        done, ttyd = self.box.run(WEBTERM_SETUP='exit 3')
        self.assertNotEqual(done.returncode, 0)
        self.assertIsNone(ttyd)


if __name__ == '__main__':
    unittest.main()
