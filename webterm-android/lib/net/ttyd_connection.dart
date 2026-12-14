/// One authenticated websocket to a ttyd server.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ttyd_protocol.dart';

/// Why a connection could not be made, so the UI can react differently to
/// a wrong password than to a tunnel.
enum TtydFailure { auth, network, protocol }

class TtydException implements Exception {
  const TtydException(this.kind, this.message);
  final TtydFailure kind;
  final String message;

  @override
  String toString() => message;
}

/// Address and login of a server: all a connection needs.
class Endpoint {
  const Endpoint(this.base, {this.username = '', this.password = ''});

  final Uri base;
  final String username;
  final String password;

  /// The same basic-auth login the web UI uses, sent on the token request
  /// and on the websocket handshake. A reverse proxy in front of ttyd
  /// checks it on both; ttyd's own -c option checks it too.
  Map<String, String> get headers => username.isEmpty
      ? const {}
      : {HttpHeaders.authorizationHeader: basicAuth(username, password)};
}

/// Opens connections. A type of its own so tests can supply a fake.
typedef TtydOpener = Future<TtydConnection> Function(
  Endpoint endpoint, {
  List<String> args,
  int columns,
  int rows,
});

/// A live terminal connection: frames in, input and resizes out.
abstract class TtydConnection {
  /// Server messages. Closes when the connection ends, for any reason.
  Stream<ServerFrame> get frames;

  /// The websocket close code once [frames] is done: 1000 when the server
  /// closed on purpose (the shell exited), anything else for a lost link.
  int? get closeCode;

  void input(List<int> data);
  void resize(int columns, int rows);
  Future<void> close();

  /// Ends the connection the way a lost network looks to the owner (a
  /// close code other than 1000). For tests of the reconnect path.
  Future<void> abort();
}

const _connectTimeout = Duration(seconds: 15);

/// Dead links are noticed by a missing pong instead of at the next key press.
const _pingInterval = Duration(seconds: 20);

/// Fetches a token, then opens and authenticates the websocket.
Future<TtydConnection> openTtyd(
  Endpoint endpoint, {
  List<String> args = const [],
  int columns = 80,
  int rows = 24,
}) async {
  final client = HttpClient()..connectionTimeout = _connectTimeout;
  try {
    final token = await _fetchToken(client, endpoint).timeout(_connectTimeout);
    final socket = await WebSocket.connect(
      wsUri(endpoint.base, args).toString(),
      protocols: const [ttydSubprotocol],
      headers: endpoint.headers,
      customClient: client,
    ).timeout(_connectTimeout);
    socket.pingInterval = _pingInterval;
    socket.add(initFrame(token, columns, rows));
    return _SocketConnection(socket);
  } on TtydException {
    client.close(force: true);
    rethrow;
  } on TimeoutException {
    client.close(force: true);
    throw const TtydException(TtydFailure.network, 'The server did not answer in time');
  } on WebSocketException catch (e) {
    client.close(force: true);
    throw TtydException(TtydFailure.protocol, 'No terminal at this address (${e.message})');
  } on IOException catch (e) {
    // SocketException, HandshakeException (TLS), HttpException.
    client.close(force: true);
    throw TtydException(TtydFailure.network, _describe(e));
  }
}

String _describe(IOException e) {
  if (e is SocketException) return 'Cannot reach the server (${e.message})';
  if (e is TlsException) return 'TLS error (${e.message})';
  return 'Connection error ($e)';
}

Future<String> _fetchToken(HttpClient client, Endpoint endpoint) async {
  final request = await client.getUrl(tokenUri(endpoint.base));
  endpoint.headers.forEach(request.headers.set);
  final response = await request.close();
  final body = await utf8.decodeStream(response);
  if (response.statusCode == HttpStatus.unauthorized ||
      response.statusCode == HttpStatus.forbidden) {
    throw const TtydException(TtydFailure.auth, 'Wrong user name or password');
  }
  if (response.statusCode != HttpStatus.ok) {
    throw TtydException(
        TtydFailure.protocol, 'No terminal at this address (HTTP ${response.statusCode})');
  }
  return parseToken(body);
}

/// Reads the token from the body of GET token.
String parseToken(String body) {
  try {
    final token = (jsonDecode(body) as Map<String, dynamic>)['token'];
    if (token is String) return token;
  } on FormatException {
    // Falls through: some other page answered.
  } on TypeError {
    // JSON, but not an object.
  }
  throw const TtydException(TtydFailure.protocol, 'No terminal at this address');
}

class _SocketConnection implements TtydConnection {
  _SocketConnection(this._socket) {
    frames = _socket.map(_decode).where((f) => f != null).cast<ServerFrame>();
  }

  final WebSocket _socket;

  @override
  late final Stream<ServerFrame> frames;

  @override
  int? get closeCode => _socket.closeCode;

  ServerFrame? _decode(dynamic message) => parseServerFrame(
      message is String ? utf8.encode(message) : message as List<int>);

  void _send(List<int> frame) {
    // A send after the link dropped would throw; the frames stream ending
    // is what tells the owner, so the write is simply skipped.
    if (_socket.readyState == WebSocket.open) _socket.add(frame);
  }

  @override
  void input(List<int> data) => _send(inputFrame(data));

  @override
  void resize(int columns, int rows) => _send(resizeFrame(columns, rows));

  @override
  Future<void> close() => _socket.close(WebSocketStatus.normalClosure);

  @override
  Future<void> abort() => _socket.close(WebSocketStatus.goingAway);
}
