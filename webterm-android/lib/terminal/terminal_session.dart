/// One open terminal: the screen buffer, its connection, and keeping the
/// two together across network drops.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import '../models.dart';
import '../net/ttyd_connection.dart';
import '../net/ttyd_protocol.dart';
import 'keys.dart';
import 'mouse.dart';

enum LinkState {
  connecting,
  connected,

  /// The link dropped; a new attempt is scheduled or running.
  reconnecting,

  /// The server ended the terminal: the shell exited, tmux detached or
  /// ended, or the session could not be attached.
  ended,

  /// The login was refused. Not retried: repeating a wrong password only
  /// locks accounts.
  authFailed,

  /// A plain shell lost its link. Its shell died with the connection, so
  /// there is nothing to reconnect to.
  lost,
}

/// Waits between reconnect attempts; the last one repeats.
const reconnectDelays = [
  Duration.zero,
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
];

/// Undoes the modes the previous attachment left in the local terminal
/// (mouse reporting, alternate screen, colours) before tmux redraws.
const _resetBeforeReattach =
    '\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?1049l\x1b[0m\x1b[2J\x1b[H';

class TerminalSession extends ChangeNotifier {
  TerminalSession({
    required this.server,
    required this.endpoint,
    this.sessionName,
    this.tmuxMouse = true,
    this.open = openTtyd,
    this.onBell,
  }) {
    terminal = _SessionTerminal(
      maxLines: 10000,
      onBell: () => onBell?.call(),
      beforePaste: _clearModifiers,
    );
    terminal.onOutput = _typed;
    terminal.mouseHandler = mouseHandler;
    terminal.onResize = (columns, rows, _, _) => _connection?.resize(columns, rows);
    terminal.onTitleChange = _retitle;
  }

  final ServerProfile server;

  /// Resolved when a connection is opened, so a changed password is used
  /// by the next reconnect.
  final Future<Endpoint> Function() endpoint;

  /// The tmux session to attach to; null for a plain shell.
  final String? sessionName;
  final bool tmuxMouse;
  final TtydOpener open;
  final VoidCallback? onBell;

  late final Terminal terminal;
  final controller = TerminalController();

  LinkState state = LinkState.connecting;

  /// The last failure, shown while reconnecting or after giving up.
  String? error;

  /// The title the shell set (OSC 0/2), if any.
  String? shellTitle;

  /// One-shot modifiers from the key bar: they apply to the next key.
  bool ctrl = false;
  bool alt = false;

  TtydConnection? _connection;
  StreamSubscription<ServerFrame>? _frames;
  Timer? _retry;
  int _attempt = 0;
  bool _everAttached = false;
  bool _disposed = false;

  /// Bumped whenever a connection attempt starts or the session closes, so
  /// a slow attempt that finishes late can tell it was superseded.
  int _generation = 0;

  /// Decodes output as a stream: a character split across frames is held
  /// back until its remaining bytes arrive.
  late ByteConversionSink _decoder = _newDecoder();

  bool get isPersistent => sessionName != null;

  String get label => sessionName ?? 'shell';

  List<String> get _args => sessionName == null
      ? const []
      : ['attach', sessionName!, if (tmuxMouse) 'mouse'];

  /// Starts the first connection.
  void start() => unawaited(_connect());

  Future<void> _connect() async {
    final generation = ++_generation;
    _retry?.cancel();
    try {
      final connection = await open(
        await endpoint(),
        args: _args,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
      );
      if (generation != _generation || _disposed) {
        unawaited(connection.close());
        return;
      }
      _attach(connection);
    } on TtydException catch (e) {
      if (generation != _generation || _disposed) return;
      _failed(e);
    } on Object catch (e) {
      // Anything else (the keystore refusing to give the password, a bug
      // in a plugin) must not leave the terminal "connecting" for ever:
      // it is shown and retried like a network error.
      if (generation != _generation || _disposed) return;
      _failed(TtydException(TtydFailure.network, 'Connection error ($e)'));
    }
  }

  void _attach(TtydConnection connection) {
    if (_everAttached) terminal.write(_resetBeforeReattach);
    _everAttached = true;
    _decoder = _newDecoder();
    _connection = connection;
    _frames = connection.frames.listen(
      _onFrame,
      onDone: () => _closed(connection),
      onError: (_) => _closed(connection),
      cancelOnError: true,
    );
    // The view may have been laid out (or the keyboard opened) while this
    // connection was still being made: those resizes had nowhere to go, so
    // the size is sent again now.
    connection.resize(terminal.viewWidth, terminal.viewHeight);
    _attempt = 0;
    error = null;
    _set(LinkState.connected);
  }

  void _onFrame(ServerFrame frame) {
    if (frame is OutputFrame) _decoder.add(frame.data);
  }

  ByteConversionSink _newDecoder() => const Utf8Decoder(allowMalformed: true)
      .startChunkedConversion(_TerminalSink(terminal));

  void _failed(TtydException e) {
    error = e.message;
    if (e.kind == TtydFailure.auth) return _set(LinkState.authFailed);
    _scheduleRetry();
  }

