import 'package:flutter/gestures.dart';

/// Recognizes a pinch as soon as a second finger touches, before scrolling or a tab swipe can take the gesture.
/// A single finger has to move first, as with every [ScaleGestureRecognizer].
class PinchRecognizer extends ScaleGestureRecognizer {
  /// Creates the recognizer.
  PinchRecognizer({super.debugOwner, super.supportedDevices});

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount >= 2) resolve(GestureDisposition.accepted);
  }
}
