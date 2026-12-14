/// Application state (Riverpod, as in the other apps).
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../net/session_api.dart';
import '../net/ttyd_connection.dart';
import '../storage/store.dart';
import '../terminal/terminal_session.dart';

/// Overridden in main() with the loaded preferences.
final prefsProvider = Provider<Prefs>((ref) => throw UnimplementedError());

final secretsProvider = Provider<SecretStore>((ref) => const KeystoreSecrets());

/// How connections are opened; tests override it with a fake server.
final openerProvider = Provider<TtydOpener>((ref) => openTtyd);

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(prefsProvider).settings;

  void update(AppSettings settings) {
    state = settings;
    ref.read(prefsProvider).saveSettings(settings);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class ServersNotifier extends Notifier<List<ServerProfile>> {
  @override
  List<ServerProfile> build() => ref.read(prefsProvider).servers;

  /// Adds the server or replaces the one with the same id.
  Future<void> save(ServerProfile server, String password) async {
    await ref.read(secretsProvider).write(server.id, password);
    final exists = state.any((s) => s.id == server.id);
    state = exists
        ? [for (final s in state) s.id == server.id ? server : s]
        : [...state, server];
    await ref.read(prefsProvider).saveServers(state);
  }

  /// The address and login of [server] as stored now. Read at every
  /// connection, so an edited password or address is used by the next
  /// reconnect.
  Future<Endpoint> endpoint(ServerProfile server) async {
    final current = state.firstWhere((s) => s.id == server.id, orElse: () => server);
    final password = await ref.read(secretsProvider).read(server.id);
    return Endpoint(current.uri, username: current.username, password: password);
  }

  /// The session API of [server].
  Future<SessionApi> api(ServerProfile server) async =>
      SessionApi(await endpoint(server), open: ref.read(openerProvider));

  /// Removes the server, its password and its open terminals: without
  /// the password they could only fail to reconnect.
  Future<void> remove(ServerProfile server) async {
    ref.read(terminalsProvider.notifier).closeServer(server);
    state = [for (final s in state) if (s.id != server.id) s];
    await ref.read(prefsProvider).saveServers(state);
    await ref.read(secretsProvider).delete(server.id);
  }
}

final serversProvider =
    NotifierProvider<ServersNotifier, List<ServerProfile>>(ServersNotifier.new);

class SnippetsNotifier extends Notifier<List<Snippet>> {
  @override
  List<Snippet> build() => ref.read(prefsProvider).snippets;

  void _set(List<Snippet> snippets) {
    state = snippets;
    ref.read(prefsProvider).saveSnippets(snippets);
  }

  void add(Snippet snippet) => _set([...state, snippet]);

  void replace(int index, Snippet snippet) =>
      _set([for (var i = 0; i < state.length; i++) i == index ? snippet : state[i]]);

  void removeAt(int index) =>
      _set([for (var i = 0; i < state.length; i++) if (i != index) state[i]]);
}

final snippetsProvider =
    NotifierProvider<SnippetsNotifier, List<Snippet>>(SnippetsNotifier.new);

/// The terminals open in the app and which one is shown.
class TerminalsState {
  const TerminalsState([this.sessions = const [], this.active = 0]);

  final List<TerminalSession> sessions;
  final int active;

  TerminalSession? get current => sessions.isEmpty ? null : sessions[active];
}

class TerminalsNotifier extends Notifier<TerminalsState> {
  /// The open terminals again, for the dispose callback: a notifier's
  /// state must not be read while its provider is being disposed.
  final _open = <TerminalSession>{};

  @override
  TerminalsState build() {
    ref.onDispose(() {
      for (final s in _open) {
        s.dispose();
      }
    });
    return const TerminalsState();
  }

  /// Shows the terminal for [name] on [server] (null: a plain shell),
  /// opening it unless it is open already. Plain shells are never shared:
  /// each request starts a new one.
  void open(ServerProfile server, String? name) {
    final existing = name == null
        ? -1
        : state.sessions.indexWhere(
            (s) => s.server.id == server.id && s.sessionName == name);
    if (existing >= 0) return activate(existing);
    final session = TerminalSession(
      server: server,
      endpoint: () => ref.read(serversProvider.notifier).endpoint(server),
      sessionName: name,
      tmuxMouse: ref.read(settingsProvider).tmuxMouse,
      open: ref.read(openerProvider),
      onBell: _bell,
    )..start();
    _open.add(session);
    state = TerminalsState([...state.sessions, session], state.sessions.length);
  }

  void _bell() {
    if (ref.read(settingsProvider).vibrateOnBell) HapticFeedback.vibrate();
  }

  void activate(int index) => state = TerminalsState(state.sessions, index);

  /// Closes the terminal's connection. A tmux session keeps running. The
  /// terminal that is shown stays shown; only when it is the one closed
  /// does its neighbour take its place.
  void close(TerminalSession session) {
    final shown = state.current;
    final rest = [for (final s in state.sessions) if (s != session) s];
    final kept = shown == null ? -1 : rest.indexOf(shown);
    final last = rest.isEmpty ? 0 : rest.length - 1;
    state = TerminalsState(rest, kept >= 0 ? kept : state.active.clamp(0, last));
    _open.remove(session);
    session.dispose();
  }

  /// Closes the terminals attached to a session that was just ended.
  void closeNamed(ServerProfile server, String name) => _closeWhere(
      (s) => s.server.id == server.id && s.sessionName == name);

  /// Closes every terminal on [server].
  void closeServer(ServerProfile server) =>
      _closeWhere((s) => s.server.id == server.id);

  void _closeWhere(bool Function(TerminalSession) gone) =>
      state.sessions.where(gone).toList().forEach(close);

  /// The app is in the foreground again: Android may have cut the sockets
  /// while it was not, so waiting terminals reconnect at once.
  void resumeAll() {
    for (final s in state.sessions) {
      if (s.state == LinkState.reconnecting) s.reconnectNow();
    }
  }
}

final terminalsProvider =
    NotifierProvider<TerminalsNotifier, TerminalsState>(TerminalsNotifier.new);
