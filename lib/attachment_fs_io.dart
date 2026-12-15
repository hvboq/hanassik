import 'dart:io';

import 'attachment_guard.dart';

bool get fsIsCaseSensitiveFileSystem => !Platform.isWindows;

String fsResolveCanonicalFileSystemPath(String rawPath) {
  return _resolveCanonicalPathWithDepth(rawPath, 0);
}

String _resolveCanonicalPathWithDepth(String rawPath, int depth) {
  if (depth > 16 || rawPath.isEmpty || rawPath.contains('\u0000')) {
    return '';
  }

  final normalized = normalizeCanonicalPath(rawPath);
  if (normalized.isEmpty) {
    return '';
  }

  final trailingSegments = <String>[];
  var current = normalized;

  while (true) {
    final type = FileSystemEntity.typeSync(current, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      final resolved = _resolveExistingEntity(current, type, depth);
      if (resolved.isEmpty) {
        return '';
      }
      if (trailingSegments.isEmpty) {
        return resolved;
      }
      final combined = [
        resolved,
        ...trailingSegments.reversed,
      ].join('/');
      return normalizeCanonicalPath(combined);
    }

    final parent = _parentPath(current);
    if (parent == null || parent == current) {
      return normalized;
    }

    final segment = _basename(current);
    if (segment.isNotEmpty) {
      trailingSegments.add(segment);
    }
    current = parent;
  }
}

String _resolveExistingEntity(
  String current,
  FileSystemEntityType type,
  int depth,
) {
  try {
    final entity = switch (type) {
      FileSystemEntityType.directory => Directory(current),
      FileSystemEntityType.link => Link(current),
      _ => File(current),
    };
    return normalizeCanonicalPath(entity.resolveSymbolicLinksSync());
  } on FileSystemException {
    if (type != FileSystemEntityType.link) {
      return normalizeCanonicalPath(current);
    }
  }

  try {
    final linkTarget = Link(current).targetSync();
    if (linkTarget.isEmpty || linkTarget.contains('\u0000')) {
      return '';
    }
    final resolvedTarget = normalizeCanonicalPath(linkTarget);
    if (resolvedTarget.isNotEmpty) {
      return _resolveCanonicalPathWithDepth(resolvedTarget, depth + 1);
    }
    final parent = _parentPath(current);
    if (parent == null) {
      return '';
    }
    final separator = parent.endsWith('/') ? '' : '/';
    final joined = '$parent$separator$linkTarget';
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

  final canonicalRoot = fsResolveCanonicalFileSystemPath(rootPath);
  if (canonicalRoot.isEmpty) {
    return false;
  }

  final normalizedTarget = normalizeCanonicalPath(targetPath);
  if (normalizedTarget.isEmpty) {
    return false;
  }

  final type = FileSystemEntity.typeSync(normalizedTarget, followLinks: false);
  if (type == FileSystemEntityType.notFound ||
      type == FileSystemEntityType.link ||
      type == FileSystemEntityType.directory) {
    return false;
  }

  final canonicalTarget = fsResolveCanonicalFileSystemPath(normalizedTarget);
  if (!isPathWithinDirectory(
    canonicalRoot,
    canonicalTarget,
    caseSensitive: fsIsCaseSensitiveFileSystem,
  )) {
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
  final canonicalRoot = fsResolveCanonicalFileSystemPath(rootPath);
  if (canonicalRoot.isEmpty) {
    return 0;
  }

  final rootDir = Directory(canonicalRoot);
  if (!rootDir.existsSync()) {
    return 0;
  }

  return _deleteChildrenWithinRoot(canonicalRoot, rootDir);
}

int _deleteChildrenWithinRoot(String canonicalRoot, Directory currentDir) {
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

    final canonicalEntry = fsResolveCanonicalFileSystemPath(entry.path);
    if (!isPathWithinDirectory(
      canonicalRoot,
      canonicalEntry,
      caseSensitive: fsIsCaseSensitiveFileSystem,
    )) {
      continue;
    }

    if (type == FileSystemEntityType.directory) {
      final dir = Directory(canonicalEntry);
      deleted += _deleteChildrenWithinRoot(canonicalRoot, dir);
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
  final canonicalPruneRoot = fsResolveCanonicalFileSystemPath(pruneRootPath);
  if (canonicalPruneRoot.isEmpty) {
    return;
  }

  final parentPath = _parentPath(canonicalTarget);
  if (parentPath == null) {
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
