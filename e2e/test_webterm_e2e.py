"""Unit tests for the protocol helpers in webterm_e2e.py (no network)."""
import socket
import unittest

import webterm_e2e as e2e


class FakeSocket:
    """Serves preset bytes to recv(), like a socket that already has data."""

    def __init__(self, data):
        self.data = bytearray(data)
        self.closed = False

    def close(self):
        self.closed = True

    def recv(self, n):
        out = bytes(self.data[:n])
        del self.data[:n]
        return out


class StallingSocket(FakeSocket):
    """Times out once after `first` bytes, like a frame split by a stall."""

    def __init__(self, data, first):
        super().__init__(data)
        self.first, self.stalled = first, False

    def recv(self, n):
        if not self.stalled and self.first == 0:
            self.stalled = True
            raise socket.timeout()
        if not self.stalled:
            n = min(n, self.first)
            self.first -= n
        return super().recv(n)


def server_frame(opcode, payload):
    """An unmasked server frame, as ttyd sends them."""
    assert len(payload) < 126
    return bytes([0x80 | opcode, len(payload)]) + payload


class Frames(unittest.TestCase):
    def test_round_trip_masked(self):
        for size in (5, 300, 70000):
            payload = bytes(range(256)) * (size // 256) + b'x' * (size % 256)
            frame = e2e.encode_frame(2, payload, mask=b'\x01\x02\x03\x04')
            opcode, data = e2e.read_frame(FakeSocket(frame), bytearray())
            self.assertEqual(opcode, 2)
            self.assertEqual(data, payload)

    def test_unmasked_server_frame(self):
        sock = FakeSocket(server_frame(2, b'0hello'))
        self.assertEqual(e2e.read_frame(sock, bytearray()), (2, b'0hello'))

    def test_timeout_inside_a_frame_keeps_the_stream_intact(self):
        # The session reads with a 1s timeout. A frame whose payload
        # arrives after it must still be read whole on the next call.
        frames = server_frame(2, b'0hello') + server_frame(2, b'0world')
        sock, buf = StallingSocket(frames, first=4), bytearray()
        with self.assertRaises(socket.timeout):
            e2e.read_frame(sock, buf)
        self.assertEqual(e2e.read_frame(sock, buf), (2, b'0hello'))
        self.assertEqual(e2e.read_frame(sock, buf), (2, b'0world'))

    def test_short_read_fails(self):
        with self.assertRaises(e2e.CheckFailed):
            e2e.read_frame(FakeSocket(b'\x82'), bytearray())


class ProbeReplies(unittest.TestCase):
    def test_device_attributes_and_colours(self):
        probe = e2e.Probe()
        replies = probe.feed(b'\x1b[c\x1b[>c\x1b]11;?\x07text')
        self.assertEqual(replies, [b'\x1b[?1;2c', b'\x1b[>0;0;0c',
                                   b'\x1b]11;rgb:0000/0000/0000\x07'])

    def test_xtgettcap_split_across_reads(self):
        probe = e2e.Probe()
        self.assertEqual(probe.feed(b'\x1bP+q696e'), [])
        self.assertEqual(probe.feed(b'64\x1b\\'), [b'\x1bP0+r696e64\x1b\\'])

    def test_plain_strips_escapes(self):
        self.assertEqual(e2e.plain(b'\x1b[1mbold\x1b[0m \x1b]0;t\x07x'), 'bold x')


class Output(unittest.TestCase):
    def test_expectations_met(self):
        text = 'id -un; echo X\nterm\n0\n%s\n' % e2e.DONE
        e2e.check_output('h', text, ['term', '0'])

    def test_marker_in_echo_only_is_not_done(self):
        text = '$ id; echo %s' % e2e.DONE_TYPED
        with self.assertRaises(e2e.CheckFailed):
            e2e.check_output('h', text, [])

    def test_marker_is_found_inside_a_redrawn_screen(self):
        # tmux: status line and marker arrive without a line break between.
        text = 'term\n[main] 0:fish* 08:26%s\n' % e2e.DONE
        e2e.check_output('h', text, ['term'])

    def test_plain_strips_charset_selection(self):
        self.assertEqual(e2e.plain(b'a\x1b(Bb'), 'ab')

    def test_missing_expectation(self):
        with self.assertRaises(e2e.CheckFailed):
            e2e.check_output('h', 'other\n%s\n' % e2e.DONE, ['term'])


class Api(unittest.TestCase):
    def test_ws_path_carries_url_arguments(self):
        self.assertEqual(e2e.ws_path([]), '/ws')
        self.assertEqual(e2e.ws_path(['attach', 'a b']), '/ws?arg=attach&arg=a+b')

    def test_reply_is_found_between_escapes_and_other_lines(self):
        out = b'\x1b[?2004hnoise\r\nWEBTERM-API:{"ok":true,"sessions":[]}\r\n'
        self.assertEqual(e2e.api_reply(out), {'ok': True, 'sessions': []})

    def test_no_reply_and_broken_json(self):
        self.assertIsNone(e2e.api_reply(b'term@host ~> '))
        self.assertIsNone(e2e.api_reply(b'WEBTERM-API:{"ok":tr'))


class ForeignOrigin(unittest.TestCase):
    def setUp(self):
        self.real = e2e.open_ws
        self.addCleanup(lambda: setattr(e2e, 'open_ws', self.real))
        self.target = e2e.Target('http://127.0.0.1:1')
        self.origins = []

    def test_a_refusing_server_passes(self):
        def refuse(_target, _auth, args=(), origin=None):
            self.origins.append(origin)
            raise e2e.CheckFailed('connection closed')
        e2e.open_ws = refuse
        e2e.check_foreign_origin(self.target, None)
        self.assertEqual(self.origins, [e2e.FOREIGN_ORIGIN])

    def test_an_accepting_server_fails_and_the_socket_is_closed(self):
        ss = FakeSocket(b'')
        e2e.open_ws = lambda *_a, **_k: (ss, bytearray())
        with self.assertRaisesRegex(e2e.CheckFailed, 'another origin was accepted'):
            e2e.check_foreign_origin(self.target, None)
        self.assertTrue(ss.closed)


class Targets(unittest.TestCase):
    def test_origin_is_the_page_the_socket_belongs_to(self):
        self.assertEqual(e2e.Target('https://term.example.org/x/').origin,
                         'https://term.example.org')
        self.assertEqual(e2e.Target('http://127.0.0.1:17681', connect='10.0.0.1').origin,
                         'http://127.0.0.1:17681')

    def test_defaults_and_host_header(self):
        t = e2e.Target('https://term.example.org')
        self.assertEqual((t.tls, t.port, t.host_header), (True, 443, 'term.example.org'))
        t = e2e.Target('http://127.0.0.1:17681', connect='10.0.0.1')
        self.assertEqual((t.port, t.addr, t.host_header), (17681, '10.0.0.1', '127.0.0.1:17681'))

    def test_rejects_other_schemes(self):
        with self.assertRaises(ValueError):
            e2e.Target('ftp://x')

    def test_token(self):
        self.assertEqual(e2e.token_from('h', b'{"token": ""}'), '')
        with self.assertRaises(e2e.CheckFailed):
            e2e.token_from('h', b'nope')


if __name__ == '__main__':
    unittest.main()
