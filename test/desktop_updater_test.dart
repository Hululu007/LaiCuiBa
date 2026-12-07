import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/desktop_updater.dart';

void main() {
  group('windowsUpdaterScript', () {
    test('waits for the parent, frees locks, expands the zip, then relaunches',
        () {
      // The order matters: expanding while the app still holds the exe/dll
      // fails on Windows, and relaunching before extraction serves the old
      // build under the new version number.
      final parentWait = windowsUpdaterScript.indexOf('Get-Process -Id \$ParentPid');
      final stopHelpers = windowsUpdaterScript.indexOf('Stop-Process');
      final unlock = windowsUpdaterScript.indexOf('[System.IO.File]::Open');
      final expand = windowsUpdaterScript.indexOf('Expand-Archive');
      final relaunch = windowsUpdaterScript.indexOf('Start-Process');

      expect(parentWait, greaterThanOrEqualTo(0));
      expect(stopHelpers, greaterThan(parentWait));
      expect(unlock, greaterThan(stopHelpers));
      expect(expand, greaterThan(unlock));
      expect(relaunch, greaterThan(expand));
    });

    test('takes paths as parameters instead of interpolating them', () {
      expect(windowsUpdaterScript, contains('param('));
      expect(windowsUpdaterScript, contains('\$AppDir'));
      expect(windowsUpdaterScript, contains('\$ZipPath'));
      expect(windowsUpdaterScript, contains('\$ExeName'));
      expect(windowsUpdaterScript, contains('\$ParentPid'));
      // No hard-coded drive letter: installs may live on any volume.
      expect(windowsUpdaterScript, isNot(contains('C:\\\\')));
    });

    test('logs each step to a file for post-update diagnosis', () {
      // The updater runs after the app exits, with no console or UI to report
      // a failure. A disk log is the only way to see where a run stopped.
      expect(windowsUpdaterScript, contains('lcb_updater.log'));
      expect(windowsUpdaterScript, contains('Write-UpdaterLog'));
      expect(
        windowsUpdaterScript.indexOf("Write-UpdaterLog 'expanding archive'"),
        lessThan(
          windowsUpdaterScript.indexOf('Expand-Archive'),
        ),
      );
      expect(
        windowsUpdaterScript.indexOf("Write-UpdaterLog 'relaunch issued'"),
        greaterThan(
          windowsUpdaterScript.indexOf('Start-Process'),
        ),
      );
    });
  });

  group('DesktopUpdater', () {
    late Directory tempDir;
    String? launchedExecutable;
    ProcessStartMode? launchedMode;
    var restartCalls = 0;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('lcb_updater_test_');
      launchedExecutable = null;
      launchedMode = null;
      restartCalls = 0;
    });

    tearDown(() async {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('script arguments carry app dir, zip, exe name and pid', () {
      final args = DesktopUpdater(
        appDir: r'C:\Program Files\LaiCuiBa',
        zipPath: r'C:\Temp\lcb\release.zip',
        parentPid: 4242,
        scriptDir: tempDir.path,
      ).scriptArguments;

      expect(args.first, '-NoProfile');
      expect(args, contains('-ExecutionPolicy'));
      expect(args, contains('Bypass'));
      expect(args, contains('-File'));
      expect(args, contains(r'C:\Program Files\LaiCuiBa'));
      expect(args, contains(r'C:\Temp\lcb\release.zip'));
      expect(args, contains('LaiCuiBa.exe'));
      expect(args, contains('4242'));
    });

    test('writes the script, launches attached, then restarts', () async {
      // Use a starter that records and returns a never-completing process
      // stub via a real process we can immediately kill on Linux/macOS, or
      // simply assert launch side effects by catching the expected stub error
      // path. Here we record through a separate successful starter.
      late List<String> recorded;
      final u = DesktopUpdater(
        appDir: '/apps/lcb',
        zipPath: '/tmp/release.zip',
        parentPid: 7,
        scriptDir: tempDir.path,
        processStarter: (
          executable,
          arguments, {
          mode = ProcessStartMode.normal,
        }) async {
          recorded = arguments;
          launchedExecutable = executable;
          launchedMode = mode;
          return Process.start('echo', ['ok']);
        },
      );

      final ok = await u.applyAndRestart(
        onRestart: () async {
          restartCalls++;
        },
      );

      expect(ok, isTrue);
      expect(launchedExecutable, 'powershell.exe');
      // Regression: a detached child never runs once the parent calls exit(0)
      // on Windows (measured 2026-12-07). It must inherit stdio handles.
      expect(launchedMode, ProcessStartMode.normal);
      expect(recorded, contains('/apps/lcb'));
      expect(recorded, contains('/tmp/release.zip'));
      expect(restartCalls, 1);
      final script = File('${tempDir.path}/lcb_updater.ps1');
      expect(script.existsSync(), isTrue);
      expect(script.readAsStringSync(), windowsUpdaterScript);
    });

    test('a failed PowerShell start does not restart the app', () async {
      var starterCalled = false;
      final u = DesktopUpdater(
        appDir: '/apps/lcb',
        zipPath: '/tmp/release.zip',
        parentPid: 7,
        scriptDir: tempDir.path,
        processStarter: (
          executable,
          arguments, {
          mode = ProcessStartMode.normal,
        }) async {
          starterCalled = true;
          throw StateError('no powershell');
        },
      );

      final ok = await u.applyAndRestart(
        onRestart: () async {
          restartCalls++;
        },
      );

      expect(ok, isFalse);
      expect(starterCalled, isTrue);
      expect(restartCalls, 0, reason: '启动失败时必须留给 UI 降级，不能退出');
    });
  });
}
