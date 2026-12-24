import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import 'local_script_store.dart' show sourcePacksDirectory;

/// The fixed entry timestamp written into a repacked legacy archive.
///
/// Every entry gets the same time so packing one directory twice yields the
/// same bytes -- and therefore the same directory name -- even if the files
/// were copied or touched in between. 2000-01-01 UTC, seconds since epoch.
const int _fixedZipTimestamp = 946684800;

/// MD5 of a file's bytes, streamed in chunks.
///
/// A market pack carries jars and covers and can run to hundreds of megabytes;
/// reading it whole just for a checksum is how the app ran out of memory once.
Future<String> md5OfFile(File file) async {
  final collector = _DigestCollector();
  final input = crypto.md5.startChunkedConversion(collector);
  await for (final chunk in file.openRead()) {
    input.add(chunk);
  }
  input.close();
  return collector.value.toString();
}

/// Writes the contents of [dir] into a ZIP at [zipPath].
///
/// Entries are named relative to [dir] and sorted, with a fixed timestamp and
/// fixed permissions, so the output depends only on the files' paths and
/// bytes. The archive is streamed entry by entry: nothing larger than the
/// deflate buffer is held in memory.
Future<void> packDirectoryToZip(Directory dir, String zipPath) async {
  final entries = dir.listSync(recursive: true, followLinks: false)
    ..sort((a, b) => _relativeName(dir, a).compareTo(_relativeName(dir, b)));
  final archive = Archive();
  final opened = <InputFileStream>[];
  try {
    for (final entry in entries) {
      final name = _relativeName(dir, entry);
      if (name.isEmpty) continue;
      if (entry is Directory) {
        archive.add(
          ArchiveFile.directory('$name/')
            ..lastModTime = _fixedZipTimestamp
            ..mode = 0x1ed,
        );
      } else if (entry is File) {
        final input = InputFileStream(entry.path);
        opened.add(input);
        archive.add(
          ArchiveFile.stream(name, input)
            ..lastModTime = _fixedZipTimestamp
            ..mode = 0x1a4,
        );
      }
    }
    final output = OutputFileStream(zipPath);
    try {
      ZipEncoder().encodeStream(archive, output);
    } finally {
      await output.close();
    }
  } finally {
    for (final input in opened) {
      try {
        input.closeSync();
      } on Object {
        // Already closed while the encoder moved on.
      }
    }
  }
}

/// Moves an unpacked package from the old `imported/<name>/` layout into the
/// original's content-addressed `source_packs/<md5>/` layout.
///
/// The directory is renamed after the MD5 of `bundle.zip`, which is kept beside
/// the extracted files -- the same shape the original app keeps. The archive
/// is produced by packing the extracted tree, so its name is a hash of what we
/// have on disk; when the original archive is still available (any new import)
/// that archive itself is stored and hashed instead.
///
/// The work happens in a staging folder beside the destination and is renamed
/// into place only once complete, so a crash leaves either the old package or
/// the new one, never half of each. Returns the directory the package now
/// lives in.
Future<Directory> adoptImportedPackage(
  Directory packageDir, {
  Directory? packsRoot,
}) async {
  final root = packsRoot ?? sourcePacksDirectory();
  root.createSync(recursive: true);
  final staging = Directory(
    p.join(root.path, '.tmp-${DateTime.now().microsecondsSinceEpoch}'),
  )..createSync(recursive: true);
  Directory? target;
  try {
    final archive = File(p.join(staging.path, 'bundle.zip'));
    await packDirectoryToZip(packageDir, archive.path);
    final digest = await md5OfFile(archive);
    target = Directory(p.join(root.path, digest));
    if (!target.existsSync()) {
      await _copyChildren(packageDir, staging);
      staging.renameSync(target.path);
    }
  } finally {
    if (staging.existsSync()) {
      try {
        staging.deleteSync(recursive: true);
      } on FileSystemException {
        // A leftover staging folder costs only disk space.
      }
    }
  }
  try {
    packageDir.deleteSync(recursive: true);
  } on FileSystemException {
    // A locked file leaves the old copy behind; the prune sweep collects it
    // once nothing points there any more.
  }
  return target;
}

/// Copies every child of [from] into [to], skipping a root `bundle.zip`: that
/// name belongs to the archive packed beside the contents.
Future<void> _copyChildren(Directory from, Directory to) async {
  for (final child in from.listSync(followLinks: false)) {
    final name = p.basename(child.path);
    if (name == 'bundle.zip') continue;
    if (child is Directory) {
      await _copyTree(child, Directory(p.join(to.path, name)));
    } else if (child is File) {
      await child.copy(p.join(to.path, name));
    }
  }
}

Future<void> _copyTree(Directory from, Directory to) async {
  to.createSync(recursive: true);
  for (final child in from.listSync(followLinks: false)) {
    final name = p.basename(child.path);
    if (child is Directory) {
      await _copyTree(child, Directory(p.join(to.path, name)));
    } else if (child is File) {
      await child.copy(p.join(to.path, name));
    }
  }
}

/// [entry]'s path inside [dir], with forward slashes so archive entry names
/// are the same on every platform.
String _relativeName(Directory dir, FileSystemEntity entry) {
  final relative = p.relative(entry.path, from: dir.path);
  return p.posix.joinAll(p.split(relative));
}

class _DigestCollector implements Sink<crypto.Digest> {
  crypto.Digest? _value;

  crypto.Digest get value => _value!;

  @override
  void add(crypto.Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
