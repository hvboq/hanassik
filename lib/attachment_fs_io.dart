import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'attachment_guard.dart';

const int _maxSymlinkExpansions = 40;
const int _maxCleanupDepth = 16;

@visibleForTesting
class AttachmentFsOps {
  const AttachmentFsOps({
    this.entityTypeSync = _defaultEntityTypeSync,
    this.resolveSymbolicLinksSync = _defaultResolveSymbolicLinksSync,
    this.linkTargetSync = _defaultLinkTargetSync,
  });

  final FileSystemEntityType Function(String path, {required bool followLinks})
      entityTypeSync;
  final String Function(String path, FileSystemEntityType type)
      resolveSymbolicLinksSync;
  final String Function(String path) linkTargetSync;

  static FileSystemEntityType _defaultEntityTypeSync(
    String path, {
    required bool followLinks,
  }) {
    return FileSystemEntity.typeSync(path, followLinks: followLinks);
  }

  static String _defaultResolveSymbolicLinksSync(
    String path,
    FileSystemEntityType type,
  ) {
    final entity = switch (type) {
      FileSystemEntityType.directory => Directory(path),
      FileSystemEntityType.link => Link(path),
      _ => File(path),
    };
    return entity.resolveSymbolicLinksSync();
  }

  static String _defaultLinkTargetSync(String path) {
    return Link(path).targetSync();
  }
}

const AttachmentFsOps _defaultFsOps = AttachmentFsOps();

@visibleForTesting
AttachmentFsOps? fsOpsOverride;

AttachmentFsOps get _fsOps => fsOpsOverride ?? _defaultFsOps;

bool get fsIsCaseSensitiveFileSystem => !Platform.isWindows;

final RegExp _windowsDrivePrefix = RegExp(r'^[A-Za-z]:/');
final RegExp _windowsDriveOnlyPrefix = RegExp(r'^[A-Za-z]:');

class _LinkBudget {
  _LinkBudget(this.remaining);

  int remaining;
}

({String rootPrefix, String remainder})? _parseAbsolutePath(String rawPath) {
  if (rawPath.isEmpty || rawPath.contains('\u0000')) {
    return null;
  }

  final forwardSlashes = rawPath.replaceAll('\\', '/');
  if (_windowsDrivePrefix.hasMatch(forwardSlashes)) {
    return (
      rootPrefix: '${forwardSlashes[0].toUpperCase()}:/',
      remainder: forwardSlashes.substring(3),
    );
  }
  if (forwardSlashes.startsWith('/')) {
    if (forwardSlashes.startsWith('//')) {
      return null;
    }
    return (
      rootPrefix: '/',
      remainder: forwardSlashes.substring(1),
    );
  }
  return null;
}

String fsResolveCanonicalFileSystemPath(String rawPath) {
  return _resolveCanonicalPath(rawPath, _LinkBudget(_maxSymlinkExpansions));
}

String _resolveCanonicalPath(String rawPath, _LinkBudget budget) {
  final parsed = _parseAbsolutePath(rawPath);
  if (parsed == null) {
    return '';
  }

  var current = parsed.rootPrefix;
  var missingDepth = 0;

  for (final segment in parsed.remainder.split('/')) {
    if (segment.isEmpty || segment == '.') {
      continue;
    }
    if (segment == '..') {
      if (missingDepth > 0) {
        missingDepth--;
      }
      current = _parentPath(current) ?? current;
      continue;
    }

    final candidate = _joinPath(current, segment);
    if (missingDepth > 0) {
      missingDepth++;
      current = candidate;
      continue;
    }

    final type = _fsOps.entityTypeSync(candidate, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      missingDepth = 1;
      current = candidate;
      continue;
    }

    if (type == FileSystemEntityType.link) {
      if (budget.remaining <= 0) {
        return '';
      }
      budget.remaining--;

      final resolvedLink = _resolveLink(candidate, current, budget);
      if (resolvedLink.isEmpty) {
        return '';
      }
      current = resolvedLink;
      continue;
    }

    final resolvedEntity = _resolveNonLinkEntity(candidate, type);
    if (resolvedEntity.isEmpty) {
      return '';
    }
    current = resolvedEntity;
  }

  return normalizeCanonicalPath(current);
}

