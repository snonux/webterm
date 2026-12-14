import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webterm/app.dart';
import 'package:webterm/models.dart';
import 'package:webterm/net/ttyd_connection.dart';
import 'package:webterm/state/providers.dart';
import 'package:webterm/storage/store.dart';
import 'package:webterm/terminal/terminal_session.dart';
import 'package:webterm/terminal/themes.dart';
import 'package:webterm/ui/sessions_screen.dart';
import 'package:xterm/xterm.dart';

import 'fakes.dart';

/// The app on a fake server, with [servers] already added.
Future<(FakeServer, MemorySecrets, ProviderContainer)> pumpApp(
  WidgetTester tester, {
  List<ServerProfile> servers = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Prefs(await SharedPreferences.getInstance());
  await prefs.saveServers(servers);
  final fake = FakeServer();
  final secrets = MemorySecrets();
  final container = ProviderContainer(overrides: [
    prefsProvider.overrideWithValue(prefs),
    secretsProvider.overrideWithValue(secrets),
    openerProvider.overrideWithValue(fake.open),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const WebtermApp()));
  await tester.pumpAndSettle();
  return (fake, secrets, container);
}

const home = ServerProfile(id: 'h', name: 'Home', url: 'https://term.example.org/', username: 'u');

void main() {
  testWidgets('adding a server checks the login and stores the password', (tester) async {
    final (fake, secrets, container) = await pumpApp(tester);
    await tester.tap(find.text('Add server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), 'term.example.org');
    await tester.enterText(find.widgetWithText(TextFormField, 'User name'), 'me');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'secret');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final server = container.read(serversProvider).single;
    expect([server.name, server.url, server.username],
        ['term.example.org', 'https://term.example.org/', 'me']);
    expect(await secrets.read(server.id), 'secret');
    expect(fake.endpoints.first.password, 'secret');
    expect(find.text('term.example.org'), findsOneWidget);
  });

  testWidgets('a refused login is shown and can be saved anyway', (tester) async {
    final (fake, _, container) = await pumpApp(tester);
    fake.failure = const TtydException(TtydFailure.auth, 'Wrong user name or password');
    await tester.tap(find.text('Add server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), 'http://10.0.0.1:7681');
    await tester.pumpAndSettle();
    expect(find.textContaining('unencrypted'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wrong user name or password'), findsOneWidget);
    expect(container.read(serversProvider), isEmpty);
    await tester.tap(find.text('Save anyway'));
    await tester.pumpAndSettle();
    expect(container.read(serversProvider), hasLength(1));
  });

  testWidgets('a single server opens on its sessions; a session can be ended', (tester) async {
    final (fake, _, _) = await pumpApp(tester, servers: [home]);
    fake.sessions.add('work');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('main'), findsOneWidget);
    expect(find.text('work'), findsOneWidget);
    expect(find.text('Plain shell'), findsOneWidget);

    await tester.tap(find.byTooltip('End session work'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End'));
    await tester.pumpAndSettle();
    expect(fake.sessions, ['main']);
    expect(find.text('work'), findsNothing);
  });

  testWidgets('a server without sessions offers only the plain shell', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (fake, _, container) = await pumpApp(tester);
    fake.hasApi = false;
    await container.read(serversProvider.notifier).save(home, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    // The info request waits out its timeout before giving up.
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.textContaining('does not offer sessions'), findsOneWidget);
    expect(find.text('New session'), findsNothing);
    expect(find.text('Plain shell'), findsOneWidget);
  });

  testWidgets('a new session opens a terminal; the key bar types into it', (tester) async {
    final (fake, _, container) = await pumpApp(tester, servers: [home]);
    await tester.tap(find.text('New session'));
    await tester.pumpAndSettle();
    expect(find.text('This session exists already'), findsNothing);
    await tester.enterText(find.byType(TextField), 'bad name');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Letters, digits'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'work');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    expect(find.byType(TerminalView), findsOneWidget);
    final conn = fake.terminals.single;
    expect(conn.args, ['attach', 'work', 'mouse']);
    await tester.tap(find.text('Ctrl'));
    await tester.pump();
    container.read(terminalsProvider).current!.terminal.textInput('d');
    await tester.tap(find.text('Esc'));
    await tester.tap(find.text('|'));
    expect(conn.typed, ['\x04', '\x1b', '|']);
  });

  testWidgets('a dropped link shows a banner and comes back by itself', (tester) async {
    final (fake, _, container) = await pumpApp(tester, servers: [home]);
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    fake.failure = const TtydException(TtydFailure.network, 'Cannot reach the server');
    await fake.terminals.single.drop();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    expect(find.text('Retry now'), findsOneWidget);

    fake.failure = null;
    await tester.tap(find.text('Retry now'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Reconnecting'), findsNothing);
    expect(container.read(terminalsProvider).current!.state, LinkState.connected);
    expect(fake.terminals, hasLength(2));
  });

  testWidgets('several terminals are tabs; closing the last one goes back', (tester) async {
    final (fake, _, container) = await pumpApp(tester, servers: [home]);
    final terminals = container.read(terminalsProvider.notifier);
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    terminals.open(home, 'second');
    terminals.open(home, 'main'); // already open: only shown again
    await tester.pumpAndSettle();
    expect(container.read(terminalsProvider).sessions, hasLength(2));
    expect(container.read(terminalsProvider).current!.label, 'main');
    expect(find.byType(InputChip), findsNWidgets(2));

    await tester.tap(find.byTooltip('Close second'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close (session keeps running)'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionsScreen), findsOneWidget);
    expect(find.byType(TerminalView), findsNothing);
    expect(fake.sessions, containsAll(['main', 'second']));
    expect(fake.terminals.every((c) => c.closedByClient), isTrue);
  });

  testWidgets('a changed colour scheme and font size apply to the open terminal', (tester) async {
    final (_, _, container) = await pumpApp(tester, servers: [home]);
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    TerminalView view() => tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view().theme.background, themeNamed('Dark').background);

    final settings = container.read(settingsProvider.notifier);
    settings.update(container.read(settingsProvider).copyWith(theme: 'Solarized Light', fontSize: 20));
    await tester.pump();
    expect(view().theme.background, themeNamed('Solarized Light').background);
    expect(view().textStyle.fontSize, 20);
    expect(tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
        themeNamed('Solarized Light').background);
  });

  test('session descriptions', () {
    final now = DateTime.fromMillisecondsSinceEpoch(10000 * 1000);
    const s = SessionInfo(name: 'a', windows: 2, attached: 1, activity: 10000 - 300);
    expect(describeSession(s, now), '2 windows · open on another device · active 5 min ago');
    expect(describeSession(s, now, open: true), '2 windows · open here · active 5 min ago');
    expect(describeSession(const SessionInfo(name: 'b'), now), 'tmux session');
    expect([ago(5), ago(7200), ago(200000)], ['just now', '2 h ago', '2 d ago']);
  });
}
