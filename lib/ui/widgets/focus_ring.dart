/// Whether to paint the 2px purple keyboard-focus ring.
///
/// The ring is TV remote feedback: on a TV you need to see which item the
/// d-pad is on. On a desktop the pointer already shows where you are and the
/// selected item has its own fill, so the ring reads as a stray highlight (the
/// 首页 purple box in the screenshot). Keep the focus *behaviour* everywhere --
/// arrow keys / d-pad still move focus -- and only drop the decoration on
/// desktop platforms. Android stays on (Android TV is the real consumer);
/// desktop is Windows/macOS/Linux.
library;

import 'dart:io' show Platform;

/// Default ring policy. Exposed as a function so tests can state the platform
/// rule explicitly without booting a real device.
bool focusRingVisibleByPlatform() =>
    Platform.isAndroid || Platform.isFuchsia || Platform.isIOS;

/// Resolves the ring for one widget: an explicit override wins, otherwise the
/// platform default applies.
bool showFocusRing(bool? override) =>
    override ?? focusRingVisibleByPlatform();
