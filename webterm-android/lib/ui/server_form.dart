import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../net/session_api.dart';
import '../net/ttyd_connection.dart';
import '../state/providers.dart';

/// Adds or edits a server. Saving tries the login first, so a typo shows
/// up here and not as a failing terminal later.
class ServerForm extends ConsumerStatefulWidget {
  const ServerForm({super.key, this.server});

  /// The server to edit; null adds one.
  final ServerProfile? server;

  @override
  ConsumerState<ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends ConsumerState<ServerForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.server?.name);
  late final _url = TextEditingController(text: widget.server?.url);
  late final _user = TextEditingController(text: widget.server?.username);
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;

  /// Why the last check failed; saving again then skips the check.
  String? _problem;

  @override
  void initState() {
    super.initState();
    final server = widget.server;
    if (server != null) unawaited(_loadPassword(server));
  }

  /// Fills in the stored password, unless the user was faster and has
  /// typed one already. A keystore that cannot be read leaves the field
  /// empty: the password is then simply entered again.
  Future<void> _loadPassword(ServerProfile server) async {
    final String stored;
    try {
      stored = await ref.read(secretsProvider).read(server.id);
    } on Exception {
      return;
    }
    if (mounted && _password.text.isEmpty) _password.text = stored;
  }

  @override
  void dispose() {
    for (final c in [_name, _url, _user, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  ServerProfile _profile() {
    final uri = normalizeBaseUrl(_url.text);
    final name = _name.text.trim();
    return ServerProfile(
      id: widget.server?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.isEmpty ? uri.host : name,
      url: uri.toString(),
      username: _user.text.trim(),
    );
  }

  /// Null when the server answers and accepts the login, else the reason.
  Future<String?> _check(ServerProfile profile) async {
    final endpoint =
        Endpoint(profile.uri, username: profile.username, password: _password.text);
    try {
      await SessionApi(endpoint, open: ref.read(openerProvider)).info();
      return null;
    } on TtydException catch (e) {
      return e.message;
    } on Object catch (e) {
      // Never leave the form stuck on "Checking…".
      return 'Connection error ($e)';
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final profile = _profile();
    final skipCheck = _problem != null;
    setState(() => _busy = true);
    final problem = skipCheck ? null : await _check(profile);
    if (!mounted) return;
    if (problem != null) {
      return setState(() {
        _busy = false;
        _problem = problem;
      });
    }
    await ref.read(serversProvider.notifier).save(profile, _password.text);
    if (mounted) Navigator.of(context).pop();
  }

  /// A changed field makes the earlier failure stale: check again.
  void _edited(String _) {
    if (_problem != null) setState(() => _problem = null);
  }

  Widget _passwordField() => TextFormField(
        controller: _password,
        obscureText: !_showPassword,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: _edited,
        decoration: InputDecoration(
          labelText: 'Password',
          suffixIcon: IconButton(
            tooltip: _showPassword ? 'Hide password' : 'Show password',
            icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
        ),
      );

  List<Widget> _notices() => [
        if (_url.text.trim().startsWith('http://'))
          const _Notice(Icons.lock_open,
              'http:// sends your password and everything you type unencrypted.'),
        if (_problem != null)
          _Notice(Icons.error_outline,
              '$_problem. Correct it, or tap Save again to keep it as it is.'),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.server == null ? 'Add server' : 'Edit server')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onChanged: (v) => setState(() => _problem = null),
            validator: (v) => validateServerUrl(v ?? ''),
            decoration: const InputDecoration(
                labelText: 'Address', hintText: 'https://term.example.org'),
          ),
          TextFormField(
            controller: _user,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: _edited,
            decoration: const InputDecoration(
                labelText: 'User name', helperText: 'The same login as in the browser'),
          ),
          _passwordField(),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(
                labelText: 'Name (optional)', helperText: 'How the server is listed'),
          ),
          const SizedBox(height: 16),
          ..._notices(),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Checking…' : (_problem == null ? 'Save' : 'Save anyway')),
          ),
        ]),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ]),
      );
}
