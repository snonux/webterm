import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:webterm/models.dart';
import 'package:webterm/net/session_api.dart';
import 'package:webterm/net/ttyd_connection.dart';
import 'package:webterm/terminal/keys.dart';
import 'package:webterm/terminal/terminal_session.dart';
import 'package:xterm/xterm.dart';

import 'fakes.dart';

const server = ServerProfile(id: '1', name: 'test', url: 'https://h.example/', username: 'u');
final endpoint = Endpoint(Uri.parse('https://h.example/'), username: 'u', password: 'p');

TerminalSession newSession(FakeServer fake, {String? name = 'main', bool mouse = true}) {
  final session = TerminalSession(
    server: server,
    endpoint: () async => endpoint,
    sessionName: name,
    tmuxMouse: mouse,
    open: fake.open,
  );
  addTearDown(session.dispose);
  return session..start();
}

void main() {
  group('session API', () {
    test('info, list and kill', () async {
      final fake = FakeServer()..sessions.add('work');
      final api = SessionApi(endpoint, open: fake.open);
      expect((await api.info()).sessions, isTrue);
      expect((await api.list()).map((s) => s.name), ['main', 'work']);
      await api.kill('main');
      expect(fake.sessions, ['work']);
      await expectLater(api.kill('main'), throwsA(isA<SessionApiException>()));
      expect(fake.connections.every((c) => c.closedByClient), isTrue);
    });

    test('a server without the API has no sessions', () async {
      final fake = FakeServer()..hasApi = false;
      final api = SessionApi(endpoint, open: fake.open, timeout: const Duration(milliseconds: 50));
      final info = await api.info();
      expect([info.api, info.sessions], [0, false]);
      await expectLater(api.list(), throwsA(isA<SessionApiException>()));
    });

    test('a refused login is reported as such', () async {
      final fake = FakeServer()
        ..failure = const TtydException(TtydFailure.auth, 'Wrong user name or password');
      await expectLater(SessionApi(endpoint, open: fake.open).info(),
          throwsA(isA<TtydException>().having((e) => e.kind, 'kind', TtydFailure.auth)));
    });
  });

  group('terminal session', () {
    test('attaches by name with mouse mode and the terminal size', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      expect(session.state, LinkState.connected);
      expect(fake.terminals.single.args, ['attach', 'main', 'mouse']);
      expect(fake.terminals.single.columns, session.terminal.viewWidth);
      expect(fake.endpoints.single.password, 'p');
    });

    test('a size the view got while still connecting is sent once attached', () async {
      final fake = FakeServer();
      final slow = Completer<void>();
      fake.gate = slow.future;
      final session = newSession(fake);
      await settle();
      session.terminal.resize(53, 23); // the first layout, mid-connect
      slow.complete();
      await settle();
      final conn = fake.terminals.single;
      expect([conn.columns, conn.rows], [53, 23]);
    });

    test('a plain shell sends no arguments; mouse mode can be off', () async {
      final fake = FakeServer();
      newSession(fake, name: null);
      newSession(fake, name: 'x', mouse: false);
      await settle();
      expect(fake.terminals.map((c) => c.args), [<String>[], ['attach', 'x']]);
    });

    test('output reaches the screen, also a character split across frames', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      conn.outputBytes([0x68, 0xc3]); // "h" and the first byte of "ä"
      conn.outputBytes([0xa4, 0x21]); // the second byte and "!"
      await settle();
      expect(session.terminal.buffer.getText().trim(), 'hä!');
    });

    test('typing, resizing and the key bar reach the server', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      session.terminal.textInput('a');
      session.pressKey(const ExtraKey.terminal('Tab', TerminalKey.tab));
      session.pressKey(const ExtraKey.text('|'));
      session.terminal.resize(100, 30);
      expect(conn.typed, ['a', '\t', '|']);
      expect([conn.columns, conn.rows], [100, 30]);
    });

    test('Ctrl and Alt apply to the next typed key only', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      session.pressKey(const ExtraKey.modifier('Ctrl', ExtraKeyKind.ctrl));
      expect(session.ctrl, isTrue);
      session.terminal.textInput('c');
      session.terminal.textInput('c');
      session.pressKey(const ExtraKey.modifier('Alt', ExtraKeyKind.alt));
      session.terminal.textInput('b');
      expect(conn.typed, ['\x03', 'c', '\x1bb']);
      expect([session.ctrl, session.alt], [false, false]);
    });

    test('Ctrl with an arrow key is encoded once, by the terminal', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      session.pressKey(const ExtraKey.modifier('Ctrl', ExtraKeyKind.ctrl));
      session.pressKey(const ExtraKey.terminal('→', TerminalKey.arrowRight));
      expect(fake.terminals.single.typed, ['\x1b[1;5C']);
      expect(session.ctrl, isFalse);
    });

    test('a snippet is pasted and Enter typed after it', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      session.sendSnippet(const Snippet(name: 'up', text: 'uptime'));
      session.sendSnippet(const Snippet(name: 'x', text: 'ls', enter: false));
      expect(fake.terminals.single.typed, ['uptime', '\r', 'ls']);
    });

    test('a lost link is reattached to the same session', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      await fake.terminals.single.drop();
      await settle();
      expect(session.state, LinkState.connected);
      expect(fake.terminals, hasLength(2));
      expect(fake.terminals.last.args, ['attach', 'main', 'mouse']);
      session.terminal.textInput('x');
      expect(fake.terminals.last.typed, ['x']);
      expect(fake.terminals.first.typed, isEmpty);
    });

    test('retries while the server is unreachable, then recovers', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      fake.failure = const TtydException(TtydFailure.network, 'Cannot reach the server');
      await fake.terminals.single.drop();
      await settle();
      expect(session.state, LinkState.reconnecting);
      expect(session.error, 'Cannot reach the server');
      fake.failure = null;
      session.reconnectNow();
      await settle();
      expect(session.state, LinkState.connected);
      expect(session.error, isNull);
    });

    test('a deliberate close by the server is not retried', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      await fake.terminals.single.drop(1000);
      await settle();
      expect(session.state, LinkState.ended);
      expect(fake.terminals, hasLength(1));
      session.reconnectNow();
      await settle();
      expect(session.state, LinkState.connected);
    });

    test('a plain shell that loses its link is gone, not reconnected', () async {
      final fake = FakeServer();
      final session = newSession(fake, name: null);
      await settle();
      await fake.terminals.single.drop();
      await settle();
      expect(session.state, LinkState.lost);
      expect(fake.terminals, hasLength(1));
    });

    test('a refused login is not retried', () async {
      final fake = FakeServer()
        ..failure = const TtydException(TtydFailure.auth, 'Wrong user name or password');
      final session = newSession(fake);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(session.state, LinkState.authFailed);
      expect(fake.endpoints, hasLength(1));
    });

    test('closing stops reconnecting and closes the socket', () async {
      final fake = FakeServer();
      final session = TerminalSession(
          server: server, endpoint: () async => endpoint, sessionName: 'main', open: fake.open)
        ..start();
      await settle();
      session.dispose();
      await settle();
      expect(fake.terminals.single.closedByClient, isTrue);
      expect(fake.terminals, hasLength(1));
    });
  });
}
