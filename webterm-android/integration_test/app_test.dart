/// The whole app on a device or emulator, against a real webterm server.
///
///     flutter test integration_test -d DEVICE \
///       --dart-define=WEBTERM_URL=http://10.0.2.2:17681
///
/// (10.0.2.2 is the emulator's name for the host.) Add
/// --dart-define=WEBTERM_USER=... and WEBTERM_PASSWORD=... for a server
/// with a login; --dart-define-from-file keeps the password out of the
/// command line. The test wipes the app's stored servers first, starts a
/// tmux session of its own and ends it again. Every user-facing feature
/// has a step in [Run]; the steps run in one app launch, in order.
library;

import 'dart:math';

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

/// One run through the app. Each method is a step a user would take.
class Run {
  Run(this.tester, this.container, this.name);

  final WidgetTester tester;
  final ProviderContainer container;

  /// The tmux session this run starts and ends.
  final String name;

  TerminalSession get current => container.read(terminalsProvider).current!;
  AppSettings get settings => container.read(settingsProvider);
  String get screen => current.terminal.buffer.getText();

  Future<void> wait(bool Function() condition, String what, {int seconds = 30}) =>
      until(tester, condition, what, seconds: seconds);

  Future<void> tap(Finder finder, String what) => tapWhenShown(tester, finder, what);

  /// Types [command] and Enter, and waits for [expected] on the screen.
  Future<void> run(String command, String expected) async {
    current.terminal.textInput(command);
    current.terminal.keyInput(TerminalKey.enter);
    await wait(() => screen.contains(expected), 'output "$expected"');
  }

  /// tmux's idea of the client's size is the screen's: resizes arrive.
  Future<void> sizeMatches() {
    final size = '${current.terminal.viewWidth}x${current.terminal.viewHeight}';
    return run("clear; tmux display-message -p 'size=#{client_width}x#{client_height}'",
        'size=$size');
  }

