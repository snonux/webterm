import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:xterm/xterm.dart';

import '../models.dart';
import '../state/providers.dart';
import '../terminal/terminal_session.dart';
import '../terminal/themes.dart';
import 'key_bar.dart';
import 'server_form.dart';
import 'settings_screen.dart';
import 'snippets_sheet.dart';

/// The open terminals: one is shown, the others are a tab away.
class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key});

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  /// Fingers on the terminal, for the pinch that changes the font size.
  final _pointers = <int, Offset>{};
  double? _pinchStartDistance;
  double _pinchStartFont = 0;

  /// The size while pinching; stored in the settings when the pinch ends.
  double? _liveFont;

  @override
  void initState() {
    super.initState();
    _keepScreenOn(ref.read(settingsProvider).keepScreenOn);
  }

  @override
  void dispose() {
    _keepScreenOn(false);
    super.dispose();
  }

  /// Best effort: without the plugin (tests, desktop) the screen simply
  /// follows the system's timeout.
  void _keepScreenOn(bool on) {
    WakelockPlus.toggle(enable: on).catchError((_) {});
  }

  double get _pinchDistance {
    final points = _pointers.values.toList();
    return (points[0] - points[1]).distance;
  }

  void _pointerDown(PointerDownEvent e) {
    // A long press may follow: see TerminalSession.prepareSelection.
    ref.read(terminalsProvider).current?.prepareSelection();
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) {
      _pinchStartDistance = _pinchDistance;
      _pinchStartFont = _liveFont ?? ref.read(settingsProvider).fontSize;
    }
  }

  void _pointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    final start = _pinchStartDistance;
    if (start == null || _pointers.length != 2 || start < 1) return;
    final size = (_pinchStartFont * _pinchDistance / start)
        .clamp(AppSettings.minFontSize, AppSettings.maxFontSize)
        .roundToDouble();
    if (size != _liveFont) setState(() => _liveFont = size);
  }

  void _pointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length >= 2 || _pinchStartDistance == null) return;
    _pinchStartDistance = null;
    final size = _liveFont;
    if (size == null) return;
    final settings = ref.read(settingsProvider);
    ref.read(settingsProvider.notifier).update(settings.copyWith(fontSize: size));
    setState(() => _liveFont = null);
  }

  Future<void> _paste(TerminalSession session) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) session.paste(text);
  }

  Future<void> _copy(TerminalSession session) async {
    final text = session.selectedText;
    if (text == null || text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    session.controller.clearSelection();
  }

  Future<void> _snippets(TerminalSession session) async {
    final snippet = await pickSnippet(context);
    if (snippet != null) session.sendSnippet(snippet);
  }

  void _close(TerminalSession session) {
    ref.read(terminalsProvider.notifier).close(session);
    if (ref.read(terminalsProvider).sessions.isEmpty) Navigator.of(context).maybePop();
  }

  void _menu(String action, TerminalSession session) {
    final settings = ref.read(settingsProvider);
    final update = ref.read(settingsProvider.notifier).update;
    switch (action) {
      case 'bigger':
        update(settings.copyWith(fontSize: settings.fontSize + 1));
      case 'smaller':
        update(settings.copyWith(fontSize: settings.fontSize - 1));
      case 'keys':
        update(settings.copyWith(showKeyBar: !settings.showKeyBar));
      case 'reconnect':
        session.reconnectNow();
      case 'close':
        _close(session);
      case 'settings':
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    }
  }

  List<Widget> _actions(TerminalSession session, AppSettings settings) => [
        ListenableBuilder(
          listenable: session.controller,
          builder: (context, _) => session.controller.selection == null
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy),
                  onPressed: () => _copy(session),
                ),
        ),
        IconButton(
            tooltip: 'Paste',
            icon: const Icon(Icons.content_paste),
            onPressed: () => _paste(session)),
        IconButton(
            tooltip: 'Snippets',
            icon: const Icon(Icons.bolt_outlined),
            onPressed: () => _snippets(session)),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (action) => _menu(action, session),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'bigger', child: Text('Larger text')),
            const PopupMenuItem(value: 'smaller', child: Text('Smaller text')),
            PopupMenuItem(
                value: 'keys',
                child: Text(settings.showKeyBar ? 'Hide key bar' : 'Show key bar')),
            if (session.state != LinkState.connected)
              const PopupMenuItem(value: 'reconnect', child: Text('Reconnect')),
            PopupMenuItem(
                value: 'close',
                child: Text(session.isPersistent ? 'Close (session keeps running)' : 'Close')),
            const PopupMenuItem(value: 'settings', child: Text('Settings')),
          ],
        ),
      ];

  /// The open terminals as chips; shown once there is more than one.
  Widget _tabs(TerminalsState terminals) => SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          children: [
            for (var i = 0; i < terminals.sessions.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InputChip(
                  label: Text(terminals.sessions[i].label),
                  selected: i == terminals.active,
                  showCheckmark: false,
                  onPressed: () => ref.read(terminalsProvider.notifier).activate(i),
                  onDeleted: () => _close(terminals.sessions[i]),
                  deleteButtonTooltipMessage: 'Close ${terminals.sessions[i].label}',
                ),
              ),
          ],
        ),
      );

  Widget _terminal(TerminalSession session, AppSettings settings) => Listener(
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerUp,
        onPointerCancel: _pointerUp,
        child: TerminalView(
          session.terminal,
          // A view of its own per terminal: scroll position and selection
          // must not carry over when switching tabs.
          key: ObjectKey(session),
          controller: session.controller,
          theme: themeNamed(settings.theme),
          textStyle: TerminalStyle(fontSize: _liveFont ?? settings.fontSize),
          autofocus: true,
          // Android keyboards report Backspace as a text deletion, not as
          // a key event; without this it would not reach the shell.
          deleteDetection: defaultTargetPlatform == TargetPlatform.android,
          padding: const EdgeInsets.symmetric(horizontal: 2),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final terminals = ref.watch(terminalsProvider);
    final settings = ref.watch(settingsProvider);
    ref.listen(settingsProvider.select((s) => s.keepScreenOn), (_, on) => _keepScreenOn(on));
    final session = terminals.current;
    if (session == null) return const Scaffold(body: SizedBox.shrink());
    final background = themeNamed(settings.theme).background;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => Scaffold(
        backgroundColor: background,
        appBar: AppBar(
          titleSpacing: 0,
          title: _Title(session: session),
          actions: _actions(session, settings),
        ),
        body: SafeArea(
          child: Column(children: [
            if (terminals.sessions.length > 1) _tabs(terminals),
            if (session.state != LinkState.connected)
              _StatusBanner(session: session, onClose: () => _close(session)),
            Expanded(child: _terminal(session, settings)),
            if (settings.showKeyBar) KeyBar(session: session),
          ]),
        ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.session});
  final TerminalSession session;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(session.label, overflow: TextOverflow.ellipsis),
      Text(session.shellTitle ?? session.server.name,
          style: small, overflow: TextOverflow.ellipsis),
    ]);
  }
}

