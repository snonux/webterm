import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../state/providers.dart';

/// Shows the saved snippets; returns the one to send, or null.
Future<Snippet?> pickSnippet(BuildContext context) => showModalBottomSheet<Snippet>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SnippetsSheet(),
    );

class _SnippetsSheet extends ConsumerWidget {
  const _SnippetsSheet();

  Future<void> _edit(BuildContext context, WidgetRef ref, [int? index]) async {
    final snippets = ref.read(snippetsProvider);
    final result = await showDialog<Snippet>(
      context: context,
      builder: (_) => _SnippetDialog(snippet: index == null ? null : snippets[index]),
    );
    if (result == null) return;
    final notifier = ref.read(snippetsProvider.notifier);
    index == null ? notifier.add(result) : notifier.replace(index, result);
  }

  Widget _tile(BuildContext context, WidgetRef ref, int index, Snippet snippet) => ListTile(
        title: Text(snippet.name),
        subtitle: Text(snippet.text, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => Navigator.pop(context, snippet),
        trailing: PopupMenuButton<String>(
          tooltip: 'Snippet options',
          onSelected: (action) => action == 'edit'
              ? _edit(context, ref, index)
              : ref.read(snippetsProvider.notifier).removeAt(index),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snippets = ref.watch(snippetsProvider);
    return SafeArea(
      child: ListView(shrinkWrap: true, children: [
        if (snippets.isEmpty)
          const ListTile(
            subtitle: Text('Save commands you type often and send them with one tap.'),
          ),
        for (var i = 0; i < snippets.length; i++) _tile(context, ref, i, snippets[i]),
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New snippet'),
          onTap: () => _edit(context, ref),
        ),
      ]),
    );
  }
}

class _SnippetDialog extends StatefulWidget {
  const _SnippetDialog({this.snippet});
  final Snippet? snippet;

  @override
  State<_SnippetDialog> createState() => _SnippetDialogState();
}

class _SnippetDialogState extends State<_SnippetDialog> {
  late final _name = TextEditingController(text: widget.snippet?.name);
  late final _text = TextEditingController(text: widget.snippet?.text);
  late bool _enter = widget.snippet?.enter ?? true;

  void _save() {
    if (_text.text.isEmpty) return;
    final name = _name.text.trim();
    Navigator.pop(
      context,
      Snippet(name: name.isEmpty ? _text.text : name, text: _text.text, enter: _enter),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.snippet == null ? 'New snippet' : 'Edit snippet'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _text,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: const InputDecoration(labelText: 'Text to send'),
          ),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name (optional)'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Press Enter after it'),
            value: _enter,
            onChanged: (v) => setState(() => _enter = v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      );
}