  /// Saving logs in for real and stores the password in the keystore.
  Future<void> addServer() async {
    await tap(find.text('Add server'), 'the empty start page');
    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), url);
    await tester.enterText(find.widgetWithText(TextFormField, 'User name'), user);
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), password);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name (optional)'), 'Test server');
    await tap(find.text('Save'), 'the Save button');
    await wait(() => find.byType(ServerForm).evaluate().isEmpty, 'the form to close');
    expect(find.text('Test server'), findsOneWidget);
    expect(await const FlutterSecureStorage().readAll(), hasLength(1));
  }

  Future<void> startSession() async {
    await tap(find.text('Test server'), 'the server');
    await tap(find.text('New session'), 'the session list');
    await wait(() => find.byType(TextField).evaluate().isNotEmpty, 'the name dialog');
    // Let the dialog finish opening and take the focus: text entered
    // before that is replaced by the suggested name.
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.byType(TextField), name);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(name), findsOneWidget);
    await tap(find.text('Start'), 'the Start button');
    await wait(() => find.byType(TerminalView).evaluate().isNotEmpty, 'the terminal');
    expect(current.sessionName, name);
    await wait(() => current.state == LinkState.connected, 'the connection');
    await wait(() => screen.trim().isNotEmpty, 'a prompt');
    await run('echo DEVICE_""ONE', 'DEVICE_ONE');
    await sizeMatches();
  }

  /// A pipe from the bar (reached by scrolling it), then Ctrl-C from the
  /// bar's Ctrl; hiding and showing the bar.
  Future<void> keyBar() async {
    current.terminal.textInput('echo x1 ');
    final bar = find.descendant(of: find.byType(KeyBar), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('|'), 80, scrollable: bar);
    await tester.tap(find.text('|'));
    await tester.scrollUntilVisible(find.text('Ctrl'), -80, scrollable: bar);
    await run(' tr 1 2', 'x2');
    await run('sleep 600', 'sleep 600');
    await tester.tap(find.text('Ctrl'));
    await tester.pump(const Duration(milliseconds: 100));
    current.terminal.textInput('c');
    await run('echo DEVICE_""TWO', 'DEVICE_TWO'); // only runs once sleep is gone

    await menu('Hide key bar');
    await wait(() => find.byType(KeyBar).evaluate().isEmpty, 'the bar to go');
    await menu('Show key bar');
    await wait(() => find.byType(KeyBar).evaluate().isNotEmpty, 'the bar to return');
  }

  Future<void> menu(String item) async {
    await tap(find.byTooltip('More'), 'the menu button');
    await tap(find.text(item), 'menu item "$item"');
  }

  /// Paste from the clipboard, and a snippet made and sent through the UI.
  Future<void> pasteAndSnippet() async {
    await Clipboard.setData(const ClipboardData(text: 'echo PASTED_""OK'));
    await tap(find.byTooltip('Paste'), 'the paste button');
    await run('', 'PASTED_OK');

    await tap(find.byTooltip('Snippets'), 'the snippets button');
    await tap(find.text('New snippet'), 'the snippet sheet');
    await wait(() => find.widgetWithText(TextField, 'Text to send').evaluate().isNotEmpty,
        'the snippet dialog');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.widgetWithText(TextField, 'Text to send'), 'echo SNIP_""OK');
    await tap(find.text('Save'), 'the snippet Save button');
    await tap(find.text('echo SNIP_""OK').first, 'the new snippet');
    await wait(() => screen.contains('SNIP_OK'), 'the snippet to run');
    expect(container.read(snippetsProvider), hasLength(1));
  }

  /// The menu's "Larger text", a pinch, and a colour scheme; after each
  /// size change tmux must know the new size.
  Future<void> fontAndColours() async {
    final before = settings.fontSize;
    await menu('Larger text');
    await wait(() => settings.fontSize == before + 1, 'the larger font');
    await tester.pump(const Duration(milliseconds: 500));
    await sizeMatches();

    final centre = tester.getCenter(find.byType(TerminalView));
    final one = await tester.createGesture(pointer: 11);
    final two = await tester.createGesture(pointer: 12);
    await one.down(centre - const Offset(60, 0));
    await two.down(centre + const Offset(60, 0));
    for (var i = 0; i < 5; i++) {
      await one.moveBy(const Offset(-12, 0));
      await two.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await one.up();
    await two.up();
    await wait(() => settings.fontSize > before + 1, 'the pinched font size');
    container.read(settingsProvider.notifier).update(settings.copyWith(fontSize: before));
    current.controller.clearSelection();
    await tester.pump(const Duration(milliseconds: 500));
    await sizeMatches();

    container.read(settingsProvider.notifier).update(settings.copyWith(theme: 'Dracula'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<TerminalView>(find.byType(TerminalView)).theme.background,
        const Color(0xFF282A36));
    container.read(settingsProvider.notifier).update(settings.copyWith(theme: 'Dark'));
  }

  /// A swipe scrolls tmux's history (its copy mode shows a position like
  /// [12/180]); a long press selects a word, and Copy puts it on the
  /// clipboard.
  Future<void> scrollAndCopy() async {
    await run('seq 1 300; echo SEQ_""DONE', 'SEQ_DONE');
    await tester.drag(find.byType(TerminalView), const Offset(0, 300));
    await wait(() => RegExp(r'\[\d+/\d+\]').hasMatch(screen), 'tmux scrolling its history');
    current.terminal.textInput('q'); // leave tmux's copy mode
    await wait(() => !RegExp(r'\[\d+/\d+\]').hasMatch(screen), 'the live screen again');

    await run('clear; echo COPYWORD', 'COPYWORD\n');
    // Wait for the prompt after it: a selection is dropped when its line
    // is redrawn, as in any terminal.
    await tester.pump(const Duration(seconds: 1));
    // The row that holds the output, not the one with the command.
    final row = screen.split('\n').indexWhere((line) => line.startsWith('COPYWORD'));
    expect(row, isNonNegative);
    final box = tester.getRect(find.byType(TerminalView));
    final rowHeight = box.height / current.terminal.viewHeight;
    await tester.longPressAt(box.topLeft + Offset(30, rowHeight * (row + 0.5)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(current.selectedText, 'COPYWORD');
    await tap(find.byTooltip('Copy'), 'the copy button');
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    expect(copied?.text, 'COPYWORD');
  }

  /// A lost link: the app reattaches and tmux shows the same screen.
  Future<void> reconnect() async {
    await run('clear; echo DEVICE_""KEPT', 'DEVICE_KEPT');
    await current.dropLink();
    await wait(() => current.state != LinkState.connected, 'the drop', seconds: 10);
    await wait(() => current.state == LinkState.connected, 'the reconnect');
    await wait(() => screen.contains('DEVICE_KEPT'), 'the screen after reattaching');
    await run('echo DEVICE_""THREE', 'DEVICE_THREE');
  }

  /// A plain shell as a second tab, closed again; then the session's
  /// terminal is closed and the session is still listed.
  Future<void> tabsAndClose() async {
    container.read(terminalsProvider.notifier).open(current.server, null);
    await wait(() => find.byType(InputChip).evaluate().length == 2, 'two tabs');
    await wait(() => current.state == LinkState.connected, 'the plain shell');
    await run('echo DEVICE_""SHELL', 'DEVICE_SHELL');
    await tap(find.byTooltip('Close shell'), 'the shell tab');
    await wait(() => find.byType(InputChip).evaluate().isEmpty, 'one terminal again');

    await menu('Close (session keeps running)');
    await wait(() => find.byType(SessionsScreen).evaluate().isNotEmpty &&
        find.text(name).evaluate().isNotEmpty, 'the session in the list');
  }

  Future<void> endSession() async {
    await tap(find.byTooltip('End session $name'), 'the end button');
    await tap(find.text('End'), 'the confirmation');
    await wait(() => find.text(name).evaluate().isEmpty, 'the session to be gone');
  }

  /// Only against a server with a login: a wrong password is refused when
  /// saving, and the stored one stays in use.
  Future<void> wrongPassword() async {
    if (user.isEmpty) return;
    await tap(find.byTooltip('Server options'), 'the server menu');
    await tap(find.text('Edit'), 'Edit');
    await wait(() => find.byType(ServerForm).evaluate().isNotEmpty, 'the form');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'not-the-password');
    await tap(find.text('Save'), 'the Save button');
    await wait(() => find.textContaining('Wrong user name or password').evaluate().isNotEmpty,
        'the refused login');
    await tester.pageBack();
    await wait(() => find.byType(ServerForm).evaluate().isEmpty, 'the form to close');
    final api = await container.read(serversProvider.notifier).api(
        container.read(serversProvider).single);
    expect((await api.info()).sessions, isTrue);
  }

  Future<void> removeServer() async {
    await tap(find.byTooltip('Server options'), 'the server menu');
    await tap(find.text('Remove'), 'Remove');
    await tap(find.widgetWithText(FilledButton, 'Remove'), 'the confirmation');
    await wait(() => find.text('Add server').evaluate().isNotEmpty, 'the empty start page');
    expect(container.read(serversProvider), isEmpty);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every feature, in one run', (tester) async {
    expect(url, isNotEmpty, reason: 'pass --dart-define=WEBTERM_URL=...');
    await (await SharedPreferences.getInstance()).clear();
    await const FlutterSecureStorage().deleteAll();
    await app.main();
    await tester.pump(const Duration(seconds: 1));
    final container = ProviderScope.containerOf(tester.element(find.byType(WebtermApp)));
    final run = Run(tester, container, 'e2e-dev-${Random().nextInt(1 << 30)}');

    await run.addServer();
    // A failing run must not leave its session on the server.
    final api = await container.read(serversProvider.notifier).api(
        container.read(serversProvider).single);
    addTearDown(() => api.kill(run.name).catchError((Object _) {}));
    await run.startSession();
    await run.keyBar();
    await run.pasteAndSnippet();
    await run.fontAndColours();
    await run.scrollAndCopy();
    await run.reconnect();
    await run.tabsAndClose();
    await run.endSession();
    await tester.pageBack();
    await run.wrongPassword();
    await run.removeServer();
  });
}
