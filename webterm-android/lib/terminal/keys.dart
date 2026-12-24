/// The extra keys a phone keyboard lacks, and how sticky Ctrl and Alt
/// change what is typed.
library;

import 'package:xterm/xterm.dart';

enum ExtraKeyKind {
  /// A key the terminal encodes itself (arrows depend on its cursor mode).
  terminal,

  /// Literal text.
  text,
  ctrl,
  alt,
}

class ExtraKey {
  const ExtraKey.terminal(this.label, this.key, {this.repeats = false})
      : kind = ExtraKeyKind.terminal,
        text = '';
  const ExtraKey.text(this.label)
      : kind = ExtraKeyKind.text,
        key = TerminalKey.none,
        text = label,
        repeats = false;
  const ExtraKey.modifier(this.label, this.kind)
      : key = TerminalKey.none,
        text = '',
        repeats = false;

  final String label;
  final ExtraKeyKind kind;
  final TerminalKey key;
  final String text;

  /// Whether holding the key repeats it, like a hardware key.
  final bool repeats;
}

/// The key bar, left to right. It scrolls sideways, so the most used keys
/// come first.
const extraKeys = <ExtraKey>[
  ExtraKey.terminal('Esc', TerminalKey.escape),
  ExtraKey.terminal('Tab', TerminalKey.tab),
  ExtraKey.modifier('Ctrl', ExtraKeyKind.ctrl),
  ExtraKey.modifier('Alt', ExtraKeyKind.alt),
  ExtraKey.terminal('←', TerminalKey.arrowLeft, repeats: true),
  ExtraKey.terminal('↓', TerminalKey.arrowDown, repeats: true),
  ExtraKey.terminal('↑', TerminalKey.arrowUp, repeats: true),
  ExtraKey.terminal('→', TerminalKey.arrowRight, repeats: true),
  ExtraKey.text('|'),
  ExtraKey.text('/'),
  ExtraKey.text('-'),
  ExtraKey.text('~'),
  ExtraKey.terminal('Home', TerminalKey.home),
  ExtraKey.terminal('End', TerminalKey.end),
  ExtraKey.terminal('PgUp', TerminalKey.pageUp, repeats: true),
  ExtraKey.terminal('PgDn', TerminalKey.pageDown, repeats: true),
  ExtraKey.terminal('Del', TerminalKey.delete, repeats: true),
  ExtraKey.text(r'\'),
  ExtraKey.text('_'),
  ExtraKey.text(':'),
  ExtraKey.text('*'),
  ExtraKey.text('&'),
  ExtraKey.text(r'$'),
];

/// What typing [text] sends with Ctrl and/or Alt held.
///
/// Only a single character is modified: a swipe-typed word is sent as it
/// is. A pasted character cannot be told from a typed one here, so the
/// session drops the modifiers before a paste. Ctrl maps @, A-Z,
/// [ \ ] ^ _ and ? to control codes as a hardware keyboard does (lower
/// case counts as upper case, space as @); Alt prefixes Escape.
String applyModifiers(String text, {required bool ctrl, required bool alt}) {
  if (text.length != 1 || (!ctrl && !alt)) return text;
  var out = text;
  if (ctrl) {
    final code = _controlCode(text.codeUnitAt(0));
    if (code != null) out = String.fromCharCode(code);
  }
  return alt ? '\x1b$out' : out;
}

int? _controlCode(int unit) {
  if (unit == 0x20) return 0; // Ctrl-Space
  if (unit == 0x3f) return 0x7f; // Ctrl-?
  if (unit >= 0x61 && unit <= 0x7a) return unit - 0x60; // a-z
  if (unit >= 0x40 && unit <= 0x5f) return unit - 0x40; // @ A-Z [ \ ] ^ _
  return null;
}
