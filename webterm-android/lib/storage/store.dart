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

  List<ServerProfile> get servers =>
      _list(_servers).map(ServerProfile.fromJson).toList();

  Future<void> saveServers(List<ServerProfile> servers) =>
      _prefs.setString(_servers, jsonEncode(servers));

  List<Snippet> get snippets => _list(_snippets).map(Snippet.fromJson).toList();

  Future<void> saveSnippets(List<Snippet> snippets) =>
      _prefs.setString(_snippets, jsonEncode(snippets));

  AppSettings get settings {
    final text = _prefs.getString(_settings);
    if (text == null) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } on FormatException {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) =>
      _prefs.setString(_settings, jsonEncode(settings));

  /// A stored JSON list of objects; empty when missing or unreadable, so a
  /// damaged entry never keeps the app from starting.
  List<Map<String, dynamic>> _list(String key) {
    final text = _prefs.getString(key);
    if (text == null) return const [];
    try {
      return (jsonDecode(text) as List<dynamic>).cast<Map<String, dynamic>>();
    } on FormatException {
      return const [];
    }
  }
}
