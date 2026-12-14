/// Colour schemes for the terminal.
library;

import 'package:flutter/painting.dart';
import 'package:xterm/xterm.dart';

/// Builds a theme from foreground, background, cursor and the 16 ANSI
/// colours (black, red, green, yellow, blue, magenta, cyan, white, then
/// the bright ones in the same order).
TerminalTheme _theme(int fg, int bg, int cursor, List<int> ansi) {
  Color c(int i) => Color(0xFF000000 | ansi[i]);
  return TerminalTheme(
    cursor: Color(0xCC000000 | cursor),
    selection: Color(0x66000000 | fg),
    foreground: Color(0xFF000000 | fg),
    background: Color(0xFF000000 | bg),
    black: c(0), red: c(1), green: c(2), yellow: c(3),
    blue: c(4), magenta: c(5), cyan: c(6), white: c(7),
    brightBlack: c(8), brightRed: c(9), brightGreen: c(10), brightYellow: c(11),
    brightBlue: c(12), brightMagenta: c(13), brightCyan: c(14), brightWhite: c(15),
    searchHitBackground: const Color(0xFFFFFF2B),
    searchHitBackgroundCurrent: const Color(0xFF31FF26),
    searchHitForeground: const Color(0xFF000000),
  );
}

/// Name to theme, in the order the settings screen lists them.
final Map<String, TerminalTheme> terminalThemes = {
  'Dark': _theme(0xD0D0D0, 0x101010, 0xD0D0D0, const [
    0x000000, 0xCD3131, 0x0DBC79, 0xE5E510, 0x2472C8, 0xBC3FBC, 0x11A8CD, 0xE5E5E5,
    0x666666, 0xF14C4C, 0x23D18B, 0xF5F543, 0x3B8EEA, 0xD670D6, 0x29B8DB, 0xFFFFFF,
  ]),
  'Black': _theme(0xFFFFFF, 0x000000, 0xFFFFFF, const [
    0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x3B6FE0, 0xCD00CD, 0x00CDCD, 0xE5E5E5,
    0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C8CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF,
  ]),
  'Solarized Dark': _theme(0x839496, 0x002B36, 0x93A1A1, const [
    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
    0x586E75, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
  ]),
  'Solarized Light': _theme(0x657B83, 0xFDF6E3, 0x586E75, const [
    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
    0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
  ]),
  'Gruvbox': _theme(0xEBDBB2, 0x282828, 0xEBDBB2, const [
    0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
    0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
  ]),
  'Dracula': _theme(0xF8F8F2, 0x282A36, 0xF8F8F2, const [
    0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
    0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
  ]),
  'Light': _theme(0x1F1F1F, 0xFFFFFF, 0x1F1F1F, const [
    0x000000, 0xCD3131, 0x008000, 0x949800, 0x0451A5, 0xBC05BC, 0x0598BC, 0x555555,
    0x666666, 0xCD3131, 0x14CE14, 0xB5BA00, 0x0451A5, 0xBC05BC, 0x0598BC, 0xA5A5A5,
  ]),
};

/// The theme called [name], or the default for a name from an older version.
TerminalTheme themeNamed(String name) => terminalThemes[name] ?? terminalThemes['Dark']!;