String _resolveLink(
  String candidate,
  String parentDir,
  _LinkBudget budget,
) {
  try {
    return normalizeCanonicalPath(
      _fsOps.resolveSymbolicLinksSync(candidate, FileSystemEntityType.link),
    );
  } on FileSystemException {
    // Dangling link or unreadable target; fall back to Link.targetSync().
  }

  try {
    final linkTarget = _fsOps.linkTargetSync(candidate);
    if (linkTarget.isEmpty || linkTarget.contains('\u0000')) {
      return '';
    }
    if (_parseAbsolutePath(linkTarget) != null) {
      return _resolveCanonicalPath(linkTarget, budget);
    }
    final forwardTarget = linkTarget.replaceAll('\\', '/');
    if (forwardTarget.startsWith('/') ||
        _windowsDriveOnlyPrefix.hasMatch(forwardTarget)) {
      return '';
    }
    return _resolveCanonicalPath(_joinPath(parentDir, linkTarget), budget);
  } on FileSystemException {
    return '';
  }
}

String _resolveNonLinkEntity(String candidate, FileSystemEntityType type) {
  try {
    return normalizeCanonicalPath(
      _fsOps.resolveSymbolicLinksSync(candidate, type),
    );
  } on FileSystemException {
    return candidate;
  }
}

