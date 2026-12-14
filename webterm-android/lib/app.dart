import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'state/providers.dart';
import 'ui/servers_screen.dart';

class WebtermApp extends ConsumerStatefulWidget {
  const WebtermApp({super.key});

  @override
  ConsumerState<WebtermApp> createState() => _WebtermAppState();
}

class _WebtermAppState extends ConsumerState<WebtermApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in the foreground: reconnect now instead of after a backoff.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(terminalsProvider.notifier).resumeAll();
    }
  }

  ThemeData _theme(Brightness brightness) => ThemeData(
        colorSchemeSeed: const Color(0xFF2E7D32),
        brightness: brightness,
        useMaterial3: true,
      );

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Webterm',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const ServersScreen(),
      );
}
