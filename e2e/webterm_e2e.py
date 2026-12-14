#!/usr/bin/env python3
"""End-to-end check of a webterm (ttyd) deployment.

It drives the same protocol as ttyd's browser client, with only the Python
standard library:

- For https URLs: the certificate is valid now and verifies for the name.
- With credentials: GET / without them must be 401 (basic auth in front).
- GET /token, then a /ws upgrade with subprotocol "tty" and ttyd's init
  JSON frame.
- Terminal queries the shell sends before its first prompt (device
  attributes, colour queries, XTGETTCAP) are answered, so shells such as
  fish draw a prompt.
- Once --prompt matches, --run is typed. Each --expect regex must match a
  whole line of its output.
- --arg values are sent as ttyd URL arguments, which webterm-session
  reads: --arg attach --arg NAME runs the same checks inside a tmux
  session. --api list|info|kill NAME sends a session request instead and
  expects its one-line JSON reply.

The password comes from $WEBTERM_PASSWORD or --password-command and is
never printed. --bad-password sends a dummy password, which must make the
check fail at GET /token.

Exit status: 0 ok, 1 a check failed, 2 usage error.
"""

import argparse
import base64
import hashlib
import json
import os
import re
import socket
import ssl
import struct
import subprocess
import sys
import time
import urllib.parse

WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
DONE = 'WEBTERM_E2E_DONE'
# What is typed to print DONE: the two halves are joined by the shell
# (sh, bash, zsh and fish all concatenate adjacent quoted strings), so the
# echoed command line never contains DONE itself. The marker can then be
# found anywhere in the output, also inside tmux, which redraws the
# screen and does not put it at the start of a line.
DONE_TYPED = 'WEBTERM_E2E_""DONE'
BAD_PASSWORD = b'webterm-e2e-bad-password'
API_MARK = 'WEBTERM-API:'


class CheckFailed(Exception):
    """One check failed. The message is safe to print."""


class Target:
    """Where to connect: the URL's host name, an optional address override."""

    def __init__(self, url, connect=None, timeout=20):
        parts = urllib.parse.urlsplit(url)
        if parts.scheme not in ('http', 'https') or not parts.hostname:
            raise ValueError('URL must be http(s)://host[:port]')
        self.tls = parts.scheme == 'https'
        self.host = parts.hostname
        self.port = parts.port or (443 if self.tls else 80)
        self.addr = connect or self.host
        self.timeout = timeout
        default = (self.tls and self.port == 443) or (not self.tls and self.port == 80)
        self.host_header = self.host if default else '%s:%d' % (self.host, self.port)
        # What a browser showing this page sends as Origin on its
        # websocket; a webterm server refuses any other (ttyd -O).
        self.origin = '%s://%s' % (parts.scheme, self.host_header)

    def connect(self):
        """Opens a socket; TLS with ALPN http/1.1 so the upgrade can work."""
        raw = socket.create_connection((self.addr, self.port), timeout=self.timeout)
        if not self.tls:
            raw.settimeout(self.timeout)
            return raw
        ctx = ssl.create_default_context()
        ctx.set_alpn_protocols(['http/1.1'])
        try:
            ss = ctx.wrap_socket(raw, server_hostname=self.host)
        except ssl.SSLError as exc:
            raw.close()
            raise CheckFailed('%s: TLS failed: %s' % (self.host, exc)) from exc
        ss.settimeout(self.timeout)
        return ss


def password(args):
    """Returns the password bytes, or None when no auth is configured."""
    if args.bad_password:
        return BAD_PASSWORD
    if args.password_command:
        proc = subprocess.run(args.password_command, shell=True,
                              check=False, capture_output=True)
        if proc.returncode != 0:
            raise CheckFailed('--password-command failed (exit %d)' % proc.returncode)
        secret = proc.stdout.rstrip(b'\n')
        if not secret:
            raise CheckFailed('--password-command printed an empty password')
        return secret
    env = os.environ.get('WEBTERM_PASSWORD')
    return env.encode() if env else None


