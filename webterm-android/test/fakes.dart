/// A scripted stand-in for a webterm server, for tests without a network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:webterm/net/ttyd_connection.dart';
import 'package:webterm/net/ttyd_protocol.dart';

class FakeConnection implements TtydConnection {
  FakeConnection(this.args, this.columns, this.rows);

  final List<String> args;
  int columns;
  int rows;
  final _frames = StreamController<ServerFrame>();

  /// Everything the client typed, decoded.
  final typed = <String>[];

  @override
  int? closeCode;

  bool closedByClient = false;

  @override
  Stream<ServerFrame> get frames => _frames.stream;

  @override
  void input(List<int> data) => typed.add(utf8.decode(data));

  @override
  void resize(int columns, int rows) {
    this.columns = columns;
    this.rows = rows;
  }

  @override
  Future<void> close() async {
    closedByClient = true;
    if (!_frames.isClosed) await _frames.close();
  }

  @override
  Future<void> abort() => drop();

  /// The server prints [text].
  void output(String text) => outputBytes(utf8.encode(text));

  void outputBytes(List<int> bytes) =>
      _frames.add(OutputFrame(Uint8List.fromList(bytes)));

  /// The connection ends. 1005 is what Dart reports for a link that broke
  /// without a close frame; 1000 is ttyd ending the terminal because its
  /// program exited.
  Future<void> drop([int code = 1005]) async {
    closeCode = code;
    await _frames.close();
  }
}

/// Hands out [FakeConnection]s and answers the session API.
class FakeServer {
  /// tmux sessions "on the server".
  final sessions = <String>['main'];

  /// Whether the server has webterm-session; without it requests get a
  /// shell prompt and no reply.
  bool hasApi = true;

  /// Thrown by the next opens while set. Usually a [TtydException]; any
  /// other object stands for an unexpected error.
  Object? failure;

  /// While set, an open does not finish until it completes: a slow network.
  Future<void>? gate;

  final connections = <FakeConnection>[];
  final endpoints = <Endpoint>[];

  /// Terminal (non-API) connections, oldest first.
  List<FakeConnection> get terminals => connections
      .where((c) => c.args.isEmpty || c.args.first == 'attach')
      .toList();

  Future<TtydConnection> open(
    Endpoint endpoint, {
    List<String> args = const [],
    int columns = 80,
    int rows = 24,
  }) async {
    endpoints.add(endpoint);
    final failure = this.failure;
    if (failure != null) throw failure;
    final connection = FakeConnection(args, columns, rows);
    await gate;
    connections.add(connection);
    scheduleMicrotask(() => _answer(connection));
    return connection;
  }

  void _answer(FakeConnection c) {
    final verb = c.args.isEmpty ? '' : c.args.first;
    if (verb == 'attach') {
      if (!sessions.contains(c.args[1])) sessions.add(c.args[1]);
      return;
    }
    if (verb.isEmpty) return;
    if (!hasApi) return c.output('user@host ~> ');
    c.output('WEBTERM-API:${jsonEncode(_reply(c.args))}\r\n');
    c.drop(1000);
  }

  Map<String, dynamic> _reply(List<String> args) {
    switch (args.first) {
      case 'info':
        return {'ok': true, 'api': 1, 'sessions': true};
      case 'list':
        return {
          'ok': true,
          'sessions': [
            for (final s in sessions)
              {'name': s, 'windows': 1, 'attached': 0, 'created': 1, 'activity': 0},
          ],
        };
      case 'kill':
        return sessions.remove(args[1])
            ? {'ok': true}
            : {'ok': false, 'error': 'no such session'};
    }
    return {'ok': false, 'error': 'unknown request'};
  }
}

/// Lets queued microtasks and zero-length timers run.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));