  void _closed(TtydConnection connection) {
    if (connection != _connection || _disposed) return;
    _connection = null;
    _frames = null;
    // Not retried: reattaching would recreate a session that was ended
    // on purpose.
    if (serverEnded(connection.closeCode)) return _set(LinkState.ended);
    if (!isPersistent) {
      // ttyd ends a plain shell's socket without a close code, so an
      // exited shell and a lost link look the same here.
      error = 'The shell ended: it exited, or the connection was lost';
      return _set(LinkState.lost);
    }
    error = 'Connection lost';
    _scheduleRetry();
  }

  void _scheduleRetry() {
    final delay = reconnectDelays[_attempt.clamp(0, reconnectDelays.length - 1)];
    _attempt++;
    _set(LinkState.reconnecting);
    _retry = Timer(delay, _connect);
  }

  /// Connects again at once: the user asked, or the app came back to the
  /// foreground and should not sit out a backoff delay. For a plain shell
  /// this starts a new shell.
  void reconnectNow() {
    if (state == LinkState.connected || _disposed) return;
    _attempt = 1;
    _set(LinkState.reconnecting);
    unawaited(_connect());
  }

  /// Cuts the link as a lost network would, to exercise reconnecting.
  @visibleForTesting
  Future<void> dropLink() async => _connection?.abort();

  /// What the terminal emits goes to the server. Typed input takes the
  /// one-shot modifiers and uses them up, whatever its length (an emoji or
  /// a swiped word is sent as it is, but Ctrl must not stay armed for the
  /// key after it). Reports the terminal writes by itself (mouse, focus,
  /// status replies) start with ESC and are not typing: a tap on the
  /// screen must not use up a waiting Ctrl. A pasted character looks typed
  /// here, so [_SessionTerminal] has the modifiers dropped before a paste.
  void _typed(String data) {
    final report = data.length > 1 && data.codeUnitAt(0) == 0x1b;
    final out = report ? data : applyModifiers(data, ctrl: ctrl, alt: alt);
    if (!report) _clearModifiers();
    _connection?.input(utf8.encode(out));
  }

  void _clearModifiers() {
    if (!ctrl && !alt) return;
    ctrl = alt = false;
    notifyListeners();
  }

  /// Handles a tap on a key of the key bar.
  void pressKey(ExtraKey key) {
    switch (key.kind) {
      case ExtraKeyKind.ctrl:
        ctrl = !ctrl;
        notifyListeners();
      case ExtraKeyKind.alt:
        alt = !alt;
        notifyListeners();
      case ExtraKeyKind.text:
        terminal.textInput(key.text);
      case ExtraKeyKind.terminal:
        // The terminal encodes the modifiers itself (e.g. Ctrl-Left), so
        // they are taken here and must not be applied again in _typed.
        final withCtrl = ctrl, withAlt = alt;
        ctrl = alt = false;
        terminal.keyInput(key.key, ctrl: withCtrl, alt: withAlt);
        if (withCtrl || withAlt) notifyListeners();
    }
  }

  /// Sends text as if pasted (bracketed when the shell asked for it).
  void paste(String text) => terminal.paste(text);

  /// Sends a snippet; Enter is typed, not pasted, so it runs the line. The
  /// paste before it drops a waiting Alt, which would make it Alt-Enter.
  void sendSnippet(Snippet snippet) {
    terminal.paste(snippet.text);
    if (snippet.enter) terminal.keyInput(TerminalKey.enter);
  }

  /// Makes every line selectable again; called when a finger lands on the
  /// terminal, before a long press can select. xterm.dart 4.0.0 marks a
  /// line as removed when a program scrolls its own screen (tmux, less,
  /// an editor): the line is moved by assignment, and overwriting its old
  /// slot detaches it. A selection that starts on such a line counts as
  /// gone, so nothing could be copied from most of a tmux screen.
  /// Assigning a line to its own slot attaches it again.
  void prepareSelection() {
    final lines = terminal.buffer.lines;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.attached) lines[i] = line;
    }
  }

  /// The selected text, or null without a selection.
  String? get selectedText {
    final selection = controller.selection;
    return selection == null ? null : terminal.buffer.getText(selection);
  }

  void _retitle(String title) {
    shellTitle = title.isEmpty ? null : title;
    notifyListeners();
  }

  void _set(LinkState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  /// Closes the connection. A tmux session keeps running on the server.
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _retry?.cancel();
    unawaited(_frames?.cancel());
    unawaited(_connection?.close());
    controller.dispose();
    super.dispose();
  }
}

/// A terminal that calls [beforePaste] ahead of every paste. A paste and a
/// typed key reach [onOutput] alike, so with Ctrl waiting a pasted "c"
/// would be sent as Ctrl-C. Done here and not in [TerminalSession.paste]
/// because xterm.dart's view also pastes by itself, on Ctrl-V from a
/// hardware keyboard.
class _SessionTerminal extends Terminal {
  _SessionTerminal({required this.beforePaste, super.maxLines, super.onBell});
  final VoidCallback beforePaste;

  @override
  void paste(String text) {
    beforePaste();
    super.paste(text);
  }
}

/// Feeds decoded output into the terminal.
class _TerminalSink implements Sink<String> {
  _TerminalSink(this._terminal);
  final Terminal _terminal;

  @override
  void add(String text) => _terminal.write(text);

  @override
  void close() {}
}
