import 'dart:io';

import 'attachment_guard.dart';

const int _maxSymlinkExpansions = 40;
const int _maxCleanupDepth = 16;

final RegExp _windowsDrivePrefix = RegExp(r'^[A-Za-z]:/');

bool get fsIsCaseSensitiveFileSystem => !Platform.isWindows;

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

    final type = FileSystemEntity.typeSync(candidate, followLinks: false);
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

    current = _resolveNonLinkEntity(candidate, type);
  }

  return normalizeCanonicalPath(current);
}

String _resolveLink(
  String candidate,
  String parentDir,
  _LinkBudget budget,
) {
  try {
    final resolved = normalizeCanonicalPath(
      Link(candidate).resolveSymbolicLinksSync(),
    );
    if (resolved.isNotEmpty) {
      return resolved;
    }
  } on FileSystemException {
    // Dangling link or unreadable target; fall back to Link.targetSync().
  }

  try {
    final linkTarget = Link(candidate).targetSync();
    if (linkTarget.isEmpty || linkTarget.contains('\u0000')) {
      return '';
    }
    final forwardTarget = linkTarget.replaceAll('\\', '/');
    if (forwardTarget.startsWith('//')) {
      return '';
    }
    final nextTarget = _parseAbsolutePath(forwardTarget) != null
        ? forwardTarget
        : _joinPath(parentDir, forwardTarget);
    return _resolveCanonicalPath(nextTarget, budget);
  } on FileSystemException {
    return '';
  }
}

String _resolveNonLinkEntity(String candidate, FileSystemEntityType type) {
  try {
    final entity = switch (type) {
      FileSystemEntityType.directory => Directory(candidate),
      _ => File(candidate),
    };
    final resolved = normalizeCanonicalPath(entity.resolveSymbolicLinksSync());
    return resolved.isNotEmpty ? resolved : candidate;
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
  if (FileSystemEntity.typeSync(trimmedRoot, followLinks: false) !=
      FileSystemEntityType.directory) {
    return false;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(trimmedRoot);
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

  final trimmedRoot = _stripTrailingSlashes(rootPath);
  if (FileSystemEntity.typeSync(trimmedRoot, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }

  final canonicalRoot = fsResolveCanonicalFileSystemPath(trimmedRoot);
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
  if (FileSystemEntity.typeSync(trimmedPruneRoot, followLinks: false) !=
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

String _joinPath(String base, String segment) {
  if (base.endsWith('/')) {
    return '$base$segment';
  }
  return '$base/$segment';
}

String _stripTrailingSlashes(String rawPath) {
  var result = rawPath;
  while (result.length > 1 &&
      (result.endsWith('/') || result.endsWith('\\')) &&
      !(result.length == 3 && result[1] == ':')) {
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
