import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../terminal/keys.dart';
import '../terminal/terminal_session.dart';

/// The row of keys a phone keyboard lacks, above the keyboard. It scrolls
/// sideways; Ctrl and Alt stay lit until the next key uses them.
class KeyBar extends StatelessWidget {
  const KeyBar({super.key, required this.session});
  final TerminalSession session;

  static const height = 44.0;

  bool _armed(ExtraKey key) =>
      (key.kind == ExtraKeyKind.ctrl && session.ctrl) ||
      (key.kind == ExtraKeyKind.alt && session.alt);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: SizedBox(
        height: height,
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final key in extraKeys)
                _KeyButton(
                  keyDef: key,
                  armed: _armed(key),
                  onPress: () => session.pressKey(key),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyButton extends StatefulWidget {
  const _KeyButton({required this.keyDef, required this.armed, required this.onPress});
  final ExtraKey keyDef;
  final bool armed;
  final VoidCallback onPress;

  @override
  State<_KeyButton> createState() => _KeyButtonState();
}

class _KeyButtonState extends State<_KeyButton> {
  /// Like a hardware keyboard's repeat rate.
  static const _repeatEvery = Duration(milliseconds: 70);
  Timer? _repeat;

  void _tap() {
    HapticFeedback.selectionClick();
    widget.onPress();
  }

  /// A held arrow or page key repeats; other keys act once.
  void _hold(LongPressStartDetails _) {
    _tap();
    if (!widget.keyDef.repeats) return;
    _repeat = Timer.periodic(_repeatEvery, (_) => widget.onPress());
  }

  void _release() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: widget.keyDef.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        onLongPressStart: _hold,
        onLongPressEnd: (_) => _release(),
        onLongPressCancel: _release,
        child: Container(
          constraints: const BoxConstraints(minWidth: 48),
          margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.armed ? scheme.primary : scheme.surface,
            borderRadius: BorderRadius.circular(6),
          ),
          child: ExcludeSemantics(
            child: Text(
              widget.keyDef.label,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 15,
                color: widget.armed ? scheme.onPrimary : scheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
