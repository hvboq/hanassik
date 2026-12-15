bool get fsIsCaseSensitiveFileSystem => true;

String fsResolveCanonicalFileSystemPath(String rawPath) => rawPath;

bool fsDeleteFileIfWithinDirectory(
  String rootPath,
  String targetPath, {
  String? pruneEmptyParentWithinRoot,
}) {
  return false;
}

int fsClearDirectoryContentsWithinRoot(String rootPath) => 0;
