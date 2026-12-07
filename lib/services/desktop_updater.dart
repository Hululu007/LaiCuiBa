import 'dart:io' as io;

import 'dart:io' show Process, ProcessStartMode;

import 'package:path/path.dart' as p;

/// Detached Windows updater script.
///
/// Parameters arrive on the command line rather than being interpolated into
/// the body, so paths containing spaces or quotes never need escaping here.
/// Sequence: wait for the main PID to exit, stop any helper processes still
/// running from the app directory (node.exe / python.exe hold file locks),
/// wait for the executable handle to free, expand the verified zip over the
/// install directory, then relaunch the new build.
const windowsUpdaterScript = r'''
param(
  [string]$AppDir,
  [string]$ZipPath,
  [string]$ExeName,
  [int]$ParentPid
)
$ErrorActionPreference = 'Stop'
# The parent app has exited and nobody reads our stdout pipe. Silence cmdlet
# progress (the extraction floods a pipe with no reader and can block).
# Diagnostics go to a file instead (see Write-UpdaterLog below).
$ProgressPreference = 'SilentlyContinue'

# Diagnostics: the updater runs after the app has exited, so nothing can show
# a console or report a failure to the UI. Append each step to a log next to
# the script so a failed update can be diagnosed afterwards.
$LogPath = Join-Path ([System.IO.Path]::GetTempPath()) 'lcb_updater.log'
function Write-UpdaterLog([string]$Message) {
  try {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
  } catch { }
}
Write-UpdaterLog "start appDir=$AppDir zip=$ZipPath exe=$ExeName parent=$ParentPid"

# 1. The main process must be gone before its exe/dll can be overwritten.
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
  $proc = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
  if (-not $proc) { break }
  Start-Sleep -Milliseconds 200
}
Write-UpdaterLog 'parent exit wait done'

# 2. Helper runtimes (node.exe / python.exe) are spawned children and may
#    outlive the main process; they lock files inside the app directory.
Get-Process -ErrorAction SilentlyContinue |
  Where-Object {
    $_.Path -and $_.Path.StartsWith($AppDir, [System.StringComparison]::OrdinalIgnoreCase)
  } |
  Stop-Process -Force -ErrorAction SilentlyContinue

# 3. Wait for the exe handle to be released (media_kit's libmpv.dll too).
$exePath = Join-Path $AppDir $ExeName
$unlockDeadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $unlockDeadline) {
  try {
    $handle = [System.IO.File]::Open(
      $exePath,
      [System.IO.FileMode]::Open,
      [System.IO.FileAccess]::ReadWrite,
      [System.IO.FileShare]::None
    )
    $handle.Dispose()
    break
  } catch {
    Start-Sleep -Milliseconds 300
  }
}

# 4. The zip was already SHA-256 verified in-app; expand it over the install.
Write-UpdaterLog 'expanding archive'
Expand-Archive -LiteralPath $ZipPath -DestinationPath $AppDir -Force
Write-UpdaterLog 'archive expanded'

# 5. Remove the downloaded package and start the new build.
Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
Write-UpdaterLog "relaunching $exePath"
Start-Process -FilePath $exePath -WorkingDirectory $AppDir
Write-UpdaterLog 'relaunch issued'
''';

typedef UpdaterProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  ProcessStartMode mode,
});

/// Writes the updater script and launches it, then hands control back to the
/// caller so the main app can close its window and exit.
///
/// The child is started with [ProcessStartMode.normal], not `detached`.
/// Measured on Windows 2026-12-07: a `detached` PowerShell child never runs a
/// single line once the parent calls `exit(0)` — the zip stays on disk and no
/// process is relaunched. `normal` inherits the parent's stdio handles, which
/// stay valid after the parent exits, so the script runs to completion.
///
/// All side effects are injectable: [processStarter] lets tests record the
/// exact command without spawning PowerShell, and [onRestart] is where the
/// production caller does `windowManager.close(); exit(0)`.
class DesktopUpdater {
  DesktopUpdater({
    required this.appDir,
    required this.zipPath,
    this.exeName = 'LaiCuiBa.exe',
    int? parentPid,
    UpdaterProcessStarter? processStarter,
    String? scriptDir,
  })  : pid = parentPid ?? io.pid,
        _processStarter = processStarter ?? _defaultProcessStarter,
        _scriptDir = scriptDir ?? io.Directory.systemTemp.path;

  final String appDir;
  final String zipPath;
  final String exeName;
  final int pid;

  final UpdaterProcessStarter _processStarter;
  final String _scriptDir;

  static Future<Process> _defaultProcessStarter(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode = ProcessStartMode.normal,
  }) =>
      Process.start(executable, arguments, mode: mode);

  /// Arguments passed to the updater script. Exposed so tests can assert the
  /// paths, exe name and PID without launching a process.
  List<String> get scriptArguments => [
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    p.join(_scriptDir, updaterScriptName),
    appDir,
    zipPath,
    exeName,
    '$pid',
  ];

  static const updaterScriptName = 'lcb_updater.ps1';

  /// Launches the updater and returns false when PowerShell cannot be started,
  /// so the caller can fall back to the browser instead of exiting with no
  /// update pending.
  Future<bool> applyAndRestart({
    required Future<void> Function() onRestart,
  }) async {
    final script = io.File(p.join(_scriptDir, updaterScriptName));
    try {
      await script.writeAsString(windowsUpdaterScript, flush: true);
      // Do NOT await exitCode: the script waits for THIS process to exit, so
      // awaiting it here would deadlock. The child inherits our stdio handles
      // and keeps running after we exit; the script suppresses its own stdout
      // so an unread pipe can never block it.
      await _processStarter(
        'powershell.exe',
        scriptArguments,
        mode: ProcessStartMode.normal,
      );
    } catch (_) {
      return false;
    }
    await onRestart();
    return true;
  }
}
