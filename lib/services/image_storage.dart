// Image storage service for 9Gaze slot photos.
//
// Copies gallery-picked images into the app's documents directory
// under gazes/<gazeId>/<slotKey>_<uuid>.jpg so that photos survive
// the user deleting or replacing their gallery originals.
//
// The copy is baked upright. Camera JPEGs often store pixels in
// sensor order and an EXIF orientation tag. Detection, thumbnails,
// and the slot painter then share one pixel space.
//
// Alongside the full-resolution original, three JPEG thumbnails are
// generated from the same directory:
//   <base>_thumb300.jpg — 300×300 px export crop.
//   <base>_thumb192.jpg — 192×192 px detail-grid preview.
//   <base>_thumb32.jpg  —  32×32 px home-list mosaic cell.
//
// "base" is the stem of the relative path without its .jpg extension.
// Example: gazes/3/primary_abc123.jpg produces
//   gazes/3/primary_abc123_thumb300.jpg, etc.
//
// All public methods are safe to call from any isolate that has
// access to the file system; they do not touch Flutter bindings
// except via [renderThumbJpeg], which uses dart:ui internally.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'package:kensa_9gaze/services/thumbnail_renderer.dart';

/// Manages on-disk storage of gaze-slot photos in the app sandbox.
///
/// Paths returned by [copySlotImage] are **relative** to the app
/// documents directory and must be resolved with [resolveAbsPath]
/// before opening a [File].
class ImageStorage {
  const ImageStorage._();

  static const _uuid = Uuid();

  /// Cached documents directory. Set by [warmDocsRoot] at startup
  /// so list builds can resolve thumbnail paths without awaiting.
  static String? _docsRootCache;

  /// Remembers the documents directory for synchronous path joins.
  static Future<void> warmDocsRoot() async {
    _docsRootCache ??= (await getApplicationDocumentsDirectory()).path;
  }

  /// Absolute thumbnail path, or null when [warmDocsRoot] has not
  /// finished yet.
  static String? thumbAbsPathSync(String relPath, ThumbSize size) {
    final root = _docsRootCache;
    if (root == null) return null;
    return p.join(root, resolveThumbRelPath(relPath, size));
  }

  // ── Path helpers ────────────────────────────────────────────