def check_cert(target, ss):
    """Fails unless the peer certificate is inside its validity window."""
    cert = ss.getpeercert()
    now = time.time()
    start = ssl.cert_time_to_seconds(cert['notBefore'])
    end = ssl.cert_time_to_seconds(cert['notAfter'])
    if now < start or now >= end:
        raise CheckFailed('%s: certificate not valid now (notBefore %s, notAfter %s)'
                          % (target.host, cert['notBefore'], cert['notAfter']))
    print('%s: cert ok, notAfter %s' % (target.host, cert['notAfter']))


def read_head(ss, buf, what):
    """Reads until the end of an HTTP header block; returns (head, rest)."""
    while b'\r\n\r\n' not in buf:
        chunk = ss.recv(8192)
        if not chunk:
            raise CheckFailed('connection closed during %s' % what)
        buf += chunk
        if len(buf) > 65536:
            raise CheckFailed('%s header too long' % what)
    head, rest = bytes(buf).split(b'\r\n\r\n', 1)
    return head, rest


def parse_head(head):
    """Returns (status code, lower-cased header dict) of an HTTP head."""
    lines = head.decode('iso-8859-1').split('\r\n')
    parts = lines[0].split(' ')
    if len(parts) < 2 or not parts[1].isdigit():
        raise CheckFailed('bad status line %r' % lines[0])
    fields = {}
    for line in lines[1:]:
        if ':' in line:
            key, value = line.split(':', 1)
            fields[key.strip().lower()] = value.strip()
    return int(parts[1]), fields


def read_body(ss, body, fields):
    """Reads a body by Content-Length, or until close/idle without one."""
    if 'content-length' in fields:
        need = int(fields['content-length'])
        while len(body) < need:
            chunk = ss.recv(8192)
            if not chunk:
                break
            body += chunk
        return body[:need]
    ss.settimeout(2)
    try:
        while len(body) < 200000:
            chunk = ss.recv(8192)
            if not chunk:
                break
            body += chunk
    except socket.timeout:
        pass
    return body


def request(target, path, auth):
    """One GET on a fresh connection; returns (status, body)."""
    ss = target.connect()
    try:
        headers = ['GET %s HTTP/1.1' % path, 'Host: %s' % target.host_header,
                   'User-Agent: webterm-e2e', 'Accept: application/json, */*',
                   'Connection: close']
        if auth:
            headers.append('Authorization: Basic %s' % auth)
        ss.sendall(('\r\n'.join(headers) + '\r\n\r\n').encode())
        head, rest = read_head(ss, bytearray(), 'GET ' + path)
        code, fields = parse_head(head)
        return code, read_body(ss, rest, fields)
    finally:
        ss.close()


def token_from(host, body):
    """Extracts ttyd's auth token from the GET /token JSON body."""
    try:
        data = json.loads(body.decode())
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise CheckFailed('%s: GET /token was not JSON' % host) from exc
    token = data.get('token') if isinstance(data, dict) else None
    if not isinstance(token, str):
        raise CheckFailed('%s: GET /token JSON had no token' % host)
    return token


def encode_frame(opcode, payload, mask=None):
    """Encodes one final, masked client websocket frame."""
    mask = mask or os.urandom(4)
    header = bytearray([0x80 | opcode])
    length = len(payload)
    if length < 126:
        header.append(0x80 | length)
    elif length < 65536:
        header.append(0x80 | 126)
        header += struct.pack('!H', length)
    else:
        header.append(0x80 | 127)
        header += struct.pack('!Q', length)
    header += mask
    masked = bytes(byte ^ mask[i % 4] for i, byte in enumerate(payload))
    return bytes(header) + masked


