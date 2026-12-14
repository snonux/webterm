import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models.dart';
import '../state/providers.dart';
import '../terminal/themes.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Widget _fontSize(AppSettings s, void Function(AppSettings) update) => ListTile(
        title: Text('Font size: ${s.fontSize.toStringAsFixed(0)}'),
        subtitle: Slider(
          min: AppSettings.minFontSize,
          max: AppSettings.maxFontSize,
          divisions: (AppSettings.maxFontSize - AppSettings.minFontSize).toInt(),
          value: s.fontSize,
          onChanged: (v) => update(s.copyWith(fontSize: v)),
        ),
      );

  Widget _theme(AppSettings s, void Function(AppSettings) update) => ListTile(
        title: const Text('Colours'),
        trailing: DropdownButton<String>(
          value: terminalThemes.containsKey(s.theme) ? s.theme : 'Dark',
          onChanged: (v) => update(s.copyWith(theme: v)),
          items: [
            for (final name in terminalThemes.keys)
              DropdownMenuItem(value: name, child: Text(name)),
          ],
        ),
      );

  List<Widget> _switches(AppSettings s, void Function(AppSettings) update) => [
        SwitchListTile(
          title: const Text('Key bar'),
          subtitle: const Text('Esc, Tab, Ctrl, Alt, arrows and more above the keyboard'),
          value: s.showKeyBar,
          onChanged: (v) => update(s.copyWith(showKeyBar: v)),
        ),
        SwitchListTile(
          title: const Text('Keep the screen on'),
          subtitle: const Text('While a terminal is shown'),
          value: s.keepScreenOn,
          onChanged: (v) => update(s.copyWith(keepScreenOn: v)),
        ),
        SwitchListTile(
          title: const Text('Swipe scrolls session history'),
          subtitle: const Text('Turns on tmux mouse mode in sessions opened from now on. '
              'Off: a swipe sends arrow keys'),
          value: s.tmuxMouse,
          onChanged: (v) => update(s.copyWith(tmuxMouse: v)),
        ),
        SwitchListTile(
          title: const Text('Vibrate on bell'),
          value: s.vibrateOnBell,
          onChanged: (v) => update(s.copyWith(vibrateOnBell: v)),
        ),
      ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final update = ref.read(settingsProvider.notifier).update;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(children: [
        _fontSize(settings, update),
        _theme(settings, update),
        ..._switches(settings, update),
        const Divider(),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) => ListTile(
            title: const Text('Webterm'),
            subtitle: Text(snapshot.hasData
                ? 'Version ${snapshot.data!.version} (${snapshot.data!.buildNumber})'
                : ''),
          ),
        ),
      ]),
    );
  }
}