  /// Returns the absolute app documents directory path.
  static Future<String> _docsRoot() async {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  /// Converts a relative DB path to an absolute filesystem path.
  static Future<String> resolveAbsPath(String relativePath) async {
    final root = await _docsRoot();
    return p.join(root, relativePath);
  }

  /// Converts an absolute filesystem path to a relative DB path
  /// (relative to the app documents directory).
  static Future<String> _toRelPath(String absPath) async {
    final root = await _docsRoot();
    return p.relative(absPath, from: root);
  }

  /// Returns the relative path of the thumbnail derived from
  /// [relPath] for the given [size].
  ///
  /// The thumbnail sits beside the original file with a size
  /// suffix inserted before the extension. For example:
  ///   gazes/3/primary_abc.jpg + px300 →
  ///   gazes/3/primary_abc_thumb300.jpg
  static String resolveThumbRelPath(String relPath, ThumbSize size) {
    final ext = p.extension(relPath);
    final stem = relPath.substring(0, relPath.length - ext.length);
    return '${stem}_thumb${size.pixels}$ext';
  }

  /// Resolves [resolveThumbRelPath] to an absolute filesystem path.
  static Future<String> resolveThumbAbsPath(
    String relPath,
    ThumbSize size,
  ) async {
    final root = await _docsRoot();
    return p.join(root, resolveThumbRelPath(relPath, size));
  }

  // ── Core operations ─────────────────────────────────────────

  /// Copies [sourcePath] (gallery-picked file) into the app docs
  /// sandbox at `gazes/<gazeId>/<slotKey>_<uuid>.jpg`.
  ///
  /// Returns the **relative** path stored in the database.
  ///
  /// Uses a UUID suffix so that replacing a slot image with a new
  /// photo flushes iOS's image-decode cache (which is keyed by
  /// path). The old file is **not** deleted here; pass the old
  /// relative path to [deleteSlotFile] before or after.
  ///
  /// When the source carries an EXIF orientation other than 1,
  /// the saved JPEG is rotated so its pixels are upright and the
  /// orientation tag is cleared. Read width and height from this
  /// file after the method returns.
  static Future<String> copySlotImage({
    required String sourcePath,
    required int gazeId,
    required String slotKey,
  }) async {
    final root = await _docsRoot();
    final dir = Directory(p.join(root, 'gazes', '$gazeId'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    final filename = '${slotKey}_${_uuid.v4()}.jpg';
    final destAbs = p.join(dir.path, filename);

    await File(sourcePath).copy(destAbs);
    await _bakeCopiedJpeg(destAbs);

    return _toRelPath(destAbs);
  }

  /// Rewrites [destAbs] in place when EXIF orientation is not
  /// already upright. A decode failure leaves the copied bytes.
  static Future<void> _bakeCopiedJpeg(String destAbs) async {
    try {
      final file = File(destAbs);
      final bytes = await file.readAsBytes();
      final baked = await compute(
        _bakeJpegOrientation,
        Uint8List.fromList(bytes),
      );
      if (baked == null || baked.isEmpty) return;
      await file.writeAsBytes(baked, flush: true);
    } catch (_) {
      // Keep the original copy. Detection still runs on it.
    }
  }

  /// Generates (or regenerates) the three thumbnail JPEG files for
  /// the slot image at [relPath] using [params].
  ///
  /// The source JPEG is decoded once in a worker isolate. Existing
  /// thumbnails are overwritten, so this is safe after every Save.
  static Future<void> generateThumbnails({
    required String relPath,
    required SlotTransformParams params,
  }) async {
    final absPath = await resolveAbsPath(relPath);
    final source = File(absPath);
    if (!source.existsSync()) return;

    final bytes = await source.readAsBytes();
    final thumbs = await renderThumbSet(
      sourceBytes: Uint8List.fromList(bytes),
      params: params,
    );

    for (final size in ThumbSize.values) {
      final thumbAbs = await resolveThumbAbsPath(relPath, size);
      await File(thumbAbs).writeAsBytes(thumbs[size], flush: true);
      // Same path reused across updates; evict decode cache so UI
      // reloads latest bytes immediately after save.
      await FileImage(File(thumbAbs)).evict();
    }
  }

  /// Deletes the file at [relativePath] from the app docs dir.
  ///
  /// Silently no-ops if the file no longer exists so that callers
  /// do not need to guard against double-delete.
  static Future<void> deleteSlotFile(String relativePath) async {
    final absPath = await resolveAbsPath(relativePath);
    final file = File(absPath);
    if (file.existsSync()) {
      await file.delete();
    }
  }

  /// Deletes all three thumbnail files derived from [relPath].
  ///
  /// Silently skips thumbnails that do not yet exist so callers do
  /// not need to guard against partial generation states.
  static Future<void> deleteThumbnails(String relPath) async {
    for (final size in ThumbSize.values) {
      final thumbAbs = await resolveThumbAbsPath(relPath, size);
      final file = File(thumbAbs);
      if (file.existsSync()) {
        await FileImage(file).evict();
        await file.delete();
      }
    }
  }

  /// Deletes the entire `gazes/<gazeId>/` directory and all slot
  /// images and thumbnails inside it.
  ///
  /// Call this when a gaze session is deleted so orphaned files do
  /// not accumulate in the app sandbox.
  static Future<void> deleteGazeDirectory(int gazeId) async {
    final root = await _docsRoot();
    final dir = Directory(p.join(root, 'gazes', '$gazeId'));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }
}

/// Rewrites a JPEG so its pixels are upright.
///
/// Returns null when [bytes] are already upright or cannot be
/// decoded, so the caller keeps the original file.
///
/// [img.decodeImage] applies EXIF orientation and then clears the
/// tag. The tag is read from the file bytes first, otherwise an
/// oriented photo would look upright in memory and never be saved.
Uint8List? _bakeJpegOrientation(Uint8List bytes) {
  final orientation = _jpegOrientation(bytes);
  if (orientation == null || orientation == 1) return null;

  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  decoded.exif.imageIfd.orientation = null;
  return Uint8List.fromList(img.encodeJpg(decoded, quality: 95));
}

/// Reads a JPEG EXIF orientation, or null when the tag is absent.
int? _jpegOrientation(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    return null;
  }

  var i = 2;
  while (i + 4 < bytes.length) {
    if (bytes[i] != 0xFF) return null;
    i++;
    while (i < bytes.length && bytes[i] == 0xFF) {
      i++;
    }
    if (i >= bytes.length) return null;

    final marker = bytes[i];
    i++;
    if (marker == 0xD9 || marker == 0xDA) return null;
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      continue;
    }
    if (i + 2 > bytes.length) return null;

    final segLen = (bytes[i] << 8) | bytes[i + 1];
    if (segLen < 2 || i + segLen > bytes.length) return null;
    if (marker == 0xE1) {
      final orientation = _orientationFromApp1(bytes, i + 2, i + segLen);
      if (orientation != null) return orientation;
    }
    i += segLen;
  }
  return null;
}

/// Reads orientation (tag 0x0112) from one APP1 EXIF segment.
int? _orientationFromApp1(Uint8List bytes, int start, int end) {
  if (end - start < 14) return null;
  final isExif =
      bytes[start] == 0x45 &&
      bytes[start + 1] == 0x78 &&
      bytes[start + 2] == 0x69 &&
      bytes[start + 3] == 0x66 &&
      bytes[start + 4] == 0 &&
      bytes[start + 5] == 0;
  if (!isExif) return null;

  final tiff = start + 6;
  if (tiff + 8 > end) return null;
  final little = bytes[tiff] == 0x49 && bytes[tiff + 1] == 0x49;
  final big = bytes[tiff] == 0x4D && bytes[tiff + 1] == 0x4D;
  if (!little && !big) return null;

  int u16(int offset) {
    final a = bytes[offset];
    final b = bytes[offset + 1];
    return little ? (b << 8) | a : (a << 8) | b;
  }

  int u32(int offset) {
    final a = bytes[offset];
    final b = bytes[offset + 1];
    final c = bytes[offset + 2];
    final d = bytes[offset + 3];
    return little
        ? (d << 24) | (c << 16) | (b << 8) | a
        : (a << 24) | (b << 16) | (c << 8) | d;
  }

  if (u16(tiff + 2) != 0x2A) return null;
  final ifd = tiff + u32(tiff + 4);
  if (ifd < tiff || ifd + 2 > end) return null;

  final count = u16(ifd);
  var entry = ifd + 2;
  for (var n = 0; n < count; n++) {
    if (entry + 12 > end) return null;
    if (u16(entry) == 0x0112) {
      final type = u16(entry + 2);
      if (type == 3) return u16(entry + 8);
      if (type == 4) return u32(entry + 8);
      return null;
    }
    entry += 12;
  }
  return null;
}
