/// The session API of a webterm server (image/webterm-session).
///
/// A request is a websocket opened with URL arguments ("list", "kill
/// NAME", "info"); the server prints one line, "WEBTERM-API:" and a JSON
/// object, and closes. It rides on the terminal's own connection and login,
/// so the app needs no second port, path or account.
library;

import 'dart:async';
import 'dart:convert';

import '../models.dart';
import 'ttyd_connection.dart';
import 'ttyd_protocol.dart';

const apiMark = 'WEBTERM-API:';

class SessionApiException implements Exception {
  const SessionApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The decoded reply in terminal [output], or null if there is none yet.
Map<String, dynamic>? parseApiReply(String output) {
  final match = RegExp('$apiMark(\\{.*\\})').firstMatch(output);
  if (match == null) return null;
  try {
    return jsonDecode(match.group(1)!) as Map<String, dynamic>;
  } on FormatException {
    return null;
  }
}

class SessionApi {
  SessionApi(this.endpoint, {this.open = openTtyd, this.timeout = const Duration(seconds: 8)});

  final Endpoint endpoint;
  final TtydOpener open;

  /// A server without the API starts a shell and never replies, so no
  /// answer within this time means "not supported".
  final Duration timeout;

  /// What the server supports. Connection and login errors are thrown as
  /// [TtydException]; a server that is reachable but has no API yields
  /// [ServerInfo.none].
  Future<ServerInfo> info() async {
    final reply = await _request(const ['info']);
    if (reply == null || reply['ok'] != true) return ServerInfo.none;
    return ServerInfo(
      api: (reply['api'] as num?)?.toInt() ?? 0,
      sessions: reply['sessions'] == true,
    );
  }

  Future<List<SessionInfo>> list() async {
    final reply = _checked(await _request(const ['list']));
    final sessions = reply['sessions'] as List<dynamic>? ?? const [];
    return [for (final s in sessions) SessionInfo.fromJson(s as Map<String, dynamic>)];
  }

  Future<void> kill(String name) async {
    _checked(await _request(['kill', name]));
  }

  Map<String, dynamic> _checked(Map<String, dynamic>? reply) {
    if (reply == null) {
      throw const SessionApiException('The server does not support sessions');
    }
    if (reply['ok'] != true) {
      throw SessionApiException(reply['error'] as String? ?? 'The request failed');
    }
    return reply;
  }

  /// Sends one request and reads its reply line; null when none came.
  ///
  /// Waits for the first of: a reply, the server closing, the timeout. An
  /// explicit listener, not "await for" over Stream.timeout: breaking out
  /// of that never completes under a fake clock, which the tests use.
  Future<Map<String, dynamic>?> _request(List<String> args) async {
    // Wide, so the reply line is not wrapped by the pty.
    final connection = await open(endpoint, args: args, columns: 500, rows: 24);
    final output = StringBuffer();
    final finished = Completer<void>();
    void finish() {
      if (!finished.isCompleted) finished.complete();
    }

    final frames = connection.frames.listen((frame) {
      if (frame is! OutputFrame) return;
      output.write(utf8.decode(frame.data, allowMalformed: true));
      if (parseApiReply(output.toString()) != null) finish();
    }, onDone: finish, onError: (_) => finish());
    final timer = Timer(timeout, finish);
    await finished.future;
    timer.cancel();
    unawaited(frames.cancel());
    unawaited(connection.close());
    return parseApiReply(output.toString());
  }
}
