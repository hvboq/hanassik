bool get isCaseSensitiveFileSystem => true;

String resolveCanonicalFileSystemPath(String rawPath) => rawPath;

bool deleteFileIfWithinDirectory(
  String rootPath,
  String targetPath, {
  String? pruneEmptyParentWithinRoot,
}) {
  return false;
}

int clearDirectoryContentsWithinRoot(String rootPath) => 0;
