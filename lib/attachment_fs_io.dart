import 'dart:io';

import 'attachment_guard.dart';

const int _maxSymlinkDepth = 16;
const int _maxCleanupDepth = 16;

final RegExp _windowsDrivePrefix = RegExp(r'^[A-Za-z]:/');

bool get fsIsCaseSensitiveFileSystem => !Platform.isWindows;

String fsResolveCanonicalFileSystemPath(String rawPath) {
  return _resolveCanonicalPathWithDepth(rawPath, 0);
}

String _resolveCanonicalPathWithDepth(String rawPath, int depth) {
  if (depth > _maxSymlinkDepth ||
      rawPath.isEmpty ||
      rawPath.contains('\u0000')) {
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

  var current = rootPrefix;
  for (final segment in remainder.split('/')) {
    if (segment.isEmpty || segment == '.') {
      continue;
    }
    if (segment == '..') {
      current = _parentPath(current) ?? rootPrefix;
      continue;
    }

    final next =
        current.endsWith('/') ? '$current$segment' : '$current/$segment';
    final type = FileSystemEntity.typeSync(next, followLinks: false);
    if (type == FileSystemEntityType.link) {
      final resolved = _resolveLinkTarget(next, current, depth);
      if (resolved.isEmpty) {
        return '';
      }
      current = resolved;
    } else {
      current = next;
    }
  }

  return normalizeCanonicalPath(current);
}

String _resolveLinkTarget(String linkPath, String parentDir, int depth) {
  if (depth >= _maxSymlinkDepth) {
    return '';
  }
  try {
    final linkTarget = Link(linkPath).targetSync();
    if (linkTarget.isEmpty || linkTarget.contains('\u0000')) {
      return '';
    }
    final forwardTarget = linkTarget.replaceAll('\\', '/');
    if (forwardTarget.startsWith('//')) {
      return '';
    }
    if (forwardTarget.startsWith('/') ||
        _windowsDrivePrefix.hasMatch(forwardTarget)) {
      return _resolveCanonicalPathWithDepth(forwardTarget, depth + 1);
    }
    final separator = parentDir.endsWith('/') ? '' : '/';
    final joined = '$parentDir$separator$forwardTarget';
    return _resolveCanonicalPathWithDepth(joined, depth + 1);
  } on FileSystemException {
    return '';
  }
}

bool fsDeleteFileIfWithinDirectory(
  String rootPath,
  String targetPath, {
  String? pruneEmptyParentWithinRoot,
}) {
  if (rootPath.isEmpty || targetPath.isEmpty) {
    return false;
  }

  if (FileSystemEntity.typeSync(rootPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return false;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(rootPath);
  if (canonicalRoot.isEmpty) {
    return false;
  }

  final rawType = FileSystemEntity.typeSync(targetPath, followLinks: false);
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

  if (FileSystemEntity.typeSync(canonicalTarget, followLinks: false) !=
      FileSystemEntityType.file) {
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

  if (FileSystemEntity.typeSync(rootPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(rootPath);
  if (canonicalRoot.isEmpty) {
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
    final type = FileSystemEntity.typeSync(entry.path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      continue;
    }

    final entryName = _basename(entry.path.replaceAll('\\', '/'));
    if (entryName.isEmpty || entryName == '.' || entryName == '..') {
      continue;
    }
    final expectedCanonical = canonicalCurrent.endsWith('/')
        ? '$canonicalCurrent$entryName'
        : '$canonicalCurrent/$entryName';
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
  if (FileSystemEntity.typeSync(pruneRootPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }

  final canonicalPruneRoot = fsResolveCanonicalFileSystemPath(pruneRootPath);
  if (canonicalPruneRoot.isEmpty) {
    return;
  }

  final parentPath = _parentPath(canonicalTarget);
  if (parentPath == null) {
    return;
  }

  if (FileSystemEntity.typeSync(parentPath, followLinks: false) !=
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
