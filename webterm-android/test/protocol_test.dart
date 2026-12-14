import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:webterm/models.dart';
import 'package:webterm/net/session_api.dart';
import 'package:webterm/net/ttyd_connection.dart';
import 'package:webterm/net/ttyd_protocol.dart';
import 'package:webterm/terminal/keys.dart';

void main() {
  group('addresses', () {
    test('a bare host becomes https with a root path', () {
      expect(normalizeBaseUrl('term.example.org').toString(), 'https://term.example.org/');
    });

    test('token and websocket sit next to the page, also behind a prefix', () {
      final base = normalizeBaseUrl('https://host.example/term');
      expect(tokenUri(base).toString(), 'https://host.example/term/token');
      expect(wsUri(base).toString(), 'wss://host.example/term/ws');
    });

    test('http maps to ws and keeps the port', () {
      final base = normalizeBaseUrl('http://10.0.2.2:17681');
      expect(wsUri(base).toString(), 'ws://10.0.2.2:17681/ws');
    });

    test('arguments become repeated arg parameters', () {
      final uri = wsUri(normalizeBaseUrl('https://h.example'), ['attach', 'main', 'mouse']);
      expect(uri.toString(), 'wss://h.example/ws?arg=attach&arg=main&arg=mouse');
    });

    test('validation', () {
      expect(validateServerUrl(''), isNotNull);
      expect(validateServerUrl('ftp://host'), isNotNull);
      expect(validateServerUrl('https://'), isNotNull);
      expect(validateServerUrl('term.example.org'), isNull);
    });
  });

  group('frames', () {
    test('init carries token and size', () {
      expect(jsonDecode(utf8.decode(initFrame('t', 80, 24))),
          {'AuthToken': 't', 'columns': 80, 'rows': 24});
    });

    test('input and resize start with their command byte', () {
      expect(inputFrame(utf8.encode('ls')), [0x30, 0x6c, 0x73]);
      final resize = resizeFrame(100, 30);
      expect(resize.first, 0x31);
      expect(jsonDecode(utf8.decode(resize.sublist(1))), {'columns': 100, 'rows': 30});
    });

    test('server frames', () {
      expect((parseServerFrame([0x30, 0x68, 0x69]) as OutputFrame).data, [0x68, 0x69]);
      expect((parseServerFrame([0x31, 0x74]) as TitleFrame).title, 't');
      expect(parseServerFrame([0x32, 0x7b, 0x7d]), isA<PreferencesFrame>());
      expect(parseServerFrame([]), isNull);
      expect(parseServerFrame([0x39]), isNull);
    });

    test('basic auth header', () {
      expect(basicAuth('user', 'pa:ss'), 'Basic ${base64.encode(utf8.encode('user:pa:ss'))}');
      expect(Endpoint(Uri.parse('https://h/')).headers, isEmpty);
    });

    test('the websocket handshake names the page as its origin', () {
      final plain = Endpoint(Uri.parse('https://h.example/term/'));
      expect(plain.headers, isEmpty);
      expect(plain.socketHeaders, {'Origin': 'https://h.example'});
      final login = Endpoint(Uri.parse('http://h.example:8080/'), username: 'u', password: 'p');
      expect(login.socketHeaders,
          {'authorization': basicAuth('u', 'p'), 'Origin': 'http://h.example:8080'});
    });

    test('which close codes mean the server ended the terminal', () {
      expect(serverEnded(1000), isTrue);
      expect([null, 1001, 1005, 1006, 1011].any(serverEnded), isFalse);
    });

    test('token body', () {
      expect(parseToken('{"token": ""}'), '');
      expect(parseToken('{"token": "abc"}'), 'abc');
      for (final body in ['<html>', '[]', '{"x":1}']) {
        expect(() => parseToken(body), throwsA(isA<TtydException>()));
      }
    });
  });

  group('api reply', () {
    test('found between escapes and other output', () {
      const out = '\x1b[?2004hnoise\r\nWEBTERM-API:{"ok":true,"sessions":[]}\r\n';
      expect(parseApiReply(out), {'ok': true, 'sessions': []});
    });

    test('absent or cut short', () {
      expect(parseApiReply('user@host ~> '), isNull);
      expect(parseApiReply('WEBTERM-API:{"ok":tr'), isNull);
    });
  });

  group('session names', () {
    test('what the server accepts', () {
      expect(isValidSessionName('main'), isTrue);
      expect(isValidSessionName('work-2_b'), isTrue);
      for (final bad in ['', 'a b', 'a;b', '../x', 'x' * 33, 'ü']) {
        expect(isValidSessionName(bad), isFalse, reason: bad);
      }
    });
  });

  group('modifiers', () {
    test('Ctrl makes control codes', () {
      expect(applyModifiers('c', ctrl: true, alt: false), '\x03');
      expect(applyModifiers('C', ctrl: true, alt: false), '\x03');
      expect(applyModifiers('[', ctrl: true, alt: false), '\x1b');
      expect(applyModifiers(' ', ctrl: true, alt: false), '\x00');
      expect(applyModifiers('?', ctrl: true, alt: false), '\x7f');
    });

    test('Alt prefixes Escape, also together with Ctrl', () {
      expect(applyModifiers('b', ctrl: false, alt: true), '\x1bb');
      expect(applyModifiers('c', ctrl: true, alt: true), '\x1b\x03');
    });

    test('longer text and unmodified keys pass through', () {
      expect(applyModifiers('ls -l', ctrl: true, alt: true), 'ls -l');
      expect(applyModifiers('1', ctrl: true, alt: false), '1');
      expect(applyModifiers('x', ctrl: false, alt: false), 'x');
    });
  });

  group('settings', () {
    test('survive a round trip and clamp the font size', () {
      const s = AppSettings(fontSize: 18, theme: 'Dracula', tmuxMouse: false);
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s)) as Map<String, dynamic>);
      expect([back.fontSize, back.theme, back.tmuxMouse], [18, 'Dracula', false]);
      expect(s.copyWith(fontSize: 99).fontSize, AppSettings.maxFontSize);
      expect(AppSettings.fromJson(const {}).fontSize, const AppSettings().fontSize);
    });
  });
}
