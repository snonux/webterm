/// Plain data the app stores and passes around.
library;

/// A webterm (ttyd) server the user added. The password is not part of it:
/// it lives in the keystore-backed secret store under [id].
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.url,
    this.username = '',
  });

  final String id;
  final String name;

  /// Base URL of the terminal page, e.g. https://term.example.org/.
  final String url;

  /// Basic-auth user, the same account the web UI asks for. Empty when the
  /// server needs no login.
  final String username;

  Uri get uri => normalizeBaseUrl(url);

  /// Plain http sends the password and every keystroke unencrypted.
  bool get isCleartext => uri.scheme == 'http';

  ServerProfile copyWith({String? name, String? url, String? username}) =>
      ServerProfile(
        id: id,
        name: name ?? this.name,
        url: url ?? this.url,
        username: username ?? this.username,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'url': url, 'username': username};

  factory ServerProfile.fromJson(Map<String, dynamic> j) => ServerProfile(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        url: j['url'] as String? ?? '',
        username: j['username'] as String? ?? '',
      );
}

/// Turns what a user types ("term.example.org", "https://host/term") into a
/// base URL with a scheme and a path ending in "/", so "token" and "ws"
/// resolve next to the page, also behind a path prefix.
Uri normalizeBaseUrl(String input) {
  var text = input.trim();
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.parse(text);
  final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
  return Uri(
    scheme: uri.scheme.toLowerCase(),
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: path,
  );
}

/// Null when [input] is a usable server address, else what is wrong.
String? validateServerUrl(String input) {
  if (input.trim().isEmpty) return 'Enter the server address';
  final Uri uri;
  try {
    uri = normalizeBaseUrl(input);
  } on FormatException {
    return 'Not a valid address';
  }
  if (uri.host.isEmpty) return 'Not a valid address';
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    return 'The address must start with https:// or http://';
  }
  return null;
}

/// A tmux session on the server, as webterm-session lists it.
class SessionInfo {
  const SessionInfo({
    required this.name,
    this.windows = 1,
    this.attached = 0,
    this.created = 0,
    this.activity = 0,
  });

  final String name;
  final int windows;

  /// How many clients show this session right now.
  final int attached;

  /// Unix seconds.
  final int created;
  final int activity;

  factory SessionInfo.fromJson(Map<String, dynamic> j) => SessionInfo(
        name: j['name'] as String,
        windows: (j['windows'] as num?)?.toInt() ?? 1,
        attached: (j['attached'] as num?)?.toInt() ?? 0,
        created: (j['created'] as num?)?.toInt() ?? 0,
        activity: (j['activity'] as num?)?.toInt() ?? 0,
      );
}

/// Session names webterm-session accepts; anything else it refuses.
final _sessionName = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

bool isValidSessionName(String name) => _sessionName.hasMatch(name);

/// What a server can do, from the "info" request.
class ServerInfo {
  const ServerInfo({required this.api, required this.sessions});

  /// A server without webterm-session (plain ttyd, or sessions disabled):
  /// only a shell that ends with its connection.
  static const none = ServerInfo(api: 0, sessions: false);

  final int api;

  /// Whether named tmux sessions are available.
  final bool sessions;
}

/// A piece of text the user saved to send with one tap.
class Snippet {
  const Snippet({required this.name, required this.text, this.enter = true});

  final String name;
  final String text;

  /// Whether Enter is sent after the text.
  final bool enter;

  Map<String, dynamic> toJson() => {'name': name, 'text': text, 'enter': enter};

  factory Snippet.fromJson(Map<String, dynamic> j) => Snippet(
        name: j['name'] as String? ?? '',
        text: j['text'] as String? ?? '',
        enter: j['enter'] as bool? ?? true,
      );
}

/// User preferences.
class AppSettings {
  const AppSettings({
    this.fontSize = 13,
    this.theme = 'Dark',
    this.keepScreenOn = true,
    this.tmuxMouse = true,
    this.vibrateOnBell = true,
    this.showKeyBar = true,
  });

  static const minFontSize = 6.0;
  static const maxFontSize = 32.0;

  final double fontSize;

  /// A name from terminal/themes.dart.
  final String theme;
  final bool keepScreenOn;

  /// Attach with tmux mouse mode on, so a swipe scrolls tmux's history
  /// instead of sending arrow keys to the shell.
  final bool tmuxMouse;
  final bool vibrateOnBell;
  final bool showKeyBar;

  AppSettings copyWith({
    double? fontSize,
    String? theme,
    bool? keepScreenOn,
    bool? tmuxMouse,
    bool? vibrateOnBell,
    bool? showKeyBar,
  }) =>
      AppSettings(
        fontSize: (fontSize ?? this.fontSize).clamp(minFontSize, maxFontSize),
        theme: theme ?? this.theme,
        keepScreenOn: keepScreenOn ?? this.keepScreenOn,
        tmuxMouse: tmuxMouse ?? this.tmuxMouse,
        vibrateOnBell: vibrateOnBell ?? this.vibrateOnBell,
        showKeyBar: showKeyBar ?? this.showKeyBar,
      );

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'theme': theme,
        'keepScreenOn': keepScreenOn,
        'tmuxMouse': tmuxMouse,
        'vibrateOnBell': vibrateOnBell,
        'showKeyBar': showKeyBar,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) =>
      const AppSettings().copyWith(
        fontSize: (j['fontSize'] as num?)?.toDouble(),
        theme: j['theme'] as String?,
        keepScreenOn: j['keepScreenOn'] as bool?,
        tmuxMouse: j['tmuxMouse'] as bool?,
        vibrateOnBell: j['vibrateOnBell'] as bool?,
        showKeyBar: j['showKeyBar'] as bool?,
      );
}
