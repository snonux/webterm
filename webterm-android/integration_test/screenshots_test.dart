/// Takes the store listing's screenshots on a device or emulator, against
/// a running webterm server (the local container: nothing of a real
/// installation appears in them). From webterm-android/:
///
///     flutter drive --driver=test_driver/integration_test.dart \
///       --target=integration_test/screenshots_test.dart -d DEVICE \
///       --dart-define=WEBTERM_URL=http://10.0.2.2:17681
///
/// It wipes the app's stored servers, and starts and ends the tmux
/// sessions "main" and "build" on that server.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webterm/app.dart';
import 'package:webterm/main.dart' as app;
import 'package:webterm/models.dart';
import 'package:webterm/state/providers.dart';
import 'package:webterm/terminal/terminal_session.dart';
import 'package:webterm/ui/server_form.dart';
import 'package:webterm/ui/sessions_screen.dart';
import 'package:webterm/ui/settings_screen.dart';
import 'package:xterm/xterm.dart';

const url = String.fromEnvironment('WEBTERM_URL');

Future<void> until(WidgetTester tester, bool Function() condition, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $what');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// One pass over the screens the store listing shows.
class Shots {
  Shots(this.tester, this.binding, this.container);

  final WidgetTester tester;
  final IntegrationTestWidgetsFlutterBinding binding;
  final ProviderContainer container;

  /// Shown in the pictures in place of the test server's address.
  late final server = ServerProfile(id: 'shots', name: 'term.example.org', url: url);

  NavigatorState get navigator => tester.state<NavigatorState>(find.byType(Navigator));
  TerminalSession get current => container.read(terminalsProvider).current!;

  /// Several frames before the picture: one pump after a state change
  /// can still show the frame from before it.
  Future<void> shot(String name) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await binding.takeScreenshot(name);
  }

  Future<void> run(String command, String expected) async {
    await until(tester, () => current.state == LinkState.connected, 'the connection');
    current.terminal.textInput(command);
    current.terminal.keyInput(TerminalKey.enter);
    await until(tester, () => current.terminal.buffer.getText().contains(expected),
        'output "$expected"');
  }

  /// The form, with an example address instead of the test server's.
  Future<void> form() async {
    navigator.push(MaterialPageRoute<void>(builder: (_) => const ServerForm()));
    await until(tester, () => find.byType(ServerForm).evaluate().isNotEmpty, 'the form');
    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), 'https://term.example.org');
    await tester.enterText(find.widgetWithText(TextFormField, 'User name'), 'alice');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'correct horse');
    await shot('5');
    navigator.pop();
  }

  /// Two sessions with something on screen, and the list of them.
  Future<void> sessions() async {
    await container.read(serversProvider.notifier).save(server, '');
    final terminals = container.read(terminalsProvider.notifier);
    terminals.open(server, 'build');
    navigator.push(MaterialPageRoute<void>(builder: (_) => SessionsScreen(server: server)));
    await tester.pump(const Duration(seconds: 1));
    await run('clear; echo started; sleep 3600 & disown', 'started');
    terminals.open(server, 'main');
    await run("clear; ls --color=always -l /; printf 'do%s\\n' ne", 'done');
    await until(tester, () => find.text('main').evaluate().isNotEmpty &&
        find.text('build').evaluate().isNotEmpty, 'both sessions listed');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump(const Duration(seconds: 2));
    await shot('2');
  }

  /// The terminal with tabs, in two colour schemes. The keyboard is
  /// hidden: it is not part of Flutter's surface and would be a black
  /// half screen in the picture.
  Future<void> terminal() async {
    await tester.tap(find.text('main'));
    await until(tester, () => find.byType(TerminalView).evaluate().isNotEmpty, 'the terminal');
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await tester.pump(const Duration(seconds: 1));
    await run("clear; ls --color=always -l /; printf 'rea%s\\n' dy", 'ready');
    await shot('1');
    final settings = container.read(settingsProvider.notifier);
    settings.update(container.read(settingsProvider).copyWith(theme: 'Solarized Light'));
    await shot('3');
    settings.update(container.read(settingsProvider).copyWith(theme: 'Dark'));
  }

  Future<void> settings() async {
    navigator.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await until(tester, () => find.byType(SettingsScreen).evaluate().isNotEmpty, 'settings');
    await shot('4');
  }

  Future<void> endSessions() async {
    final api = await container.read(serversProvider.notifier).api(server);
    await api.kill('main');
    await api.kill('build');
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('store screenshots', (tester) async {
    expect(url, isNotEmpty, reason: 'pass --dart-define=WEBTERM_URL=...');
    await (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    await app.main();
    await tester.pump(const Duration(seconds: 1));
    await binding.convertFlutterSurfaceToImage();
    final shots = Shots(tester, binding,
        ProviderScope.containerOf(tester.element(find.byType(WebtermApp))));
    await shots.form();
    await shots.sessions();
    await shots.terminal();
    await shots.settings();
    await shots.endSessions();
  });
}
