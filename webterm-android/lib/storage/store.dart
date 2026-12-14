/// Where the app keeps its data: non-secret settings in shared
/// preferences, passwords in the Android keystore-backed secure storage.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Passwords, one per server id. An interface so tests need no keystore.
abstract class SecretStore {
  Future<String> read(String id);
  Future<void> write(String id, String password);
  Future<void> delete(String id);
}

class KeystoreSecrets implements SecretStore {
  const KeystoreSecrets();
  static const _storage = FlutterSecureStorage();

  String _key(String id) => 'password.$id';

  @override
  Future<String> read(String id) async => await _storage.read(key: _key(id)) ?? '';

  @override
  Future<void> write(String id, String password) =>
      _storage.write(key: _key(id), value: password);

  @override
  Future<void> delete(String id) => _storage.delete(key: _key(id));
}

class MemorySecrets implements SecretStore {
  final _values = <String, String>{};

  @override
  Future<String> read(String id) async => _values[id] ?? '';

  @override
  Future<void> write(String id, String password) async => _values[id] = password;

  @override
  Future<void> delete(String id) async => _values.remove(id);
}

/// Servers, settings and snippets as JSON strings in shared preferences.
class Prefs {
  Prefs(this._prefs);
  final SharedPreferences _prefs;

  static const _servers = 'servers';
  static const _settings = 'settings';
  static const _snippets = 'snippets';

  List<ServerProfile> get servers => _list(_servers, ServerProfile.fromJson);

  Future<void> saveServers(List<ServerProfile> servers) =>
      _prefs.setString(_servers, jsonEncode(servers));

  List<Snippet> get snippets => _list(_snippets, Snippet.fromJson);

  Future<void> saveSnippets(List<Snippet> snippets) =>
      _prefs.setString(_snippets, jsonEncode(snippets));

  AppSettings get settings {
    final text = _prefs.getString(_settings);
    if (text == null) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } on FormatException {
      return const AppSettings(); // not JSON
    } on TypeError {
      return const AppSettings(); // JSON of another shape
    }
  }

  Future<void> saveSettings(AppSettings settings) =>
      _prefs.setString(_settings, jsonEncode(settings));

  /// The stored JSON list under [key], decoded item by item. A missing or
  /// unreadable list is empty and an item of the wrong shape is left out,
  /// so damaged data never keeps the app from starting and costs no more
  /// than the damaged item.
  List<T> _list<T>(String key, T Function(Map<String, dynamic>) fromJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(_prefs.getString(key) ?? '[]');
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    final items = <T>[];
    for (final item in decoded) {
      try {
        items.add(fromJson(item as Map<String, dynamic>));
      } on TypeError {
        continue;
      }
    }
    return items;
  }
}
