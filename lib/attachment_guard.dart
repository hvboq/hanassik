import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'attachment_fs_stub.dart' if (dart.library.io) 'attachment_fs_io.dart';

final RegExp _windowsDrivePrefix = RegExp(r'^[A-Za-z]:/');
final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');

/// Normalizes an absolute filesystem path into a canonical forward-slash form.
///
/// Returns an empty string for relative, empty, or NUL-containing paths.
String normalizeCanonicalPath(String rawPath) {
  if (rawPath.isEmpty || rawPath.contains('\u0000')) {
    return '';
  }

  final forwardSlashes = rawPath.replaceAll('\\', '/');
  late final String rootPrefix;
  late final String remainder;

  if (_windowsDrivePrefix.hasMatch(forwardSlashes)) {
    rootPrefix = '${forwardSlashes[0].toUpperCase()}:/';
    remainder = forwardSlashes.substring(3);
  } else if (forwardSlashes.startsWith('/')) {
    if (forwardSlashes.startsWith('//')) {
      return '';
    }
    rootPrefix = '/';
    remainder = forwardSlashes.substring(1);
  } else {
    return '';
  }

  final segments = <String>[];
  for (final segment in remainder.split('/')) {
    if (segment.isEmpty || segment == '.') {
      continue;
    }
    if (segment == '..') {
      if (segments.isNotEmpty) {
        segments.removeLast();
      }
      continue;
    }
    segments.add(segment);
  }

  if (segments.isEmpty) {
    return rootPrefix;
  }
  return '$rootPrefix${segments.join('/')}';
}

/// Returns true only when [targetPath] is strictly inside [rootPath] (or equal
/// to [rootPath] when [allowEqual] is true) using a directory-boundary check.
///
/// Sibling paths sharing a string prefix (for example `/tmp/cache_evil/file`
/// vs `/tmp/cache`) always return false.
bool isPathWithinDirectory(
  String rootPath,
  String targetPath, {
  bool allowEqual = false,
  bool? caseSensitive,
}) {
  final canonicalRoot = normalizeCanonicalPath(rootPath);
  final canonicalTarget = normalizeCanonicalPath(targetPath);
  if (canonicalRoot.isEmpty || canonicalTarget.isEmpty) {
    return false;
  }

  final effectiveCaseSensitive = caseSensitive ??
      !(_windowsDrivePrefix.hasMatch(canonicalRoot) ||
          _windowsDrivePrefix.hasMatch(canonicalTarget));
  final root =
      effectiveCaseSensitive ? canonicalRoot : canonicalRoot.toLowerCase();
  final target =
      effectiveCaseSensitive ? canonicalTarget : canonicalTarget.toLowerCase();

  if (target == root) {
    return allowEqual;
  }
  if (root.endsWith('/')) {
    return target.startsWith(root);
  }
  return target.startsWith('$root/');
}

/// Resolves symlinks on the local filesystem before checking directory bounds.
bool isFilePathWithinDirectory(
  String rootPath,
  String targetPath, {
  bool allowEqual = false,
}) {
  final canonicalRoot = fsResolveCanonicalFileSystemPath(rootPath);
  final canonicalTarget = fsResolveCanonicalFileSystemPath(targetPath);
  return isPathWithinDirectory(
    canonicalRoot,
    canonicalTarget,
    allowEqual: allowEqual,
    caseSensitive: fsIsCaseSensitiveFileSystem,
  );
}

/// Deletes a regular temporary file only if its symlink-resolved canonical path
/// resides strictly inside [allowedRoot].
bool deleteTemporaryFileWithinRoot(
  String allowedRoot,
  String targetPath, {
  String? pruneEmptyParentWithinRoot,
}) {
  return fsDeleteFileIfWithinDirectory(
    allowedRoot,
    targetPath,
    pruneEmptyParentWithinRoot: pruneEmptyParentWithinRoot,
  );
}

/// Recursively deletes regular files and subdirectories strictly within
/// [rootPath], skipping symlinks and any path resolving outside [rootPath].
int clearTemporaryDirectoryWithinRoot(String rootPath) {
  return fsClearDirectoryContentsWithinRoot(rootPath);
}

/// Extracts a safe display filename without path separators or control chars.
String? sanitizeAttachmentFileName(String rawName, {int maxLength = 120}) {
  if (maxLength <= 0) {
    return null;
  }

  final stripped = rawName.replaceAll(_controlChars, '').trim();
  if (stripped.isEmpty) {
    return null;
  }

  final segments = stripped
      .split(RegExp(r'[/\\]+'))
      .map((segment) => segment.trim())
      .where((segment) => segment.isNotEmpty)
      .toList();
  if (segments.isEmpty) {
    return null;
  }

  var baseName = segments.last;
  if (baseName.length > maxLength) {
    baseName = _truncateUtf16Safe(baseName, maxLength).trimRight();
  }
  if (baseName.isEmpty || baseName == '.' || baseName == '..') {
    return null;
  }
  return baseName;
}

String _truncateUtf16Safe(String value, int maxLength) {
  if (value.length <= maxLength) {
    return value;
  }
  var end = maxLength;
  if (end > 0) {
    final lastUnit = value.codeUnitAt(end - 1);
    if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
      end--;
    }
  }
  return value.substring(0, end);
}

/// Reads at most [maxBytes] from [stream], cancelling immediately on overflow.
Future<Uint8List?> readBoundedStream(
  Stream<List<int>> stream, {
  required int maxBytes,
}) async {
  if (maxBytes <= 0) {
    return null;
  }

  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (chunk.isEmpty) {
      continue;
    }
    if (chunk.length > maxBytes || builder.length + chunk.length > maxBytes) {
      return null;
    }
    builder.add(chunk);
  }

  if (builder.isEmpty) {
    return null;
  }
  return builder.takeBytes();
}

/// Platform channel bridge for querying and cleaning Android picker cache dirs.
class PickerCacheBridge {
  static const MethodChannel _channel =
      MethodChannel('com.hanassik.hanassik/picker_cache');

  @visibleForTesting
  static Future<String?> Function()? appCacheDirOverride;

  @visibleForTesting
  static Future<String?> Function()? pickerCacheDirOverride;

  @visibleForTesting
  static Future<bool> Function()? clearPickerCacheOverride;

  static Future<String?> getAppCacheDir() async {
    final override = appCacheDirOverride;
    if (override != null) {
      return override();
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>('getAppCacheDir');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<String?> getPickerCacheDir() async {
    final override = pickerCacheDirOverride;
    if (override != null) {
      return override();
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>('getPickerCacheDir');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<bool> clearPickerCache() async {
    final override = clearPickerCacheOverride;
    if (override != null) {
      return override();
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('clearPickerCache') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