def frame_layout(buf):
    """(payload offset, payload length, masked) of the frame at buf[0].

    None while the header itself is incomplete.
    """
    if len(buf) < 2:
        return None
    masked = bool(buf[1] & 0x80)
    length, at = buf[1] & 0x7F, 2
    if length == 126:
        if len(buf) < 4:
            return None
        length, at = struct.unpack('!H', bytes(buf[2:4]))[0], 4
    elif length == 127:
        if len(buf) < 10:
            return None
        length, at = struct.unpack('!Q', bytes(buf[2:10]))[0], 10
    return at + (4 if masked else 0), length, masked


def parse_frame(buf):
    """Splits one frame off the front of buf: (opcode, payload, size).

    None when the frame is not complete yet. Nothing is consumed here, so
    a caller that times out in the middle of a frame can simply try again.
    """
    layout = frame_layout(buf)
    if layout is None or len(buf) < layout[0] + layout[1]:
        return None
    start, length, masked = layout
    payload = bytes(buf[start:start + length])
    if masked:
        mask = buf[start - 4:start]
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    return buf[0] & 0x0F, payload, start + length


def read_frame(ss, buf):
    """Reads one websocket frame; returns (opcode, payload).

    Bytes stay in buf until the whole frame has arrived. A socket timeout
    between two reads (the session polls with a short one) therefore
    leaves the stream intact for the next call.
    """
    while True:
        frame = parse_frame(buf)
        if frame is not None:
            opcode, payload, size = frame
            del buf[:size]
            return opcode, payload
        chunk = ss.recv(4096)
        if not chunk:
            raise CheckFailed('websocket closed')
        buf += chunk


def check_upgrade(host, head, key):
    """Fails unless the 101 response accepts subprotocol tty and our key."""
    status = head.split(b'\r\n', 1)[0].decode('iso-8859-1')
    if ' 101 ' not in status:
        raise CheckFailed('%s: websocket upgrade %s' % (host, status))
    if b'sec-websocket-protocol: tty' not in head.lower():
        raise CheckFailed('%s: server did not accept subprotocol tty' % host)
    expect = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest())
    if expect not in head:
        raise CheckFailed('%s: websocket accept mismatch' % host)


def ws_path(args):
    """The websocket path; args become ttyd URL arguments (?arg=a&arg=b)."""
    if not args:
        return '/ws'
    return '/ws?' + urllib.parse.urlencode([('arg', arg) for arg in args])


def open_ws(target, auth, args=(), origin=None):
    """Upgrades GET /ws; returns (socket, bytes already read past the head).

    The handshake names the page's own origin, as its browser would;
    [origin] stands in for a page somewhere else.
    """
    ss = target.connect()
    key = base64.b64encode(os.urandom(16)).decode()
    lines = ['GET %s HTTP/1.1' % ws_path(args), 'Host: %s' % target.host_header,
             'Origin: %s' % (origin or target.origin),
             'Upgrade: websocket', 'Connection: Upgrade',
             'Sec-WebSocket-Key: %s' % key, 'Sec-WebSocket-Version: 13',
             'Sec-WebSocket-Protocol: tty']
    if auth:
        lines.append('Authorization: Basic %s' % auth)
    try:
        ss.sendall(('\r\n'.join(lines) + '\r\n\r\n').encode())
        head, rest = read_head(ss, bytearray(), 'websocket upgrade')
        check_upgrade(target.host, head, key)
    except BaseException:
        ss.close()
        raise
    return ss, bytearray(rest)


def csi_reply(seq):
    """Answers primary DA, secondary DA and XTVERSION; ignores the rest."""
    if seq.endswith(b'c') and b'>' not in seq:
        return b'\x1b[?1;2c'
    if seq.endswith(b'c'):
        return b'\x1b[>0;0;0c'
    if seq.endswith(b'>0q'):
        return b'\x1bP>|xterm(1)\x1b\\'
    return b''


