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

    test('Ctrl is used up by longer input and kept through terminal reports', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      const ctrlKey = ExtraKey.modifier('Ctrl', ExtraKeyKind.ctrl);
      session.pressKey(ctrlKey);
      session.terminal.textInput('😀'); // two UTF-16 code units
      session.terminal.textInput('c');
      expect(conn.typed, ['😀', 'c']);
      conn.typed.clear();
      session.pressKey(ctrlKey);
      session.terminal.onOutput!('\x1b[I'); // a focus report, not typing
      expect(session.ctrl, isTrue);
      session.terminal.textInput('c');
      expect(conn.typed, ['\x1b[I', '\x03']);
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

    test('a swipe reaches tmux as wheel events it understands', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      const at = CellOffset(4, 9);
      bool wheel(TerminalMouseButton button) =>
          session.terminal.mouseInput(button, TerminalMouseButtonState.down, at);
      // Without mouse reporting nothing is sent: the view scrolls itself.
      expect(wheel(TerminalMouseButton.wheelUp), isFalse);
      conn.output('\x1b[?1002h\x1b[?1006h'); // what tmux asks for: SGR reports
      await settle();
      wheel(TerminalMouseButton.wheelUp);
      wheel(TerminalMouseButton.wheelDown);
      // Buttons 64 and 65: 68 and 69 would be Shift with the wheel, which
      // tmux has no binding for.
      expect(conn.typed, ['\x1b[<64;5;10M', '\x1b[<65;5;10M']);
      conn.typed.clear();
      conn.output('\x1b[?1006l'); // the older encoding: 32 added to each number
      await settle();
      wheel(TerminalMouseButton.wheelUp);
      expect(conn.typed, ['\x1b[M\x60\x25\x2a']);
      conn.typed.clear();
      session.terminal.mouseInput(
          TerminalMouseButton.left, TerminalMouseButtonState.down, at);
      expect(conn.typed.single, startsWith('\x1b[M '));
    });

    test('text on lines the program scrolled can still be selected', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      // What tmux does all day: its own screen, and more lines than fit.
      final lines = [for (var i = 1; i <= 40; i++) 'line$i'].join('\r\n');
      fake.terminals.single.output('\x1b[?1049h\x1b[H$lines');
      await settle();
      final buffer = session.terminal.buffer;
      final row = buffer.getText().split('\n').indexOf('line30');
      expect(row, isNonNegative);
      session.prepareSelection(); // the screen calls this when a finger lands
      session.controller.setSelection(
        buffer.createAnchorFromOffset(CellOffset(0, row)),
        buffer.createAnchorFromOffset(CellOffset(6, row)),
      );
      expect(session.selectedText, 'line30');
    });

    test('a snippet is pasted and Enter typed after it', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      session.sendSnippet(const Snippet(name: 'up', text: 'uptime'));
      session.sendSnippet(const Snippet(name: 'x', text: 'ls', enter: false));
      expect(fake.terminals.single.typed, ['uptime', '\r', 'ls']);
    });

    test('a single pasted character stays literal while Ctrl or Alt waits', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final pastes = [
        () => session.paste('c'),
        () => session.sendSnippet(const Snippet(name: 'c', text: 'c', enter: false)),
        // Ctrl+V on a hardware keyboard: xterm.dart's view calls this itself.
        () => session.terminal.paste('c'),
      ];
      for (final paste in pastes) {
        for (final kind in [ExtraKeyKind.ctrl, ExtraKeyKind.alt]) {
          session.pressKey(ExtraKey.modifier(kind.name, kind));
          paste();
          expect([session.ctrl, session.alt], [false, false]); // used up
        }
      }
      expect(fake.terminals.single.typed, List.filled(6, 'c'));
    });

    test('Enter after a snippet stays plain while Alt waits, also when bracketed', () async {
      final fake = FakeServer();
      final session = newSession(fake);
      await settle();
      final conn = fake.terminals.single;
      conn.output('\x1b[?2004h'); // the shell asks for bracketed pastes
      await settle();
      session.pressKey(const ExtraKey.modifier('Alt', ExtraKeyKind.alt));
      session.sendSnippet(const Snippet(name: 'c', text: 'c'));
      expect(conn.typed, ['\x1b[200~c\x1b[201~', '\r']);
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

    test('an unexpected error is shown and retried like a network error', () async {
      final fake = FakeServer()..failure = StateError('keystore locked');
      final session = newSession(fake);
      await settle();
      expect(session.state, LinkState.reconnecting);
      expect(session.error, contains('keystore locked'));
      fake.failure = null;
      session.reconnectNow();
      await settle();
      expect(session.state, LinkState.connected);
    });

    test('a newer attempt replaces a slow one, which is closed', () async {
      final slow = Completer<void>();
      final fake = FakeServer()..gate = slow.future;
      final session = newSession(fake);
      await settle();
      fake.gate = null;
      session.reconnectNow();
      await settle();
      final current = fake.terminals.single;
      slow.complete();
      await settle();
      expect(fake.terminals, hasLength(2));
      final late = fake.terminals.firstWhere((c) => c != current);
      expect([late.closedByClient, current.closedByClient], [true, false]);
      session.terminal.textInput('x');
      expect([current.typed, late.typed], [['x'], isEmpty]);
    });

    test('a terminal closed while still connecting closes what arrives', () async {
      final slow = Completer<void>();
      final fake = FakeServer()..gate = slow.future;
      final session = TerminalSession(
          server: server, endpoint: () async => endpoint, sessionName: 'main', open: fake.open)
        ..start();
      await settle();
      session.dispose();
      slow.complete();
      await settle();
      expect(fake.terminals.single.closedByClient, isTrue);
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