/// Says why the terminal is not live, and offers the way out.
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.session, required this.onClose});
  final TerminalSession session;
  final VoidCallback onClose;

  String get _text => switch (session.state) {
        LinkState.connecting => 'Connecting…',
        LinkState.reconnecting => 'Reconnecting… ${session.error ?? ''}'.trim(),
        LinkState.ended => session.isPersistent
            ? 'Detached, or the session ended'
            : 'The shell exited',
        LinkState.authFailed => 'Login refused: ${session.error ?? ''}',
        LinkState.lost => session.error ?? 'Connection lost',
        LinkState.connected => '',
      };

  void _editServer(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ServerForm(server: session.server)));

  List<Widget> _buttons(BuildContext context) => switch (session.state) {
        LinkState.connecting => const [],
        LinkState.reconnecting => [
            TextButton(onPressed: session.reconnectNow, child: const Text('Retry now')),
          ],
        LinkState.authFailed => [
            TextButton(onPressed: () => _editServer(context), child: const Text('Edit server')),
            TextButton(onPressed: session.reconnectNow, child: const Text('Retry')),
          ],
        _ => [
            TextButton(onPressed: onClose, child: const Text('Close')),
            TextButton(
                onPressed: session.reconnectNow,
                child: Text(session.isPersistent ? 'Open again' : 'New shell')),
          ],
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final busy = session.state == LinkState.connecting ||
        session.state == LinkState.reconnecting;
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          if (busy)
            const SizedBox.square(
                dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          if (busy) const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_text, style: TextStyle(color: scheme.onSecondaryContainer)),
            ),
          ),
          ..._buttons(context),
        ]),
      ),
    );
  }
}