def csi(buf):
    """Parses a CSI sequence at buf[0]; (None, 0) means wait for more."""
    for index in range(2, len(buf)):
        if 0x40 <= buf[index] <= 0x7E:
            return csi_reply(buf[:index + 1]), index + 1
        if index > 64:
            return b'', index
    return None, 0


def terminated(buf, start):
    """Finds the BEL or ST that ends an OSC/DCS; (None, 0) = not yet."""
    bel = buf.find(b'\x07', start)
    st = buf.find(b'\x1b\\', start)
    ends = [pos for pos in (bel, st) if pos >= 0]
    if not ends:
        return (b'', 512) if len(buf) > 512 else (None, 0)
    end = min(ends)
    return buf[start:end], end + (1 if end == bel else 2)


def osc(buf):
    """Answers OSC 10/11 colour queries with black."""
    body, consumed = terminated(buf, 2)
    if consumed == 0:
        return None, 0
    if body in (b'10;?', b'11;?'):
        return b'\x1b]' + body[:2] + b';rgb:0000/0000/0000\x07', consumed
    return b'', consumed


def dcs(buf):
    """Answers XTGETTCAP with "absent", which lets the shell move on."""
    body, consumed = terminated(buf, 2)
    if consumed == 0:
        return None, 0
    if body.startswith(b'+q') and re.fullmatch(rb'[0-9A-Fa-f]*', body[2:]):
        return b'\x1bP0+r' + body[2:] + b'\x1b\\', consumed
    return b'', consumed


def next_reply(buf):
    """Returns (reply, bytes consumed) for the next escape in buf."""
    start = buf.find(b'\x1b')
    if start < 0:
        return None, 0
    if start > 0:
        return b'', start
    if len(buf) < 2:
        return None, 0
    handler = {b'[': csi, b']': osc, b'P': dcs}.get(buf[1:2])
    return handler(buf) if handler else (b'', 2)


class Probe:
    """Answers the terminal queries a shell sends before its prompt."""

    def __init__(self):
        self.pending = b''

    def feed(self, data):
        """Consumes output bytes; returns the replies to send back."""
        self.pending += data
        replies = []
        while self.pending:
            reply, end = next_reply(self.pending)
            if end == 0:
                if b'\x1b' not in self.pending:
                    self.pending = b''
                break
            if reply:
                replies.append(reply)
            self.pending = self.pending[end:]
        return replies


def plain(data):
    """Strips CSI, OSC, DCS and charset sequences from terminal output."""
    text = data.decode('utf-8', 'replace')
    text = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', text)
    text = re.sub(r'\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)', '', text)
    text = re.sub(r'\x1b[()][0-9A-Za-z]', '', text)  # charset selection
    return re.sub(r'\x1bP.*?\x1b\\', '', text, flags=re.S)


def check_output(host, text, expects):
    """Fails unless every expect regex matches a line before the marker."""
    done = re.search(DONE, text)
    if done is None:
        raise CheckFailed('%s: command did not finish' % host)
    lines = [line.strip() for line in text[:done.start()].splitlines()]
    missing = [rx for rx in expects if not any(re.fullmatch(rx, ln) for ln in lines)]
    if missing:
        raise CheckFailed('%s: no output line matched %s' % (host, ', '.join(missing)))
    print('%s: shell prompt, command ran, %d expectation(s) met' % (host, len(expects)))


