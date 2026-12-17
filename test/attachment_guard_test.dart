import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanassik/attachment_guard.dart';

void main() {
  group('isPathWithinDirectory', () {
    test('rejects sibling directory prefix bypass attempts', () {
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache_evil/file.txt'),
        isFalse,
      );
      expect(
        isPathWithinDirectory('/tmp/cache/', '/tmp/cache_evil/file.txt'),
        isFalse,
      );
      expect(
        isPathWithinDirectory(
          '/data/user/0/com.hanassik.hanassik/cache/file_picker',
          '/data/user/0/com.hanassik.hanassik/cache/file_picker_evil/pwn.txt',
        ),
        isFalse,
      );
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/../cache_evil/file'),
        isFalse,
      );
      expect(
        isPathWithinDirectory(
          '/tmp/cache',
          '/tmp/cache/sub/../../cache_evil/file',
        ),
        isFalse,
      );
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/../../../etc/passwd'),
        isFalse,
      );
      expect(
        isPathWithinDirectory(r'C:\tmp\cache', r'C:\tmp\cache_evil\file.txt'),
        isFalse,
      );
      expect(
        isPathWithinDirectory(r'C:\tmp\cache', r'D:\tmp\cache\file.txt'),
        isFalse,
      );
    });

    test('rejects equal root by default and invalid or relative paths', () {
      expect(isPathWithinDirectory('/tmp/cache', '/tmp/cache'), isFalse);
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache', allowEqual: true),
        isTrue,
      );
      expect(isPathWithinDirectory('/tmp/cache', 'cache/file.txt'), isFalse);
      expect(
        isPathWithinDirectory('tmp/cache', '/tmp/cache/file.txt'),
        isFalse,
      );
      expect(isPathWithinDirectory('', '/tmp/cache/file.txt'), isFalse);
      expect(isPathWithinDirectory('/tmp/cache', ''), isFalse);
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/bad\u0000.txt'),
        isFalse,
      );
      expect(
        isPathWithinDirectory('/tmp/cache', '//tmp/cache/file.txt'),
        isFalse,
      );
    });

    test('allows canonical paths strictly inside root directory', () {
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/file.txt'),
        isTrue,
      );
      expect(
        isPathWithinDirectory('/tmp/cache/', '/tmp/cache/12345/photo.png'),
        isTrue,
      );
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/sub/../ok.txt'),
        isTrue,
      );
      expect(
        isPathWithinDirectory('/tmp/cache', '/tmp/cache/./nested/a.pdf'),
        isTrue,
      );
      expect(
        isPathWithinDirectory(r'C:\tmp\cache', r'c:\tmp\cache\sub\file.txt'),
        isTrue,
      );
    });
  });

  group('filesystem boundary and temp cleanup', () {
    late Directory tempBase;
    late Directory pickerDir;
    late Directory siblingDir;

    setUp(() {
      tempBase = Directory.systemTemp.createTempSync('hanassik_guard_test_');
      pickerDir = Directory('${tempBase.path}/file_picker')..createSync();
      siblingDir = Directory('${tempBase.path}/file_picker_evil')..createSync();
    });

    tearDown(() {
      if (tempBase.existsSync()) {
        tempBase.deleteSync(recursive: true);
      }
    });

    test('enforces directory boundary on real paths and traversal', () {
      final subDir = Directory('${pickerDir.path}/1001')..createSync();
      final insideFile = File('${subDir.path}/ok.txt')..writeAsStringSync('ok');
      final siblingFile = File('${siblingDir.path}/evil.txt')
        ..writeAsStringSync('evil');

      expect(
        isFilePathWithinDirectory(pickerDir.path, insideFile.path),
        isTrue,
      );
      expect(
        isFilePathWithinDirectory(pickerDir.path, siblingFile.path),
        isFalse,
      );
      expect(
        isFilePathWithinDirectory(
          pickerDir.path,
          '${subDir.path}/../../file_picker_evil/evil.txt',
        ),
        isFalse,
      );
    });

    test('rejects symlinks escaping to sibling directory', () {
      final siblingFile = File('${siblingDir.path}/secret.txt')
        ..writeAsStringSync('secret');
      final escapeLink = Link('${pickerDir.path}/escape.txt');
      final danglingLink = Link('${pickerDir.path}/dangling.txt');
      try {
        escapeLink.createSync(siblingFile.path);
        danglingLink.createSync('${siblingDir.path}/missing.txt');
      } on FileSystemException {
        return;
      }

      expect(
        isFilePathWithinDirectory(pickerDir.path, escapeLink.path),
        isFalse,
      );
      expect(
        isFilePathWithinDirectory(pickerDir.path, danglingLink.path),
        isFalse,
      );
      expect(
        deleteTemporaryFileWithinRoot(pickerDir.path, escapeLink.path),
        isFalse,
      );
      expect(siblingFile.existsSync(), isTrue);
    });

    test('deletes only files inside root and prunes empty temp subdirectory',
        () {
      final subDir = Directory('${pickerDir.path}/1002')..createSync();
      final insideFile = File('${subDir.path}/temp.bin')
        ..writeAsBytesSync([1, 2, 3]);
      final siblingFile = File('${siblingDir.path}/keep.bin')
        ..writeAsBytesSync([4, 5, 6]);

      expect(
        deleteTemporaryFileWithinRoot(pickerDir.path, siblingFile.path),
        isFalse,
      );
      expect(siblingFile.existsSync(), isTrue);

      expect(
        deleteTemporaryFileWithinRoot(
          pickerDir.path,
          insideFile.path,
          pruneEmptyParentWithinRoot: pickerDir.path,
        ),
        isTrue,
      );
      expect(insideFile.existsSync(), isFalse);
      expect(subDir.existsSync(), isFalse);
      expect(pickerDir.existsSync(), isTrue);
      expect(siblingFile.existsSync(), isTrue);
    });

    test('clears nested picker cache without touching sibling directory', () {
      final nestedDir = Directory('${pickerDir.path}/a/b')
        ..createSync(recursive: true);
      final nestedFile = File('${nestedDir.path}/cached.dat')
        ..writeAsBytesSync([1, 2]);
      final siblingFile = File('${siblingDir.path}/safe.dat')
        ..writeAsBytesSync([3, 4]);

      final deleted = clearTemporaryDirectoryWithinRoot(pickerDir.path);

      expect(deleted, greaterThanOrEqualTo(3));
      expect(nestedFile.existsSync(), isFalse);
      expect(pickerDir.existsSync(), isTrue);
      expect(pickerDir.listSync(), isEmpty);
      expect(siblingFile.existsSync(), isTrue);
    });

    test('rejects symlink or junction traversal with .. segments', () {
      final evilSub = Directory('${siblingDir.path}/sub')..createSync();
      File('${siblingDir.path}/secret.txt').writeAsStringSync('secret');
      final insideVictim = File('${pickerDir.path}/victim.txt')
        ..writeAsStringSync('keep');
      final linkPath = '${pickerDir.path}/sublink';
      if (!_createDirectoryLink(linkPath, evilSub.path)) {
        return;
      }

      try {
        expect(
          isFilePathWithinDirectory(
            pickerDir.path,
            '$linkPath/../secret.txt',
          ),
          isFalse,
        );
        expect(
          deleteTemporaryFileWithinRoot(
            pickerDir.path,
            '$linkPath/../victim.txt',
          ),
          isFalse,
        );
        expect(insideVictim.existsSync(), isTrue);
      } finally {
        _removeDirectoryLink(linkPath);
      }
    });

    test('refuses to clear contents when root path itself is a link', () {
      final preciousFile = File('${siblingDir.path}/precious.txt')
        ..writeAsStringSync('keep');
      final linkedRoot = '${tempBase.path}/linked_picker';
      if (!_createDirectoryLink(linkedRoot, siblingDir.path)) {
        return;
      }

      try {
        expect(clearTemporaryDirectoryWithinRoot(linkedRoot), 0);
        expect(clearTemporaryDirectoryWithinRoot('$linkedRoot/'), 0);
        expect(preciousFile.existsSync(), isTrue);
      } finally {
        _removeDirectoryLink(linkedRoot);
      }
    });

    test('resolves non-existent paths under filesystem root cleanly', () {
      const missingRoot = '/hanassik_missing_root_boundary_test';
      expect(
        isFilePathWithinDirectory(missingRoot, '$missingRoot/file.txt'),
        isTrue,
      );
      expect(
        isFilePathWithinDirectory(missingRoot, '${missingRoot}_evil/file.txt'),
        isFalse,
      );
    });
  });

  group('sanitizeAttachmentFileName', () {
    test('strips traversal segments and control characters', () {
      expect(
        sanitizeAttachmentFileName('../../file_picker_evil/photo.jpg'),
        'photo.jpg',
      );
      expect(
        sanitizeAttachmentFileName(r'..\..\evil\doc.pdf'),
        'doc.pdf',
      );
      expect(
        sanitizeAttachmentFileName('  현장 사진.png  '),
        '현장 사진.png',
      );
      expect(
        sanitizeAttachmentFileName('a\u0000b\nc.txt'),
        'abc.txt',
      );
      expect(sanitizeAttachmentFileName('..'), isNull);
      expect(sanitizeAttachmentFileName('.'), isNull);
      expect(sanitizeAttachmentFileName('///'), isNull);
      expect(sanitizeAttachmentFileName('   '), isNull);
      expect(sanitizeAttachmentFileName('abcdef', maxLength: 4), 'abcd');
    });

    test('handles UTF-16 surrogates, dot truncation, and non-positive limits',
        () {
      expect(sanitizeAttachmentFileName('abc.txt', maxLength: 0), isNull);
      expect(sanitizeAttachmentFileName('abc.txt', maxLength: -3), isNull);

      final emojiBoundary = sanitizeAttachmentFileName(
        '${'a' * 119}😀.png',
        maxLength: 120,
      );
      expect(emojiBoundary, 'a' * 119);
      expect(sanitizeAttachmentFileName('😀', maxLength: 1), isNull);

      expect(
        sanitizeAttachmentFileName('${'a' * 119} x.png', maxLength: 120),
        'a' * 119,
      );
      expect(
        sanitizeAttachmentFileName('..${' ' * 118}x.txt', maxLength: 120),
        isNull,
      );
      expect(
        sanitizeAttachmentFileName('.${' ' * 119}x.txt', maxLength: 120),
        isNull,
      );
    });
  });

  group('readBoundedStream', () {
    test('reads up to maxBytes and cancels immediately on overflow', () async {
      final exact = await readBoundedStream(
        Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
        maxBytes: 4,
      );
      expect(exact, [1, 2, 3, 4]);

      var chunksProduced = 0;
      final controller = StreamController<List<int>>();
      final oversizedFuture = readBoundedStream(controller.stream, maxBytes: 4);
      controller.add([1, 2, 3]);
      chunksProduced++;
      controller.add([4, 5]);
      chunksProduced++;

      final result = await oversizedFuture;
      expect(result, isNull);
      expect(chunksProduced, 2);
      expect(controller.hasListener, isFalse);
      await controller.close();
    });

    test('rejects empty streams and non-positive limits', () async {
      expect(
        await readBoundedStream(const Stream<List<int>>.empty(), maxBytes: 10),
        isNull,
      );
      expect(
        await readBoundedStream(Stream.value([1]), maxBytes: 0),
        isNull,
      );
    });
  });
}

bool _createDirectoryLink(String linkPath, String targetPath) {
  if (Platform.isWindows) {
    final result = Process.runSync(
      'cmd',
      [
        '/c',
        'mklink',
        '/J',
        linkPath.replaceAll('/', '\\'),
        targetPath.replaceAll('/', '\\'),
      ],
    );
    return result.exitCode == 0;
  }
  try {
    Link(linkPath).createSync(targetPath);
    return true;
  } on FileSystemException {
    return false;
  }
}

void _removeDirectoryLink(String linkPath) {
  if (Platform.isWindows) {
    Process.runSync(
      'cmd',
      ['/c', 'rmdir', linkPath.replaceAll('/', '\\')],
    );
    return;
  }
  try {
    Link(linkPath).deleteSync();
  } on FileSystemException {
    // Ignore if already removed.
  }
}
