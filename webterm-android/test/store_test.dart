import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webterm/models.dart';
import 'package:webterm/state/providers.dart';
import 'package:webterm/storage/store.dart';

import 'fakes.dart';

Future<Prefs> prefsWith(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return Prefs(await SharedPreferences.getInstance());
}

const home = ServerProfile(id: 'h', name: 'Home', url: 'https://term.example.org/', username: 'u');

void main() {
  group('stored data', () {
    test('servers, settings and snippets survive a round trip', () async {
      final prefs = await prefsWith({});
      await prefs.saveServers([home]);
      await prefs.saveSettings(const AppSettings(theme: 'Gruvbox'));
      await prefs.saveSnippets([const Snippet(name: 'up', text: 'uptime', enter: false)]);
      expect(prefs.servers.single.url, home.url);
      expect(prefs.settings.theme, 'Gruvbox');
      expect([prefs.snippets.single.text, prefs.snippets.single.enter], ['uptime', false]);
    });

    test('damaged entries never keep the app from starting', () async {
      for (final bad in ['not json', '{"a":1}', '[1, 2]', '[{"id": 5}]', '"text"', '[null]']) {
        final prefs = await prefsWith({'servers': bad, 'settings': bad, 'snippets': bad});
        expect(prefs.servers, isEmpty, reason: 'servers: $bad');
        expect(prefs.snippets.every((s) => s.text.isEmpty), isTrue, reason: 'snippets: $bad');
        expect(prefs.settings.fontSize, const AppSettings().fontSize, reason: 'settings: $bad');
      }
      final prefs = await prefsWith({'settings': '{"fontSize": "big", "theme": 7}'});
      expect(prefs.settings.theme, const AppSettings().theme);
    });

    test('a readable server next to a damaged one is kept', () async {
      final prefs = await prefsWith({
        'servers': '[{"id": 5}, {"id": "h", "name": "Home", "url": "https://term.example.org/"}]',
      });
      expect(prefs.servers.map((s) => s.id), ['h']);
    });
  });

  group('tabs', () {
    test('closing another tab keeps the shown terminal shown', () async {
      final container = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(await prefsWith({})),
        secretsProvider.overrideWithValue(MemorySecrets()),
        openerProvider.overrideWithValue(FakeServer().open),
      ]);
      addTearDown(container.dispose);
      final tabs = container.read(terminalsProvider.notifier);
      for (final name in ['a', 'b', 'c']) {
        tabs.open(home, name);
      }
      String? shown() => container.read(terminalsProvider).current?.sessionName;
      tabs.activate(1);
      tabs.close(container.read(terminalsProvider).sessions.first);
      expect(shown(), 'b');
      tabs.close(container.read(terminalsProvider).current!);
      expect(shown(), 'c');
      tabs.close(container.read(terminalsProvider).current!);
      expect(shown(), isNull);
    });
  });

  group('removing a server', () {
    test('closes its terminals and forgets its password', () async {
      final prefs = await prefsWith({});
      final fake = FakeServer();
      final secrets = MemorySecrets();
      final container = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(prefs),
        secretsProvider.overrideWithValue(secrets),
        openerProvider.overrideWithValue(fake.open),
      ]);
      addTearDown(container.dispose);
      const other = ServerProfile(id: 'o', name: 'Other', url: 'https://other.example.org/');
      final servers = container.read(serversProvider.notifier);
      await servers.save(home, 'secret');
      await servers.save(other, '');
      final terminals = container.read(terminalsProvider.notifier);
      terminals.open(home, 'main');
      terminals.open(other, 'main');
      await settle();

      await servers.remove(home);
      await settle();
      expect(container.read(terminalsProvider).sessions.map((s) => s.server.id), ['o']);
      expect(fake.terminals.first.closedByClient, isTrue);
      expect(fake.terminals.last.closedByClient, isFalse);
      expect(await secrets.read('h'), '');
      expect(prefs.servers.map((s) => s.id), ['o']);
    });
  });
}
