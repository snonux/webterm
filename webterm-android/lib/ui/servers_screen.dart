import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../state/providers.dart';
import 'server_form.dart';
import 'sessions_screen.dart';
import 'settings_screen.dart';

/// The start page: the servers the user added.
class ServersScreen extends ConsumerStatefulWidget {
  const ServersScreen({super.key});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends ConsumerState<ServersScreen> {
  @override
  void initState() {
    super.initState();
    // With a single server there is nothing to choose: go straight to its
    // sessions. Back still leads here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final servers = ref.read(serversProvider);
      if (mounted && servers.length == 1) _open(servers.single);
    });
  }

  void _open(ServerProfile server) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SessionsScreen(server: server)));

  void _edit([ServerProfile? server]) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => ServerForm(server: server)));

  Future<void> _remove(ServerProfile server) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${server.name}?'),
        content: const Text(
            'The server and its saved password are removed from this phone. '
            'Sessions on the server keep running.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (yes == true) await ref.read(serversProvider.notifier).remove(server);
  }

  Widget _tile(ServerProfile server) => ListTile(
        leading: const Icon(Icons.dns_outlined),
        title: Text(server.name),
        subtitle: Text(server.username.isEmpty
            ? server.uri.toString()
            : '${server.username} @ ${server.uri.host}'),
        onTap: () => _open(server),
        trailing: PopupMenuButton<String>(
          tooltip: 'Server options',
          onSelected: (action) => action == 'edit' ? _edit(server) : _remove(server),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'remove', child: Text('Remove')),
          ],
        ),
      );

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.terminal, size: 64),
            const SizedBox(height: 16),
            const Text(
              'Add your webterm server to open a terminal on it. '
              'Use the same address, user name and password as in the browser.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.add),
              label: const Text('Add server'),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(serversProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Webterm'), actions: [
        IconButton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
      ]),
      body: servers.isEmpty ? _empty() : ListView(children: servers.map(_tile).toList()),
      floatingActionButton: servers.isEmpty
          ? null
          : FloatingActionButton(
              tooltip: 'Add server',
              onPressed: _edit,
              child: const Icon(Icons.add),
            ),
    );
  }
}
