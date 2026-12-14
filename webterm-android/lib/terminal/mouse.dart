/// Mouse wheel reports, as terminals send them.
library;

import 'package:xterm/xterm.dart';

/// What the terminal sends for the mouse: the library's reports, except
/// for the wheel.
const mouseHandler = CascadeMouseHandler([WheelMouseHandler(), defaultMouseHandler]);

/// Reports the wheel as buttons 64 to 67. xterm.dart 4.0.0 numbers them 68
/// to 71, which a program reads as Shift held with the wheel: tmux has no
/// binding for that, so a swipe would not scroll its history.
class WheelMouseHandler implements TerminalMouseHandler {
  const WheelMouseHandler();

  static const _buttons = {
    TerminalMouseButton.wheelUp: 64,
    TerminalMouseButton.wheelDown: 65,
    TerminalMouseButton.wheelLeft: 66,
    TerminalMouseButton.wheelRight: 67,
  };

  /// The report for a wheel step, or null when it is not one or the
  /// program did not ask for mouse reports (the view then scrolls itself).
  @override
  String? call(TerminalMouseEvent event) {
    final button = _buttons[event.button];
    if (button == null || event.buttonState != TerminalMouseButtonState.down) return null;
    final mode = event.state.mouseMode;
    if (mode == MouseMode.none || mode == MouseMode.clickOnly) return null;
    return wheelReport(button, event.position, event.state.mouseReportMode);
  }
}

/// One wheel step at [position] (0-based cell) in the encoding the
/// program asked for; positions are sent 1-based.
String wheelReport(int button, CellOffset position, MouseReportMode mode) {
  final x = position.x + 1, y = position.y + 1;
  switch (mode) {
    case MouseReportMode.sgr:
      return '\x1b[<$button;$x;${y}M';
    case MouseReportMode.urxvt:
      return '\x1b[${32 + button};$x;${y}M';
    case MouseReportMode.normal:
    case MouseReportMode.utf:
      // One character per number, 32 added. Normal mode has no room for a
      // position past 223; a zero then says "unknown", as xterm does.
      final limit = mode == MouseReportMode.normal ? 223 : 2015;
      String at(int n) => n > limit ? '\x00' : String.fromCharCode(32 + n);
      return '\x1b[M${String.fromCharCode(32 + button)}${at(x)}${at(y)}';
  }
}
