/// Bridge between cat-source auth failures and the unified netdisk login dialog.
///
/// Two independent paths can report "netdisk login expired":
///  * `messageToDart({action:'toast'})` from the running cat source, consumed by
///    [CatPanelMessages] in `main.dart`;
///  * an HTTP 401 from the cat source's `/play` endpoint while resolving an
///    episode in the shell.
///
/// Both funnel through [CatNetdiskLoginPrompt] so phone, desktop and TV all
/// show the same actionable dialog instead of a bare "猫源返回 401". The shell
/// registers the dialog and the current episode's retry action on mount.
library;

import 'package:flutter/material.dart';

typedef CatNetdiskLoginShower = Future<void> Function(String? message);

class CatNetdiskLoginPrompt {
  CatNetdiskLoginPrompt._();

  /// Registered by the shell while mounted; null when no shell is available.
  static CatNetdiskLoginShower? show;

  /// Re-resolves the currently selected episode after the user logs in.
  static VoidCallback? retryPlayback;

  static Future<void> invoke([String? message]) {
    final handler = show;
    if (handler == null) return Future.value();
    return handler(message);
  }
}
