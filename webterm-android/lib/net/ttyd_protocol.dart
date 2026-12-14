/// ttyd's wire protocol (ttyd 1.7), the same one its browser client speaks.
///
/// GET token returns {"token": "..."}; the websocket at ws (subprotocol
/// "tty") starts with a JSON message carrying that token and the terminal
/// size. After that every message begins with a one-byte command.
library;

import 'dart:convert';
import 'dart:typed_data';

const ttydSubprotocol = 'tty';

// Client to server.
const _cmdInput = 0x30; // '0'
const _cmdResize = 0x31; // '1'

// Server to client.
const _cmdOutput = 0x30; // '0'
const _cmdTitle = 0x31; // '1'
const _cmdPreferences = 0x32; // '2'

/// Where the token is fetched, next to the page at [base].
Uri tokenUri(Uri base) => base.resolve('token');

/// The websocket address. [args] become ttyd URL arguments (?arg=a&arg=b),
/// which a webterm server hands to webterm-session.
Uri wsUri(Uri base, [List<String> args = const []]) {
  final ws = base.resolve('ws');
  return ws.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    queryParameters: args.isEmpty ? null : {'arg': args},
  );
}

/// The Authorization header value for basic auth.
String basicAuth(String username, String password) =>
    'Basic ${base64.encode(utf8.encode('$username:$password'))}';

/// The first message: authenticates the socket and sets the size.
Uint8List initFrame(String token, int columns, int rows) => Uint8List.fromList(
    utf8.encode(jsonEncode({'AuthToken': token, 'columns': columns, 'rows': rows})));

/// Keyboard input for the shell.
Uint8List inputFrame(List<int> data) {
  final frame = Uint8List(data.length + 1);
  frame[0] = _cmdInput;
  frame.setRange(1, frame.length, data);
  return frame;
}

/// Tells the server the terminal's new size.
Uint8List resizeFrame(int columns, int rows) => Uint8List.fromList(
    [_cmdResize, ...utf8.encode(jsonEncode({'columns': columns, 'rows': rows}))]);

/// A message from the server.
sealed class ServerFrame {
  const ServerFrame();
}

/// Bytes the shell wrote. Not decoded here: a UTF-8 character may be split
/// across two frames.
class OutputFrame extends ServerFrame {
  const OutputFrame(this.data);
  final Uint8List data;
}

/// The window title ttyd suggests.
class TitleFrame extends ServerFrame {
  const TitleFrame(this.title);
  final String title;
}

/// Client preferences set on the server (ttyd -t). The app has its own
/// settings and ignores them, but the frame is still a sign of life.
class PreferencesFrame extends ServerFrame {
  const PreferencesFrame();
}

/// Decodes one websocket message; null for an empty or unknown one.
ServerFrame? parseServerFrame(List<int> message) {
  if (message.isEmpty) return null;
  final body = message.sublist(1);
  switch (message[0]) {
    case _cmdOutput:
      return OutputFrame(Uint8List.fromList(body));
    case _cmdTitle:
      return TitleFrame(utf8.decode(body, allowMalformed: true));
    case _cmdPreferences:
      return const PreferencesFrame();
  }
  return null;
}