class Session:
    """One ttyd websocket session: answer probes, wait, type, collect."""

    def __init__(self, target, ss, rest, opts):
        self.target, self.ss, self.buf = target, ss, bytearray(rest)
        self.opts = opts
        self.output = bytearray()
        self.probe = Probe()
        self.sent_enter = self.sent_cmd = False

    def send_input(self, data):
        # ttyd input is a binary frame whose first byte is the command '0'.
        self.ss.sendall(encode_frame(2, b'0' + data))

    def next_output(self):
        """Returns the next terminal output bytes, b'' on idle or control."""
        self.ss.settimeout(1)
        try:
            opcode, data = read_frame(self.ss, self.buf)
        except socket.timeout:
            # Some shells wait for a key before redrawing; nudge once.
            if self.output and not self.sent_enter and not self.sent_cmd:
                self.send_input(b'\r')
                self.sent_enter = True
            return b''
        if opcode == 0x8:
            raise CheckFailed('%s: ttyd closed the socket' % self.target.host)
        if opcode == 0x9:
            self.ss.sendall(encode_frame(0xA, data))
        if opcode != 0x2 or data[:1] != b'0':
            return b''
        return data[1:]

    def step(self, data):
        """Feeds output; returns True once the command's marker appeared."""
        self.output += data
        if not self.sent_cmd:
            for reply in self.probe.feed(data):
                self.send_input(reply)
        text = plain(bytes(self.output))
        last = text.rstrip('\r\n').rsplit('\n', 1)[-1]
        if not self.sent_cmd and re.search(self.opts.prompt, last):
            cmd = '%s; echo %s\r' % (self.opts.run, DONE_TYPED)
            self.send_input(cmd.encode())
            self.sent_cmd = True
            return False
        return self.sent_cmd and DONE in text

    def run(self):
        """Drives the session until the marker, or fails on timeout."""
        deadline = time.monotonic() + self.opts.timeout
        while time.monotonic() < deadline:
            data = self.next_output()
            if data and self.step(data):
                check_output(self.target.host, plain(bytes(self.output)),
                             self.opts.expect)
                return
        what = 'the command' if self.sent_cmd else 'a shell prompt'
        raise CheckFailed('%s: timed out waiting for %s' % (self.target.host, what))


def api_reply(output):
    """The decoded WEBTERM-API line in terminal output, or None."""
    for line in plain(output).splitlines():
        if line.strip().startswith(API_MARK):
            try:
                return json.loads(line.strip()[len(API_MARK):])
            except json.JSONDecodeError:
                return None
    return None


def api(target, auth, token, opts):
    """Sends one webterm-session request (--api) and checks its reply.

    The server answers with one WEBTERM-API line and closes. A server
    without sessions ignores the arguments and starts a shell instead, so
    no reply before the timeout means "not supported".
    """
    ss, rest = open_ws(target, auth, opts.api)
    output, buf = bytearray(), bytearray(rest)
    try:
        init = json.dumps({'AuthToken': token, 'columns': 200, 'rows': 24})
        ss.sendall(encode_frame(1, init.encode()))
        ss.settimeout(opts.timeout)
        while api_reply(bytes(output)) is None:
            opcode, data = read_frame(ss, buf)
            if opcode == 0x8:
                break
            if opcode == 0x2 and data[:1] == b'0':
                output += data[1:]
    except (socket.timeout, CheckFailed):
        pass
    finally:
        ss.close()
    reply = api_reply(bytes(output))
    if reply is None:
        raise CheckFailed('%s: no API reply to %s' % (target.host, ' '.join(opts.api)))
    print('%s: api %s -> %s' % (target.host, ' '.join(opts.api), json.dumps(reply, sort_keys=True)))
    if not reply.get('ok'):
        raise CheckFailed('%s: api %s failed: %s' % (target.host, opts.api[0], reply.get('error')))
    text = json.dumps(reply, sort_keys=True)
    missing = [rx for rx in opts.expect if not re.search(rx, text)]
    if missing:
        raise CheckFailed('%s: api reply did not match %s' % (target.host, ', '.join(missing)))


def shell(target, auth, token, opts):
    """Opens the terminal websocket and runs the session checks."""
    ss, rest = open_ws(target, auth, opts.arg)
    try:
        # Wide enough that the typed command and its output lines stay on
        # one line each, so --expect can match whole lines.
        init = json.dumps({'AuthToken': token, 'columns': 200, 'rows': 24})
        ss.sendall(encode_frame(1, init.encode()))
        Session(target, ss, rest, opts).run()
    finally:
        ss.close()


