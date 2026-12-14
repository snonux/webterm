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

  /// Headers of the websocket handshake: the login, and the page's own
  /// origin as a browser would send it. A webterm server refuses websockets
  /// from any other origin (ttyd -O), so that a web page elsewhere cannot
  /// open a terminal with the browser's saved login.
  Map<String, String> get socketHeaders => {...headers, 'Origin': base.origin};
}

/// Whether [closeCode] says the server ended the terminal on purpose
/// (its program exited), as opposed to the link being lost. Only ttyd's
/// normal close counts. ttyd uses 1006 both for a program that failed and
/// in answer to a client's own close, and a link that just breaks has no
/// close frame at all (Dart reports 1005 or null), so everything else is
/// treated as lost and retried. webterm-session therefore always ends
/// with status 0 under ttyd, also when tmux failed.
bool serverEnded(int? closeCode) => closeCode == WebSocketStatus.normalClosure;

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

  /// The websocket close code once [frames] is done; see [serverEnded].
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

/// Fetches a token, then opens and authenticates the websocket. Every
/// failure comes out as a [TtydException], so callers can always show a
/// reason and retry.
Future<TtydConnection> openTtyd(
  Endpoint endpoint, {
  List<String> args = const [],
  int columns = 80,
  int rows = 24,
}) async {
  final client = HttpClient()..connectionTimeout = _connectTimeout;
  var connected = false;
  try {
    final token = await _fetchToken(client, endpoint).timeout(_connectTimeout);
    final socket = await _connectSocket(client, endpoint, args);
    connected = true;
    socket.pingInterval = _pingInterval;
    socket.add(initFrame(token, columns, rows));
    return _SocketConnection(socket);
  } on TtydException {
    rethrow;
  } on TimeoutException {
    throw const TtydException(TtydFailure.network, 'The server did not answer in time');
  } on WebSocketException catch (e) {
    throw TtydException(TtydFailure.protocol, 'No terminal at this address (${e.message})');
  } on IOException catch (e) {
    // SocketException, HandshakeException (TLS), HttpException.
    throw TtydException(TtydFailure.network, _describe(e));
  } finally {
    // An upgraded socket no longer belongs to the client, so after a
    // success this only drops the idle connection the token request left;
    // after a failure whatever is still in flight is cut.
    client.close(force: !connected);
  }
}

/// Opens the websocket. A handshake that completes after the timeout gave
/// up on it is closed, or it would stay open with nobody holding it and
/// keep a shell alive on the server.
Future<WebSocket> _connectSocket(HttpClient client, Endpoint endpoint, List<String> args) async {
  final pending = WebSocket.connect(
    wsUri(endpoint.base, args).toString(),
    protocols: const [ttydSubprotocol],
    headers: endpoint.socketHeaders,
    customClient: client,
  );
  try {
    return await pending.timeout(_connectTimeout);
  } on TimeoutException {
    unawaited(pending.then<void>((late) => late.close(), onError: (Object _) {}));
    rethrow;
  }
}

String _describe(IOException e) {
  if (e is SocketException) return 'Cannot reach the server (${e.message})';
  if (e is TlsException) return 'TLS error (${e.message})';
  return 'Connection error ($e)';
}

/// The status is checked before the body is read, and the body is decoded
/// leniently: something else answering at this address (a captive portal,
/// an error page in another encoding) must come out as "no terminal here",
/// not as a decoding error.
Future<String> _fetchToken(HttpClient client, Endpoint endpoint) async {
  final request = await client.getUrl(tokenUri(endpoint.base));
  endpoint.headers.forEach(request.headers.set);
  final response = await request.close();
  final body = await response.transform(const Utf8Decoder(allowMalformed: true)).join();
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
