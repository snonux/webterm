import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../net/ttyd_connection.dart';
import '../state/providers.dart';
import 'server_form.dart';
import 'terminal_screen.dart';

/// What the server answered: its abilities and its sessions.
class _Listing {
  const _Listing(this.info, this.sessions);
  final ServerInfo info;
  final List<SessionInfo> sessions;
}

/// The sessions on one server: attach, start, end.
class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key, required this.server});
  final ServerProfile server;

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  late Future<_Listing> _listing = _load();

  Future<_Listing> _load() async {
    final api = await ref.read(serversProvider.notifier).api(widget.server);
    final info = await api.info();
    return _Listing(info, info.sessions ? await api.list() : const []);
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() {
      _listing = next;
    });
    await next.catchError((_) => const _Listing(ServerInfo.none, []));
  }

  /// Opens the terminal and reloads on return: sessions may have been
  /// started or ended meanwhile.
  Future<void> _open(String? name) async {
    ref.read(terminalsProvider.notifier).open(widget.server, name);
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const TerminalScreen()));
    if (mounted) await _refresh();
  }

  Future<void> _create(List<SessionInfo> existing) async {
    final taken = existing.map((s) => s.name).toSet();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(taken: taken),
    );
    if (name != null) await _open(name);
  }

  Future<void> _kill(SessionInfo session) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('End session ${session.name}?'),
        content: const Text('Everything running in it is stopped.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('End')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await (await ref.read(serversProvider.notifier).api(widget.server)).kill(session.name);
      ref.read(terminalsProvider.notifier).closeNamed(widget.server, session.name);
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    if (mounted) await _refresh();
  }

  bool _isOpen(String name) => ref.watch(terminalsProvider).sessions.any(
      (s) => s.server.id == widget.server.id && s.sessionName == name);

  Widget _sessionTile(SessionInfo session) => ListTile(
        leading: Icon(_isOpen(session.name) ? Icons.terminal : Icons.tab_outlined),
        title: Text(session.name),
        subtitle: Text(describeSession(session, DateTime.now(), open: _isOpen(session.name))),
        onTap: () => _open(session.name),
        trailing: IconButton(
          tooltip: 'End session ${session.name}',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => _kill(session),
        ),
      );

  Widget _shellTile(bool sessions) => ListTile(
        leading: const Icon(Icons.chevron_right),
        title: const Text('Plain shell'),
        subtitle: Text(sessions
            ? 'Not kept: ends when the connection does'
            : 'Ends when the connection does'),
        onTap: () => _open(null),
      );

  Widget _list(_Listing listing) => RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(children: [
          if (!listing.info.sessions)
            const ListTile(
              leading: Icon(Icons.info_outline),
              subtitle: Text('This server does not offer sessions that survive a '
                  'lost connection (it needs webterm 0.4 or newer with tmux).'),
            ),
          if (listing.info.sessions && listing.sessions.isEmpty)
            const ListTile(
              leading: Icon(Icons.info_outline),
              subtitle: Text('No sessions yet. A session keeps running when the '
                  'phone locks or the network changes.'),
            ),
          ...listing.sessions.map(_sessionTile),
          const Divider(),
          _shellTile(listing.info.sessions),
        ]),
      );

  Widget _error(Object error) {
    final auth = error is TtydException && error.kind == TtydFailure.auth;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(auth ? Icons.lock_outline : Icons.cloud_off, size: 48),
          const SizedBox(height: 16),
          Text('$error', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Wrap(spacing: 12, children: [
            OutlinedButton(onPressed: _editServer, child: const Text('Edit server')),
            FilledButton(onPressed: _refresh, child: const Text('Try again')),
          ]),
        ]),
      ),
    );
  }

  Future<void> _editServer() async {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ServerForm(server: _current)));
    if (mounted) await _refresh();
  }

  /// The profile as stored now: it may have been edited from here.
  ServerProfile get _current => ref.read(serversProvider).firstWhere(
      (s) => s.id == widget.server.id,
      orElse: () => widget.server);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Listing>(
      future: _listing,
      builder: (context, snapshot) {
        final listing = snapshot.data;
        final loading = snapshot.connectionState != ConnectionState.done;
        return Scaffold(
          appBar: AppBar(title: Text(widget.server.name), actions: [
            IconButton(
                tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _refresh),
          ]),
          body: loading
              ? const Center(child: CircularProgressIndicator())
              : snapshot.hasError
                  ? _error(snapshot.error!)
                  : _list(listing!),
          floatingActionButton: !loading && listing != null && listing.info.sessions
              ? FloatingActionButton.extended(
                  onPressed: () => _create(listing.sessions),
                  icon: const Icon(Icons.add),
                  label: const Text('New session'),
                )
              : null,
        );
      },
    );
  }
}

/// One line about a session: windows, who shows it, last activity.
String describeSession(SessionInfo s, DateTime now, {bool open = false}) {
  final parts = <String>[
    if (s.windows != 1) '${s.windows} windows',
    if (open)
      'open here'
    else if (s.attached > 0)
      'open on another device',
    if (s.activity > 0) 'active ${ago(now.millisecondsSinceEpoch ~/ 1000 - s.activity)}',
  ];
  return parts.isEmpty ? 'tmux session' : parts.join(' · ');
}

/// "just now", "5 min ago", "3 h ago", "2 d ago".
String ago(int seconds) {
  if (seconds < 60) return 'just now';
  if (seconds < 3600) return '${seconds ~/ 60} min ago';
  if (seconds < 86400) return '${seconds ~/ 3600} h ago';
  return '${seconds ~/ 86400} d ago';
}

/// Asks for a new session's name.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.taken});
  final Set<String> taken;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name =
      TextEditingController(text: widget.taken.contains('main') ? '' : 'main');
  String? _error;

  void _submit() {
    final name = _name.text.trim();
    final error = !isValidSessionName(name)
        ? 'Letters, digits, - and _ only (at most 32)'
        : widget.taken.contains(name)
            ? 'This session exists already'
            : null;
    if (error != null) return setState(() => _error = error);
    Navigator.pop(context, name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New session'),
        content: TextField(
          controller: _name,
          autofocus: true,
          autocorrect: false,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: 'Name', errorText: _error),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Start')),
        ],
      );
}
