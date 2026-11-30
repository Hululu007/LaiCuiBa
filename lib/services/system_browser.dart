/// Hands a URL to the operating system's default browser.
///
/// The original BieCuiLe desktop app opens the source panel in the system
/// browser, and we match that. On Windows we call ShellExecute through
/// `cmd /c start` directly: `url_launcher_windows` registers its Pigeon
/// channel during native startup, so a long-lived `flutter run -d windows`
/// session that picked up the plugin through pub get keeps failing with
/// `channel-error` until a full restart. A shell call has no such lifecycle
/// dependency. Mobile still uses url_launcher because Android/iOS need a real
/// Intent to leave the app.
library;

import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// The `cmd.exe` arguments that hand [uri] to ShellExecute.
///
/// `start` is a cmd builtin and its first quoted argument is a window title;
/// an empty title makes the following URL the thing that gets opened.
List<String> windowsBrowserArguments(Uri uri) => <String>[
  '/c',
  'start',
  '',
  uri.toString(),
];

/// Opens [uri] in the system default browser.
///
/// Returns false instead of throwing so the caller can show the URL for manual
/// opening rather than crashing the app on a missing browser or a blocked
/// shell command.
Future<bool> openInSystemBrowser(Uri uri) async {
  if (Platform.isWindows) {
    try {
      final result = await Process.run('cmd', windowsBrowserArguments(uri));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isMacOS) {
    try {
      final result = await Process.run('open', <String>[uri.toString()]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isLinux) {
    try {
      final result = await Process.run('xdg-open', <String>[uri.toString()]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