bool fsDeleteFileIfWithinDirectory(
  String rootPath,
  String targetPath, {
  String? pruneEmptyParentWithinRoot,
}) {
  if (rootPath.isEmpty ||
      targetPath.isEmpty ||
      rootPath.contains('\u0000') ||
      targetPath.contains('\u0000')) {
    return false;
  }

  final trimmedRoot = _stripTrailingSlashes(rootPath);
  if (trimmedRoot.isEmpty || _parseAbsolutePath(targetPath) == null) {
    return false;
  }
  if (_fsOps.entityTypeSync(trimmedRoot, followLinks: false) !=
      FileSystemEntityType.directory) {
    return false;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(trimmedRoot);
  if (canonicalRoot.isEmpty) {
    return false;
  }

  final rawType = _fsOps.entityTypeSync(targetPath, followLinks: false);
  if (rawType != FileSystemEntityType.file) {
    return false;
  }

  final canonicalTarget = fsResolveCanonicalFileSystemPath(targetPath);
  if (canonicalTarget.isEmpty ||
      !isPathWithinDirectory(
        canonicalRoot,
        canonicalTarget,
        caseSensitive: fsIsCaseSensitiveFileSystem,
      )) {
    return false;
  }

  final canonicalType =
      _fsOps.entityTypeSync(canonicalTarget, followLinks: false);
  if (canonicalType != FileSystemEntityType.file) {
    return false;
  }

  try {
    File(canonicalTarget).deleteSync();
  } on FileSystemException {
    return false;
  }

  if (pruneEmptyParentWithinRoot != null) {
    _pruneEmptyParent(canonicalTarget, pruneEmptyParentWithinRoot);
  }
  return true;
}

int fsClearDirectoryContentsWithinRoot(String rootPath) {
  if (rootPath.isEmpty || rootPath.contains('\u0000')) {
    return 0;
  }

  final trimmedRoot = _stripTrailingSlashes(rootPath);
  if (trimmedRoot.isEmpty) {
    return 0;
  }
  final rootType = _fsOps.entityTypeSync(trimmedRoot, followLinks: false);
  if (rootType != FileSystemEntityType.directory) {
    return 0;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(trimmedRoot);
  if (canonicalRoot.isEmpty || _parentPath(canonicalRoot) == null) {
    return 0;
  }

  final rootDir = Directory(canonicalRoot);
  if (!rootDir.existsSync()) {
    return 0;
  }

  return _deleteChildrenWithinRoot(canonicalRoot, canonicalRoot, rootDir, 0);
}

int _deleteChildrenWithinRoot(
  String canonicalRoot,
  String canonicalCurrent,
  Directory currentDir,
  int depth,
) {
  if (depth >= _maxCleanupDepth) {
    return 0;
  }

  List<FileSystemEntity> entries;
  try {
    entries = currentDir.listSync(followLinks: false);
  } on FileSystemException {
    return 0;
  }

  var deleted = 0;
  for (final entry in entries) {
    final type = _fsOps.entityTypeSync(entry.path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      continue;
    }

    final entryName = _basename(entry.path.replaceAll('\\', '/'));
    if (entryName.isEmpty || entryName == '.' || entryName == '..') {
      continue;
    }
    final expectedCanonical = _joinPath(canonicalCurrent, entryName);
    final canonicalEntry = fsResolveCanonicalFileSystemPath(entry.path);
    if (canonicalEntry != expectedCanonical ||
        !isPathWithinDirectory(
          canonicalRoot,
          canonicalEntry,
          caseSensitive: fsIsCaseSensitiveFileSystem,
        )) {
      continue;
    }

    if (type == FileSystemEntityType.directory) {
      final dir = Directory(canonicalEntry);
      deleted += _deleteChildrenWithinRoot(
        canonicalRoot,
        canonicalEntry,
        dir,
        depth + 1,
      );
      try {
        dir.deleteSync();
        deleted++;
      } on FileSystemException {
        // Ignore entries that could not be removed.
      }
    } else if (type == FileSystemEntityType.file) {
      try {
        File(canonicalEntry).deleteSync();
        deleted++;
      } on FileSystemException {
        // Ignore entries that could not be removed.
      }
    }
  }
  return deleted;
}

void _pruneEmptyParent(String canonicalTarget, String pruneRootPath) {
  if (pruneRootPath.isEmpty || pruneRootPath.contains('\u0000')) {
    return;
  }

  final trimmedPruneRoot = _stripTrailingSlashes(pruneRootPath);
  if (trimmedPruneRoot.isEmpty) {
    return;
  }
  if (_fsOps.entityTypeSync(trimmedPruneRoot, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }

  final canonicalPruneRoot = fsResolveCanonicalFileSystemPath(trimmedPruneRoot);
  if (canonicalPruneRoot.isEmpty) {
    return;
  }

  final parentPath = _parentPath(canonicalTarget);
  if (parentPath == null) {
    return;
  }

  if (_fsOps.entityTypeSync(parentPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }

  final canonicalParent = fsResolveCanonicalFileSystemPath(parentPath);
  if (!isPathWithinDirectory(
    canonicalPruneRoot,
    canonicalParent,
    caseSensitive: fsIsCaseSensitiveFileSystem,
  )) {
    return;
  }

  try {
    final parentDir = Directory(canonicalParent);
    if (parentDir.existsSync() &&
        parentDir.listSync(followLinks: false).isEmpty) {
      parentDir.deleteSync();
    }
  } on FileSystemException {
    // Ignore non-empty or already removed parent directories.
  }
}

String _joinPath(String base, String segment) {
  if (base.endsWith('/')) {
    return '$base$segment';
  }
  return '$base/$segment';
}

String _stripTrailingSlashes(String rawPath) {
  final parsed = _parseAbsolutePath(rawPath);
  if (parsed == null) {
    return '';
  }
  var result = rawPath;
  while (result.length > parsed.rootPrefix.length &&
      (result.endsWith('/') || result.endsWith('\\'))) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

String? _parentPath(String normalizedPath) {
  if (normalizedPath == '/' ||
      (normalizedPath.length == 3 && normalizedPath.endsWith(':/'))) {
    return null;
  }

  final slashIndex = normalizedPath.lastIndexOf('/');
  if (slashIndex < 0) {
    return null;
  }
  if (slashIndex == 0) {
    return '/';
  }
  if (slashIndex == 2 && normalizedPath[1] == ':') {
    return normalizedPath.substring(0, 3);
  }
  return normalizedPath.substring(0, slashIndex);
}

String _basename(String normalizedPath) {
  final slashIndex = normalizedPath.lastIndexOf('/');
  if (slashIndex < 0 || slashIndex == normalizedPath.length - 1) {
    return '';
  }
  return normalizedPath.substring(slashIndex + 1);
}
