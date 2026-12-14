/// End-to-end test against a running webterm server, over real sockets.
///
///   WEBTERM_URL=http://127.0.0.1:17681 flutter test test_e2e
///
/// WEBTERM_BASIC_AUTH=user:password adds the login. The test starts a
/// tmux session of its own and ends it again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:webterm/models.dart';
import 'package:webterm/net/session_api.dart';
import 'package:webterm/net/ttyd_connection.dart';
import 'package:webterm/net/ttyd_protocol.dart';
import 'package:webterm/terminal/terminal_session.dart';

Endpoint endpointFromEnv() {
  final url = Platform.environment['WEBTERM_URL'];
  if (url == null) fail('Set WEBTERM_URL to the server to test against');
  final auth = Platform.environment['WEBTERM_BASIC_AUTH'] ?? '';
  final colon = auth.indexOf(':');
  return Endpoint(
    normalizeBaseUrl(url),
    username: colon < 0 ? '' : auth.substring(0, colon),
    password: colon < 0 ? '' : auth.substring(colon + 1),
  );
}

/// Waits until [condition] holds; fails with [what] after [seconds].
Future<void> until(bool Function() condition, String what, {int seconds = 20}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Collects what a connection prints, as text.
StringBuffer capture(TtydConnection connection) {
  final out = StringBuffer();
  connection.frames.listen((f) {
    if (f is OutputFrame) out.write(utf8.decode(f.data, allowMalformed: true));
  });
  return out;
}

void main() {
  // flutter test replaces HttpClient with one that refuses every request.
  HttpOverrides.global = null;
  final endpoint = endpointFromEnv();
  final api = SessionApi(endpoint);
  final name = 'e2e-app-${Random().nextInt(1 << 30)}';
  // Typed in two halves, so the echoed command line does not contain it.
  const marker = 'WEBTERM_APP_MARK';
  const typedMarker = 'echo WEBTERM_APP_""MARK\r';

  tearDownAll(() async {
    try {
      await api.kill(name);
    } on Exception {
      // Already ended by the test.
    }
  });

  test('the server offers sessions', () async {
    final info = await api.info();
    expect(info.api, greaterThanOrEqualTo(1));
    expect(info.sessions, isTrue);
  });

  test('a wrong password is refused as a login failure', () async {
    if (endpoint.username.isEmpty) {
      // Shown as skipped, not as passed: nothing was checked.
      markTestSkipped('the server has no login (set WEBTERM_BASIC_AUTH)');
      return;
    }
    final bad = Endpoint(endpoint.base, username: endpoint.username, password: 'not-the-password');
    await expectLater(openTtyd(bad),
        throwsA(isA<TtydException>().having((e) => e.kind, 'kind', TtydFailure.auth)));
  });

  test('a session outlives its connection and shows its screen again', () async {
    final first = await openTtyd(endpoint, args: ['attach', name, 'mouse'], columns: 100, rows: 30);
    final out = capture(first);
    await until(() => out.isNotEmpty, 'the first output');
    first.input(utf8.encode(typedMarker));
    await until(() => out.toString().contains(marker), 'the command output');
    await first.close();

    expect((await api.list()).map((s) => s.name), contains(name));

    // tmux redraws the screen for a new client: the marker is there again.
    final second = await openTtyd(endpoint, args: ['attach', name, 'mouse'], columns: 100, rows: 30);
    final again = capture(second);
    await until(() => again.toString().contains(marker), 'the redrawn screen');
    await second.close();
  });

  test('the terminal session shows the same screen and types into it', () async {
    final session = TerminalSession(
      server: ServerProfile(id: 'e2e', name: 'e2e', url: endpoint.base.toString()),
      endpoint: () async => endpoint,
      sessionName: name,
    )..start();
    addTearDown(session.dispose);
    String screen() => session.terminal.buffer.getText();
    await until(() => session.state == LinkState.connected, 'the connection');
    await until(() => screen().contains(marker), 'the session screen');
    session.terminal.textInput('echo WEBTERM_APP_""TWO\r');
    await until(() => screen().contains('WEBTERM_APP_TWO'), 'the typed command');
  });

  test('a plain shell runs a command', () async {
    final shell = await openTtyd(endpoint, columns: 100, rows: 30);
    final out = capture(shell);
    await until(() => out.isNotEmpty, 'the prompt');
    shell.input(utf8.encode(typedMarker));
    // Slow with fish (about 10 s): this raw connection answers none of the
    // terminal queries fish sends at start, and fish waits for them. The
    // app's terminal answers, so a real shell opens at once.
    await until(() => out.toString().contains(marker), 'the command output');
    // Not awaited: ttyd ends a plain shell's socket without a close
    // frame, so the goodbye would only time out.
    unawaited(shell.close());
  });

  test('ending the session removes it', () async {
    await api.kill(name);
    expect((await api.list()).map((s) => s.name), isNot(contains(name)));
  });
}
