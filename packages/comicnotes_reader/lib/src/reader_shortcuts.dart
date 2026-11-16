import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

enum ReaderShortcut {
  previousPage,
  nextPage,
  firstPage,
  lastPage,
  navigator,
  focusMode,
  captureRegion,
  capturePage,
  zoomIn,
  zoomOut,
  resetZoom,
  rotateLeft,
  rotateRight;

  List<SingleActivator> defaults({bool rightToLeft = false}) => switch (this) {
    previousPage => [
      SingleActivator(
        rightToLeft
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowLeft,
      ),
      const SingleActivator(LogicalKeyboardKey.pageUp),
    ],
    nextPage => [
      SingleActivator(
        rightToLeft
            ? LogicalKeyboardKey.arrowLeft
            : LogicalKeyboardKey.arrowRight,
      ),
      const SingleActivator(LogicalKeyboardKey.pageDown),
      const SingleActivator(LogicalKeyboardKey.space),
    ],
    firstPage => const [SingleActivator(LogicalKeyboardKey.home)],
    lastPage => const [SingleActivator(LogicalKeyboardKey.end)],
    navigator => const [SingleActivator(LogicalKeyboardKey.keyG)],
    focusMode => const [SingleActivator(LogicalKeyboardKey.keyF)],
    captureRegion => const [SingleActivator(LogicalKeyboardKey.keyN)],
    capturePage => const [SingleActivator(LogicalKeyboardKey.keyP)],
    zoomIn => const [
      SingleActivator(LogicalKeyboardKey.equal),
      SingleActivator(LogicalKeyboardKey.equal, shift: true),
      SingleActivator(LogicalKeyboardKey.numpadAdd),
    ],
    zoomOut => const [
      SingleActivator(LogicalKeyboardKey.minus),
      SingleActivator(LogicalKeyboardKey.numpadSubtract),
    ],
    resetZoom => const [SingleActivator(LogicalKeyboardKey.digit0)],
    rotateLeft => const [
      SingleActivator(LogicalKeyboardKey.arrowUp, shift: true),
    ],
    rotateRight => const [
      SingleActivator(LogicalKeyboardKey.arrowDown, shift: true),
    ],
  };
}

String describeReaderShortcut(SingleActivator binding) => [
  if (binding.control) 'Ctrl+',
  if (binding.alt) '⌥',
  if (binding.shift) '⇧',
  if (binding.meta) '⌘',
  switch (binding.trigger) {
    LogicalKeyboardKey.arrowLeft => '←',
    LogicalKeyboardKey.arrowRight => '→',
    LogicalKeyboardKey.arrowUp => '↑',
    LogicalKeyboardKey.arrowDown => '↓',
    LogicalKeyboardKey.space => '空格',
    LogicalKeyboardKey.enter => 'Return',
    LogicalKeyboardKey.backspace => '⌫',
    LogicalKeyboardKey.delete => '⌦',
    _ => binding.trigger.keyLabel,
  },
].join();