# Stands for any page that is not the terminal's own (.invalid never
# resolves, RFC 2606).
FOREIGN_ORIGIN = 'https://elsewhere.invalid'


def check_foreign_origin(target, auth):
    """Fails if a websocket opened by a page elsewhere is accepted.

    A browser sends its saved login with such a socket, so an accepting
    server lets any page the user visits run commands in their terminal.
    """
    try:
        ss, _ = open_ws(target, auth, origin=FOREIGN_ORIGIN)
    except (CheckFailed, OSError):
        print('%s: websocket from another origin is refused' % target.host)
        return
    ss.close()
    raise CheckFailed('%s: websocket from another origin was accepted '
                      '(WEBTERM_CHECK_ORIGIN is off?)' % target.host)


def check(target, user, secret, opts):
    """Runs every check against one target."""
    auth = None
    if secret is not None:
        auth = base64.b64encode(user.encode() + b':' + secret).decode()
    if target.tls:
        ss = target.connect()
        try:
            check_cert(target, ss)
        finally:
            ss.close()
    if auth:
        code, _ = request(target, '/', None)
        if code != 401:
            raise CheckFailed('%s: unauthenticated GET / returned %d, expected 401'
                              % (target.host, code))
        print('%s: unauthenticated GET / is 401' % target.host)
    code, body = request(target, '/token', auth)
    if code != 200:
        raise CheckFailed('%s: GET /token returned %d' % (target.host, code))
    token = token_from(target.host, body)
    if not opts.any_origin:
        check_foreign_origin(target, auth)
    if opts.api:
        api(target, auth, token, opts)
    else:
        shell(target, auth, token, opts)


def parse_args(argv):
    p = argparse.ArgumentParser(description='End-to-end check of a webterm deployment.')
    p.add_argument('url', nargs='+', help='http(s)://host[:port] of the terminal')
    p.add_argument('--user', default=os.environ.get('WEBTERM_USER', 'term'),
                   help='basic-auth user (default $WEBTERM_USER or "term")')
    p.add_argument('--password-command', help='shell command printing the password')
    p.add_argument('--bad-password', action='store_true',
                   help='send a dummy password; the check must then fail')
    p.add_argument('--connect', help='address to connect to instead of DNS')
    p.add_argument('--prompt', default=r'[$#>❯]\s*$',
                   help='regex for the last output line of a ready prompt')
    p.add_argument('--run', default='id -un', help='command typed at the prompt')
    p.add_argument('--expect', action='append', default=[],
                   help='regex an output line must fully match; with --api, '
                        'a regex found in the JSON reply (repeatable)')
    p.add_argument('--arg', action='append', default=[],
                   help='ttyd URL argument for the session, e.g. --arg attach '
                        '--arg main for a tmux session (repeatable)')
    p.add_argument('--api', nargs='+', metavar='WORD',
                   help='send a webterm-session request instead of opening a '
                        'shell: list, info, or kill NAME')
    p.add_argument('--any-origin', action='store_true',
                   help='skip the check that a websocket from another origin is '
                        'refused (a server with WEBTERM_CHECK_ORIGIN=false)')
    p.add_argument('--timeout', type=float, default=30, help='seconds per session')
    return p.parse_args(argv)


def main(argv):
    # Line-buffer even under a pipe, so a failure is not printed ahead of
    # the checks that already passed.
    sys.stdout.reconfigure(line_buffering=True)
    opts = parse_args(argv[1:])
    try:
        targets = [Target(url, opts.connect) for url in opts.url]
    except ValueError as exc:
        print('webterm-e2e: %s' % exc, file=sys.stderr)
        return 2
    try:
        secret = password(opts)
        for target in targets:
            check(target, opts.user, secret, opts)
    except (CheckFailed, OSError) as exc:
        print('webterm-e2e: %s' % exc, file=sys.stderr)
        return 1
    print('webterm-e2e: ok')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
