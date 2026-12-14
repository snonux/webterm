/// The whole app on a device or emulator, against a real webterm server.
///
///     flutter test integration_test -d DEVICE \
///       --dart-define=WEBTERM_URL=http://10.0.2.2:17681
///
/// (10.0.2.2 is the emulator's name for the host.) Add
/// --dart-define=WEBTERM_USER=... and WEBTERM_PASSWORD=... for a server
/// with a login; --dart-define-from-file keeps the password out of the
/// command line. The test wipes the app's stored servers first, starts a
/// tmux session of its own and ends it again.
library;

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webterm/app.dart';
import 'package:webterm/main.dart' as app;
import 'package:webterm/state/providers.dart';
import 'package:webterm/terminal/terminal_session.dart';
import 'package:webterm/ui/key_bar.dart';
import 'package:webterm/ui/server_form.dart';
import 'package:webterm/ui/sessions_screen.dart';
import 'package:xterm/xterm.dart';

const url = String.fromEnvironment('WEBTERM_URL');
const user = String.fromEnvironment('WEBTERM_USER');
const password = String.fromEnvironment('WEBTERM_PASSWORD');

/// Pumps frames until [condition] holds. Not pumpAndSettle: a terminal's
/// blinking cursor and a progress spinner never settle.
Future<void> until(WidgetTester tester, bool Function() condition, String what,
    {int seconds = 30}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for $what; on screen: ${visibleTexts(tester)}');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The texts on screen, for a failure message that says where the app is.
List<String?> visibleTexts(WidgetTester tester) =>
    tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList();

/// Taps [finder] once it is there and has stopped moving: a tap during a
/// page transition or a button's entrance animation lands beside it.
Future<void> tapWhenShown(WidgetTester tester, Finder finder, String what) async {
  await until(tester, () => finder.evaluate().isNotEmpty, what);
  await tester.pump(const Duration(milliseconds: 600));
  await tester.tap(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final name = 'e2e-dev-${Random().nextInt(1 << 30)}';

  testWidgets('server, session, typing, reconnect, tabs, end', (tester) async {
    expect(url, isNotEmpty, reason: 'pass --dart-define=WEBTERM_URL=...');
    await (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    await app.main();
    await tester.pump(const Duration(seconds: 1));
    final container = ProviderScope.containerOf(tester.element(find.byType(WebtermApp)));
    TerminalSession current() => container.read(terminalsProvider).current!;
    String screen() => current().terminal.buffer.getText();
    Future<void> run(String command, String expected) async {
      current().terminal.textInput(command);
      current().terminal.keyInput(TerminalKey.enter);
      await until(tester, () => screen().contains(expected), 'output "$expected"');
    }

    // Add the server: saving logs in for real and stores the password in
    // the keystore.
    await tapWhenShown(tester, find.text('Add server'), 'the empty start page');
    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), url);
    await tester.enterText(find.widgetWithText(TextFormField, 'User name'), user);
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), password);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name (optional)'), 'Test server');
    await tapWhenShown(tester, find.text('Save'), 'the Save button');
    await until(tester, () => find.byType(ServerForm).evaluate().isEmpty, 'the form to close');
    expect(find.text('Test server'), findsOneWidget);
    expect(await const FlutterSecureStorage().readAll(), hasLength(1));

    // Start a session and use it.
    await tapWhenShown(tester, find.text('Test server'), 'the server');
    await tapWhenShown(tester, find.text('New session'), 'the session list');
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty, 'the name dialog');
    // Let the dialog finish opening and take the focus: text entered
    // before that is replaced by the suggested name.
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.byType(TextField), name);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(name), findsOneWidget);
    await tapWhenShown(tester, find.text('Start'), 'the Start button');
    // A failing run must not leave its session on the server.
    addTearDown(() async {
      try {
        final api = await container.read(serversProvider.notifier).api(current().server);
        await api.kill(name);
      } on Object {
        // Ended by the test itself, as it should be.
      }
    });
    await until(tester, () => find.byType(TerminalView).evaluate().isNotEmpty, 'the terminal');
    expect(current().sessionName, name);
    await until(tester, () => current().state == LinkState.connected, 'the connection');
    await until(tester, () => screen().trim().isNotEmpty, 'a prompt');
    await run('echo DEVICE_""ONE', 'DEVICE_ONE');

    // tmux draws for the size of this screen, keyboard included: the
    // terminal's rows and columns arrived at the server.
    final size = '${current().terminal.viewWidth}x${current().terminal.viewHeight}';
    await run("tmux display-message -p 'size=#{client_width}x#{client_height}'", 'size=$size');

    // The key bar: a pipe from the bar, then Ctrl-C from the bar's Ctrl.
    current().terminal.textInput('echo x1 ');
    // The bar is wider than a phone: the pipe key is reached by scrolling.
    final bar = find.descendant(of: find.byType(KeyBar), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('|'), 80, scrollable: bar);
    await tester.tap(find.text('|'));
    await tester.scrollUntilVisible(find.text('Ctrl'), -80, scrollable: bar);
    await run(' tr 1 2', 'x2');
    await run('sleep 600', 'sleep 600');
    await tester.tap(find.text('Ctrl'));
    await tester.pump(const Duration(milliseconds: 100));
    current().terminal.textInput('c');
    await run('echo DEVICE_""TWO', 'DEVICE_TWO'); // only runs once sleep is gone

    // A lost link: the app reattaches and tmux shows the same screen.
    await current().dropLink();
    await until(tester, () => current().state != LinkState.connected, 'the drop', seconds: 10);
    await until(tester, () => current().state == LinkState.connected, 'the reconnect');
    await until(tester, () => screen().contains('DEVICE_TWO'), 'the screen after reattaching');
    await run('echo DEVICE_""THREE', 'DEVICE_THREE');

    // A plain shell as a second tab, then close it.
    container.read(terminalsProvider.notifier).open(current().server, null);
    await until(tester, () => find.byType(InputChip).evaluate().length == 2, 'two tabs');
    await until(tester, () => current().state == LinkState.connected, 'the plain shell');
    await run('echo DEVICE_""SHELL', 'DEVICE_SHELL');
    await tapWhenShown(tester, find.byTooltip('Close shell'), 'the shell tab');
    await until(tester, () => find.byType(InputChip).evaluate().isEmpty, 'one terminal again');

    // Close the terminal: the session keeps running and is listed.
    await tapWhenShown(tester, find.byTooltip('More'), 'the menu button');
    await tapWhenShown(tester, find.text('Close (session keeps running)'), 'the menu');
    await until(tester, () => find.byType(SessionsScreen).evaluate().isNotEmpty &&
        find.text(name).evaluate().isNotEmpty, 'the session in the list');

    // End it.
    await tapWhenShown(tester, find.byTooltip('End session $name'), 'the end button');
    await tapWhenShown(tester, find.text('End'), 'the confirmation');
    await until(tester, () => find.text(name).evaluate().isEmpty, 'the session to be gone');
  });
}
