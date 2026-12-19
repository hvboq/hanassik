import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanassik/attachment_guard.dart';
import 'package:hanassik/hanassik_store.dart';
import 'package:hanassik/home_screen.dart';
import 'package:hanassik/main.dart';
import 'package:hanassik/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControlledSharedPreferences extends Fake implements SharedPreferences {
  final Map<String, Object> _data = {};
  bool failWrites = false;
  Completer<bool>? writeCompleter;

  @override
  bool containsKey(String key) => _data.containsKey(key);

  @override
  Object? get(String key) => _data[key];

  @override
  bool? getBool(String key) => _data[key] as bool?;

  @override
  String? getString(String key) => _data[key] as String?;

  @override
  Future<bool> setBool(String key, bool value) async {
    if (failWrites) {
      return false;
    }
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    if (writeCompleter != null) {
      final result = await writeCompleter!.future;
      if (!result) {
        return false;
      }
      _data[key] = value;
      return true;
    }
    if (failWrites) {
      return false;
    }
    _data[key] = value;
    return true;
  }
}

const _oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile({
    required this.name,
    String? path,
    Uri? customUri,
    int? syncLength,
    Future<int?> Function()? asyncLength,
    Stream<Uint8List> Function()? streamBuilder,
  })  : _path = path,
        _customUri = customUri,
        _syncLength = syncLength,
        _asyncLength = asyncLength,
        _streamBuilder = streamBuilder;

  @override
  final String name;

  final String? _path;
  final Uri? _customUri;
  final int? _syncLength;
  final Future<int?> Function()? _asyncLength;
  final Stream<Uint8List> Function()? _streamBuilder;

  bool readAsByteStreamCalled = false;
  bool readAsBytesCalled = false;

  @override
  Uri get uri =>
      _customUri ?? (_path != null ? Uri.file(_path) : Uri.file(name));

  @override
  String? get path => _customUri != null ? super.path : _path;

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => _syncLength;

  @override
  Future<int?> length() =>
      _asyncLength != null ? _asyncLength() : Future.value(_syncLength);

  @override
  Future<Uint8List> readAsBytes() {
    readAsBytesCalled = true;
    throw UnsupportedError('readAsBytes should not be called');
  }

  @override
  Stream<Uint8List> readAsByteStream() {
    readAsByteStreamCalled = true;
    return _streamBuilder?.call() ?? const Stream.empty();
  }
}

class TestFilePicker extends FilePickerPlatform {
  TestFilePicker([
    this.files,
    this.pickFilesError,
    this.clearTemporaryFilesError,
    this.returnEmpty = false,
    this.onPick,
  ]);

  final List<PlatformFile>? files;
  final Object? pickFilesError;
  final Object? clearTemporaryFilesError;
  final bool returnEmpty;
  final Future<List<PlatformFile>> Function()? onPick;
  int clearTemporaryFilesCount = 0;
  int pickFilesCallCount = 0;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickFilesCallCount++;
    if (onPick != null) {
      return onPick!();
    }
    if (pickFilesError != null) {
      throw pickFilesError!;
    }
    if (returnEmpty) {
      return const [];
    }
    return files ??
        [
          _FakePlatformFile(
            name: 'sample.txt',
            syncLength: 3,
            streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
          ),
        ];
  }

  @override
  Future<void> clearTemporaryFiles() async {
    clearTemporaryFilesCount++;
    if (clearTemporaryFilesError != null) {
      throw clearTemporaryFilesError!;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('adds a selected attachment using a stream', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = FilePickerPlatform.instance;
    final sampleFile = _FakePlatformFile(
      name: 'sample.txt',
      syncLength: 3,
      streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
    );
    final picker = TestFilePicker([sampleFile]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(sampleFile.readAsByteStreamCalled, isTrue);
    expect(sampleFile.readAsBytesCalled, isFalse);
    expect(picker.pickFilesCallCount, 1);
    expect(picker.clearTemporaryFilesCount, 1);
    expect(find.text('sample.txt'), findsOneWidget);
  });

  testWidgets(
      'clears temporary picker files on picker error, ignores cleanup errors, and cleans up on attachment removal',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = previous);

    final failingPicker = TestFilePicker(
      null,
      StateError('picker failed'),
    );
    FilePickerPlatform.instance = failingPicker;

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(failingPicker.clearTemporaryFilesCount, 1);
    expect(find.text('첨부파일을 선택하지 못했습니다.'), findsOneWidget);

    final cleanupFailurePicker = TestFilePicker(
      null,
      null,
      StateError('clear failed'),
    );
    FilePickerPlatform.instance = cleanupFailurePicker;

    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(cleanupFailurePicker.clearTemporaryFilesCount, 1);
    expect(find.text('sample.txt'), findsOneWidget);

    final removalPicker = TestFilePicker();
    FilePickerPlatform.instance = removalPicker;

    await tester.tap(find.byTooltip('첨부파일 삭제'));
    await tester.pumpAndSettle();

    expect(removalPicker.clearTemporaryFilesCount, 1);
    expect(find.text('sample.txt'), findsNothing);
  });

  testWidgets('clears temporary files on cancelled and failing picks',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = FilePickerPlatform.instance;
    final cancelledPicker = TestFilePicker(null, null, null, true);
    FilePickerPlatform.instance = cancelledPicker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(const HanassikApp());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '템플릿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이 템플릿으로 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('시작'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('첨부'));
      await tester.tap(find.text('첨부'));
      await tester.pumpAndSettle();

      expect(cancelledPicker.clearTemporaryFilesCount, 1);

      final failingPicker = TestFilePicker(
        null,
        StateError('picker failed'),
      );
      FilePickerPlatform.instance = failingPicker;
      await tester.tap(find.text('첨부'));
      await tester.pumpAndSettle();

      expect(failingPicker.clearTemporaryFilesCount, 1);
      expect(find.text('첨부파일을 선택하지 못했습니다.'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'rejects oversized streams, image dimension bombs, and spoofed image extensions',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var oversizedChunksRead = 0;
    var excessStreamRead = false;
    Stream<Uint8List> oversizedStream() async* {
      final chunk = Uint8List.fromList(List<int>.filled(512 * 1024, 65));
      for (var i = 0; i < 10; i++) {
        oversizedChunksRead++;
        yield chunk;
      }
    }

    Stream<Uint8List> excessStream() async* {
      excessStreamRead = true;
      yield Uint8List.fromList([1, 2, 3]);
    }

    final bombPng = BytesBuilder()
      ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      ..add([0, 0, 0, 13])
      ..add(ascii.encode('IHDR'))
      ..add((ByteData(13)
            ..setUint32(0, 5000, Endian.big)
            ..setUint32(4, 5000, Endian.big))
          .buffer
          .asUint8List())
      ..add([0, 0, 0, 0]);
    final bombPngBytes = bombPng.takeBytes();

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      _FakePlatformFile(
        name: 'oversized.bin',
        syncLength:
            100, // Deliberately understated metadata to exercise stream cap
        streamBuilder: oversizedStream,
      ),
      _FakePlatformFile(
        name: 'bomb.png',
        syncLength: bombPngBytes.length,
        streamBuilder: () => Stream.value(bombPngBytes),
      ),
      _FakePlatformFile(
        name: 'fake.png',
        syncLength: 5,
        streamBuilder: () =>
            Stream.value(Uint8List.fromList(utf8.encode('hello'))),
      ),
      _FakePlatformFile(
        name: 'ok1.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
      ),
      _FakePlatformFile(
        name: 'ok2.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([4, 5, 6])),
      ),
      _FakePlatformFile(
        name: 'ok3.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([7, 8, 9])),
      ),
      _FakePlatformFile(
        name: 'ok4.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([10, 11, 12])),
      ),
      _FakePlatformFile(
        name: 'sixth-excess.txt',
        syncLength: 3,
        streamBuilder: excessStream,
      ),
    ]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    // Stream stopped once > 2 MiB (5 chunks of 512 KiB = 2.5 MiB), not all 10.
    expect(oversizedChunksRead, lessThanOrEqualTo(5));
    // Excess file beyond maxAttachmentsPerRun (5) accepted slots was never streamed.
    expect(excessStreamRead, isFalse);
    // Oversized stream and PNG dimension bomb were rejected before persistence.
    expect(find.text('oversized.bin'), findsNothing);
    expect(find.text('bomb.png'), findsNothing);
    expect(find.text('sixth-excess.txt'), findsNothing);
    // Spoofed fake.png is kept only as a non-image file tile (never decoded).
    expect(find.text('fake.png'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsNothing);
    expect(
      find.byIcon(Icons.insert_drive_file_outlined),
      findsNWidgets(5),
    );
    expect(picker.clearTemporaryFilesCount, 1);
    expect(HanassikStore.maxAttachmentsPerRun, 5);
  });

  testWidgets(
      'image attachments show a bounded still preview and can be removed',
      (tester) async {
    var removed = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AttachmentTile(
          attachment: WorkAttachment(
            id: 'image',
            name: 'photo.png',
            mimeType: 'image/png',
            dataBase64: _oneByOnePngBase64,
          ),
          onRemove: () async => removed = true,
        ),
      ),
    ));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('photo.png'), findsOneWidget);
    await tester.tap(find.byTooltip('첨부파일 삭제'));
    expect(removed, isTrue);
  });

  testWidgets('large panorama remains removable without a preview',
      (tester) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.green, BlendMode.src);
    final source =
        await tester.runAsync(() => recorder.endRecording().toImage(4097, 1));
    final bytes = await tester
        .runAsync(() => source!.toByteData(format: ui.ImageByteFormat.png));
    source!.dispose();
    var removed = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AttachmentTile(
          attachment: WorkAttachment(
            id: 'panorama',
            name: 'panorama.png',
            mimeType: 'image/png',
            dataBase64: base64Encode(bytes!.buffer.asUint8List()),
          ),
          onRemove: () async => removed = true,
        ),
      ),
    ));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    await tester.tap(find.byTooltip('첨부파일 삭제'));
    expect(removed, isTrue);
  });

  testWidgets(
      'rejects sibling-prefix escape paths, oversized files, and cleans picker cache only',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tempCache = Directory.systemTemp.createTempSync('hanassik_cache_');
    final pickerDir = Directory('${tempCache.path}/file_picker/1234')
      ..createSync(recursive: true);
    final siblingDir = Directory('${tempCache.path}/file_picker_evil')
      ..createSync(recursive: true);
    final validFile = File('${pickerDir.path}/ok.png')
      ..writeAsBytesSync(base64Decode(_oneByOnePngBase64));
    final escapedFile = File('${siblingDir.path}/evil.txt')
      ..writeAsStringSync('escaped');
    final oversizedFile = File('${pickerDir.path}/huge.bin')
      ..writeAsBytesSync([1, 2, 3]);
    addTearDown(() {
      if (tempCache.existsSync()) {
        tempCache.deleteSync(recursive: true);
      }
    });

    var escapedStreamOpened = false;
    var oversizedStreamOpened = false;
    var nativeClearCount = 0;

    PickerCacheBridge.appCacheDirOverride = () async => tempCache.path;
    PickerCacheBridge.pickerCacheDirOverride =
        () async => '${tempCache.path}/file_picker';
    PickerCacheBridge.clearPickerCacheOverride = () async {
      nativeClearCount++;
      clearTemporaryDirectoryWithinRoot('${tempCache.path}/file_picker');
      return true;
    };
    addTearDown(() {
      PickerCacheBridge.appCacheDirOverride = null;
      PickerCacheBridge.pickerCacheDirOverride = null;
      PickerCacheBridge.clearPickerCacheOverride = null;
    });

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      _FakePlatformFile(
        name: '../../file_picker_evil/evil.txt',
        path: escapedFile.path,
        syncLength: 7,
        streamBuilder: () => Stream<Uint8List>.multi((controller) {
          escapedStreamOpened = true;
          controller.add(Uint8List.fromList([1, 2, 3]));
          controller.close();
        }),
      ),
      _FakePlatformFile(
        name: 'huge.bin',
        path: oversizedFile.path,
        syncLength: HanassikStore.maxAttachmentBytes + 1,
        streamBuilder: () => Stream<Uint8List>.multi((controller) {
          oversizedStreamOpened = true;
          controller.add(Uint8List.fromList([1]));
          controller.close();
        }),
      ),
      _FakePlatformFile(
        name: 'ok.png',
        path: validFile.path,
        syncLength: validFile.lengthSync(),
        streamBuilder: () => Stream.value(base64Decode(_oneByOnePngBase64)),
      ),
    ]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(const HanassikApp());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '템플릿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이 템플릿으로 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('시작'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('첨부'));
      await tester.tap(find.text('첨부'));
      await tester.pumpAndSettle();
      for (var attempt = 0;
          attempt < 20 && find.byType(RawImage).evaluate().isEmpty;
          attempt++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pump();
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(escapedStreamOpened, isFalse);
    expect(oversizedStreamOpened, isFalse);
    expect(picker.clearTemporaryFilesCount, 1);
    expect(nativeClearCount, 1);
    expect(validFile.existsSync(), isFalse);
    expect(oversizedFile.existsSync(), isFalse);
    // Out-of-boundary sibling cache files outside file_picker must remain untouched.
    expect(escapedFile.existsSync(), isTrue);
    expect(find.text('ok.png'), findsOneWidget);
    expect(find.text('evil.txt'), findsNothing);
    expect(find.text('huge.bin'), findsNothing);
    expect(find.text('첨부파일 1개를 추가하고 2개는 제외했습니다.'), findsOneWidget);
    final preview = tester.widget<RawImage>(find.byType(RawImage));
    expect(preview.image, isNotNull);
    expect(
      preview.image!.width,
      lessThanOrEqualTo(HanassikStore.maxPreviewWidth),
    );
    expect(
      preview.image!.height,
      lessThanOrEqualTo(HanassikStore.maxPreviewHeight),
    );
  });

  testWidgets('starts a checklist run from a saved template', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    expect(find.text('진행 중인 업무가 없습니다'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.text('신규 고객 온보딩'), findsOneWidget);

    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    expect(find.text('진행 업무 시작'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '업무 제목'), findsOneWidget);

    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    expect(find.text('"신규 고객 온보딩" 업무를 시작했습니다.'), findsOneWidget);
    expect(find.text('현재 진행 상황'), findsOneWidget);
    expect(find.text('템플릿: 신규 고객 온보딩'), findsOneWidget);
    expect(find.text('남은 항목 5개'), findsOneWidget);
    expect(find.text('다음 할 일'), findsOneWidget);
    expect(find.text('진행 중 1개'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data?.endsWith(' 시작') ?? false),
      ),
      findsOneWidget,
    );
    expect(find.byType(CheckboxListTile), findsNWidgets(5));

    await tester.tap(find.text('다음 항목 완료'));
    await tester.pumpAndSettle();

    expect(find.text('1/5 완료'), findsOneWidget);
    expect(find.text('남은 항목 4개'), findsOneWidget);
  });

  testWidgets('clears completed runs after confirmation', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    for (var index = 0; index < 5; index++) {
      await tester.tap(find.text('다음 항목 완료'));
      await tester.pumpAndSettle();
    }

    expect(find.text('완료된 업무 1개'), findsOneWidget);
    expect(find.textContaining('종료'), findsOneWidget);

    await tester.tap(find.text('완료 기록 정리'));
    await tester.pumpAndSettle();

    expect(find.text('완료된 업무 삭제'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    expect(find.text('완료된 업무 1개'), findsOneWidget);

    await tester.tap(find.text('완료 기록 정리'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();

    expect(find.text('완료된 업무 1개'), findsNothing);
    expect(find.text('진행 중인 업무가 없습니다'), findsOneWidget);
    expect(find.text('완료된 업무 1개를 삭제했습니다.'), findsOneWidget);
  });

  testWidgets('shows a recovery notice for corrupted local data',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      'hanassik.templates': 'not-json',
    });

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    expect(find.text('일부 저장 데이터가 손상되어 사용할 수 있는 항목만 복구했습니다.'), findsOneWidget);

    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();

    expect(find.text('일부 저장 데이터가 손상되어 사용할 수 있는 항목만 복구했습니다.'), findsNothing);
  });

  testWidgets('starts a run with a custom title and note', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '업무 제목'),
      '김하나 고객 온보딩',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '메모'),
      '계약서 확인 후 담당자에게 공유',
    );
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    expect(find.text('"김하나 고객 온보딩" 업무를 시작했습니다.'), findsOneWidget);
    expect(find.text('김하나 고객 온보딩'), findsOneWidget);
    expect(find.text('템플릿: 신규 고객 온보딩'), findsOneWidget);
    expect(find.text('계약서 확인 후 담당자에게 공유'), findsOneWidget);
  });

  testWidgets('edits an active run title and note', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('업무 정보 수정'));
    await tester.pumpAndSettle();

    expect(find.text('진행 업무 수정'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '업무 제목'),
      '김하나 고객 재방문',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '메모'),
      '오전 방문 후 사진 첨부 예정',
    );
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect(find.text('"김하나 고객 재방문" 업무 정보를 수정했습니다.'), findsOneWidget);
    expect(find.text('김하나 고객 재방문'), findsOneWidget);
    expect(find.text('오전 방문 후 사진 첨부 예정'), findsOneWidget);
    expect(find.text('진행 업무 수정'), findsNothing);
  });

  testWidgets('creates a custom template', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, '템플릿 이름'), '월말 정산');
    await tester.enterText(
        find.widgetWithText(TextFormField, '체크 항목 1'), '자료 수집');
    await tester.enterText(
        find.widgetWithText(TextFormField, '체크 항목 2'), '금액 대조');
    await tester.enterText(
        find.widgetWithText(TextFormField, '체크 항목 3'), '보고서 공유');

    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.text('월말 정산'), findsOneWidget);
    expect(find.text('1. 자료 수집'), findsOneWidget);
    expect(find.text('2. 금액 대조'), findsOneWidget);
    expect(find.text('3. 보고서 공유'), findsOneWidget);
  });

  testWidgets('keeps the template sheet below the top safe area',
      (tester) async {
    const topSafeArea = 44.0;
    final topSafeAreaInPhysicalPixels =
        topSafeArea * tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(top: topSafeAreaInPhysicalPixels);
    tester.view.viewPadding = FakeViewPadding(top: topSafeAreaInPhysicalPixels);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    final sheetTop = tester.getTopLeft(find.text('업무 템플릿 만들기')).dy;

    expect(sheetTop, greaterThanOrEqualTo(topSafeArea));
  });

  testWidgets('saves a template when any checklist item has text',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, '템플릿 이름'), '첫 칸 비움');
    await tester.enterText(
        find.widgetWithText(TextFormField, '체크 항목 2'), '두 번째 항목');

    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.text('첫 칸 비움'), findsOneWidget);
    expect(find.text('1. 두 번째 항목'), findsOneWidget);
    expect(find.text('최소 1개 항목이 필요합니다.'), findsNothing);
  });

  testWidgets('removes checklist item fields while creating a template',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, '체크 항목 3'), findsOneWidget);

    await tester.tap(find.byTooltip('항목 삭제').at(1));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, '체크 항목 1'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '체크 항목 2'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '체크 항목 3'), findsNothing);
  });

  testWidgets('edits an existing template', (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('수정'));
    await tester.pumpAndSettle();

    expect(find.text('업무 템플릿 수정'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '수정된 온보딩',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 1'),
      '수정된 첫 단계',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final updateButton = find.widgetWithText(FilledButton, '수정');
    await tester.ensureVisible(updateButton);
    await tester.pumpAndSettle();
    await tester.tap(updateButton);
    await tester.pumpAndSettle();

    expect(find.text('수정된 온보딩'), findsOneWidget);
    expect(find.text('1. 수정된 첫 단계'), findsOneWidget);
    expect(find.text('신규 고객 온보딩'), findsNothing);
  });

  testWidgets('requires confirmation before deleting a template',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    final templateDismissible = find.ancestor(
      of: find.text('신규 고객 온보딩'),
      matching: find.byType(Dismissible),
    );

    await tester.drag(templateDismissible, const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('템플릿 삭제'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    expect(find.text('신규 고객 온보딩'), findsOneWidget);

    await tester.drag(templateDismissible, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();

    expect(find.text('저장된 템플릿이 없습니다'), findsOneWidget);
  });

  testWidgets(
      'sanitizes picked attachment names, rejects pure traversal, and keeps SVG/HTML/fake PDF non-image',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var dotDotStreamRead = false;
    Stream<Uint8List> dotDotStream() async* {
      dotDotStreamRead = true;
      yield Uint8List.fromList([1, 2, 3]);
    }

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      _FakePlatformFile(
        name: '..',
        syncLength: 3,
        streamBuilder: dotDotStream,
      ),
      _FakePlatformFile(
        name: '../../etc/passwd',
        syncLength: 4,
        streamBuilder: () =>
            Stream.value(Uint8List.fromList(utf8.encode('test'))),
      ),
      _FakePlatformFile(
        name: 'vector\u202E.svg',
        syncLength: 26,
        streamBuilder: () => Stream.value(
          Uint8List.fromList(utf8.encode('<svg onload=alert(1)></svg>')),
        ),
      ),
      _FakePlatformFile(
        name: 'fake.pdf',
        syncLength: 20,
        streamBuilder: () => Stream.value(
          Uint8List.fromList(utf8.encode('<html>not-pdf</html>')),
        ),
      ),
      _FakePlatformFile(
        name: 'real.pdf',
        syncLength: 9,
        streamBuilder: () => Stream.value(
          Uint8List.fromList(utf8.encode('%PDF-1.7\n')),
        ),
      ),
    ]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(dotDotStreamRead, isFalse);
    expect(find.text('..'), findsNothing);
    expect(find.text('../../etc/passwd'), findsNothing);
    expect(find.text('passwd'), findsOneWidget);
    expect(find.text('vector.svg'), findsOneWidget);
    expect(find.text('fake.pdf'), findsOneWidget);
    expect(find.text('real.pdf'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsNothing);
    expect(
      find.byIcon(Icons.insert_drive_file_outlined),
      findsNWidgets(4),
    );

    final preferences = await SharedPreferences.getInstance();
    final savedRuns =
        jsonDecode(preferences.getString('hanassik.runs')!) as List;
    final savedAttachments =
        (savedRuns.single as Map<String, dynamic>)['attachments'] as List;
    final mimeByName = {
      for (final item in savedAttachments.cast<Map<String, dynamic>>())
        item['name'] as String: item['mimeType'],
    };
    expect(mimeByName['passwd'], isNull);
    expect(mimeByName['vector.svg'], isNull);
    expect(mimeByName['fake.pdf'], isNull);
    expect(mimeByName['real.pdf'], 'application/pdf');
  });

  testWidgets(
      'rejects animated pixel-flood GIF in picker and safely handles non-canonical base64 preview',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 4000x4000 x 2 frames = 32M cumulative pixels (> 16M single-image cap)
    final floodGif = BytesBuilder()..add(ascii.encode('GIF89a'));
    final lsd = ByteData(7)
      ..setUint16(0, 4000, Endian.little)
      ..setUint16(2, 4000, Endian.little);
    floodGif.add(lsd.buffer.asUint8List());
    for (var i = 0; i < 2; i++) {
      final desc = ByteData(10)
        ..setUint8(0, 0x2C)
        ..setUint16(5, 4000, Endian.little)
        ..setUint16(7, 4000, Endian.little);
      floodGif
        ..add(desc.buffer.asUint8List())
        ..add(const [2, 2, 0x4C, 0x01, 0]);
    }
    floodGif.addByte(0x3B);
    final floodGifBytes = floodGif.takeBytes();

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      _FakePlatformFile(
        name: 'flood.gif',
        syncLength: floodGifBytes.length,
        streamBuilder: () => Stream.value(floodGifBytes),
      ),
      _FakePlatformFile(
        name: 'ok.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
      ),
    ]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(find.text('flood.gif'), findsNothing);
    expect(find.text('ok.txt'), findsOneWidget);
    expect(picker.clearTemporaryFilesCount, 1);

    var removed = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AttachmentTile(
          attachment: WorkAttachment(
            id: 'bad-preview',
            name: 'malformed.png',
            mimeType: 'image/png',
            dataBase64: 'AB==',
          ),
          onRemove: () async => removed = true,
        ),
      ),
    ));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(find.byType(RawImage), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    await tester.tap(find.byTooltip('첨부파일 삭제'));
    expect(removed, isTrue);
  });

  testWidgets(
      'rejects control-only template input and sanitizes run title feedback',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '\u202E\x00',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 1'),
      '\u202E',
    );
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect(find.text('업무 템플릿 만들기'), findsOneWidget);
    expect(find.text('템플릿 이름을 입력하세요.'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '정상 템플릿',
    );
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    expect(find.text('업무 템플릿 만들기'), findsOneWidget);
    expect(find.text('최소 1개 항목이 필요합니다.'), findsOneWidget);

    Navigator.of(tester.element(find.text('업무 템플릿 만들기'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '업무 제목'),
      '업무\u202E제목',
    );
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    expect(find.text('"업무제목" 업무를 시작했습니다.'), findsOneWidget);
  });

  testWidgets(
      'reopening app with a note-free run does not show recovery banner',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(HanassikApp(key: UniqueKey()));
    await tester.pumpAndSettle();

    expect(find.text('신규 고객 온보딩'), findsOneWidget);
    expect(find.text('일부 저장 데이터가 손상되어 사용할 수 있는 항목만 복구했습니다.'), findsNothing);
  });

  testWidgets(
      'keeps template and run cards intact when swipe deletion fails or is delayed',
      (tester) async {
    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.addTemplate('삭제 테스트 템플릿', ['단계 1']);
    await store.startRun(
      WorkTemplate(id: 't1', title: '삭제 테스트 업무', steps: ['단계 1']),
    );
    prefs.failWrites = true;

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final runDismissible = find.ancestor(
      of: find.text('삭제 테스트 업무'),
      matching: find.byType(Dismissible),
    );
    await tester.drag(runDismissible, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    store.notifyListeners();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('진행 업무를 삭제하지 못했습니다.'), findsOneWidget);
    expect(find.text('삭제 테스트 업무'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    final templateDismissible = find.ancestor(
      of: find.text('삭제 테스트 템플릿'),
      matching: find.byType(Dismissible),
    );
    await tester.drag(templateDismissible, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    store.notifyListeners();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('템플릿을 삭제하지 못했습니다.'), findsOneWidget);
    expect(find.text('삭제 테스트 템플릿'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, '진행 업무'));
    await tester.pumpAndSettle();

    prefs.failWrites = false;
    final pendingWrite = Completer<bool>();
    prefs.writeCompleter = pendingWrite;

    await tester.drag(runDismissible, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    store.notifyListeners();
    await tester.pump();

    expect(tester.takeException(), isNull);

    pendingWrite.complete(true);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('삭제 테스트 업무'), findsNothing);
  });

  testWidgets(
      'removing a focused step field during IME input does not dispose controller early',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextFormField, '체크 항목 2'));
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '가',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('항목 삭제').at(1));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.widgetWithText(TextFormField, '체크 항목 2'));
    await tester.pump();
    await tester.tap(find.byTooltip('항목 삭제').at(1));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(TextFormField, '체크 항목 2'), findsNothing);
  });

  testWidgets(
      'validates off-screen template title instead of silently discarding steps',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    final listFinder = find.byType(ReorderableListView);
    for (var i = 0; i < 12; i++) {
      await tester.drag(listFinder, const Offset(0, -300));
      await tester.pump();
      await tester.tap(find.text('항목 추가'));
      await tester.pump();
    }

    await tester.drag(listFinder, const Offset(0, -500));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 15'),
      '마지막 단계',
    );
    await tester.drag(listFinder, const Offset(0, -500));
    await tester.pump();

    expect(find.widgetWithText(TextFormField, '템플릿 이름'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    expect(find.text('업무 템플릿 만들기'), findsOneWidget);
    expect(find.text('템플릿 이름을 입력하세요.'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '긴 체크리스트',
    );
    for (var i = 0; i < 4; i++) {
      await tester.drag(listFinder, const Offset(0, -500));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.text('긴 체크리스트'), findsOneWidget);
    expect(find.text('1. 마지막 단계'), findsOneWidget);
  });

  testWidgets(
      'dismissing template or run sheets during async save does not pop home screen',
      (tester) async {
    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.addTemplate('기본 템플릿', ['단계 1']);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '지연 저장 템플릿',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 1'),
      '단계 1',
    );

    final templateWrite = Completer<bool>();
    prefs.writeCompleter = templateWrite;
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pump();

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump(const Duration(milliseconds: 50));
    templateWrite.complete(true);
    await tester.pumpAndSettle();

    expect(find.text('하나씩'), findsOneWidget);

    prefs.writeCompleter = null;
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작').first);
    await tester.pumpAndSettle();

    final runWrite = Completer<bool>();
    prefs.writeCompleter = runWrite;
    await tester.tap(find.text('시작'));
    await tester.pump();

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump(const Duration(milliseconds: 50));
    runWrite.complete(true);
    await tester.pumpAndSettle();

    expect(find.text('하나씩'), findsOneWidget);
  });

  testWidgets(
      'skips unreadable attachment stream without aborting remaining valid files',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.startRun(WorkTemplate(id: 't1', title: '첨부 업무', steps: ['1']));

    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = TestFilePicker([
      _FakePlatformFile(
        name: 'broken.txt',
        syncLength: 3,
        streamBuilder: () => Stream<Uint8List>.error(
          const FileSystemException('unreadable'),
        ),
      ),
      _FakePlatformFile(
        name: 'good.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
      ),
    ]);
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(find.text('good.txt'), findsOneWidget);
    expect(find.text('broken.txt'), findsNothing);
    expect(find.text('첨부파일 1개를 추가하고 1개는 제외했습니다.'), findsOneWidget);
  });

  testWidgets(
      'guards duplicate attach taps, reports save errors accurately, and ignores duplicate delete taps',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.startRun(WorkTemplate(id: 't1', title: '첨부 업무', steps: ['1']));

    final pickCompleter = Completer<List<PlatformFile>>();
    final picker = TestFilePicker(
      null,
      null,
      null,
      false,
      () => pickCompleter.future,
    );
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('첨부'));
    await tester.pump();
    await tester.tap(find.text('첨부'));
    await tester.pump();

    pickCompleter.complete(const []);
    await tester.pumpAndSettle();
    expect(picker.pickFilesCallCount, 1);

    prefs.failWrites = true;
    FilePickerPlatform.instance = TestFilePicker([
      _FakePlatformFile(
        name: 'ok.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
      ),
    ]);
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();
    expect(find.text('첨부파일을 저장하지 못했습니다.'), findsOneWidget);

    prefs.failWrites = false;
    await store.addAttachments(store.runs.single.id, [
      WorkAttachment(
        id: 'att-del',
        name: 'delete-me.txt',
        dataBase64: base64Encode([1, 2, 3]),
      ),
    ]);
    await tester.pumpAndSettle();

    final deleteWrite = Completer<bool>();
    prefs.writeCompleter = deleteWrite;
    await tester.tap(find.byTooltip('첨부파일 삭제'));
    await tester.pump();
    await tester.tap(find.byTooltip('첨부파일 삭제'));
    await tester.pump();

    deleteWrite.complete(true);
    await tester.pumpAndSettle();

    expect(find.text('delete-me.txt'), findsNothing);
    expect(find.text('첨부파일을 삭제하지 못했습니다.'), findsNothing);
  });

  testWidgets('renders empty state without layout overflow on short viewports',
      (tester) async {
    tester.view.physicalSize = const Size(640, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('진행 중인 업무가 없습니다'), findsOneWidget);
  });

  testWidgets(
      'fails closed on Android when pickerCacheDir is unavailable and rejects malformed file URIs',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('hanassik_failclosed_');
    final diskFile = File('${tempDir.path}/secret.txt')
      ..writeAsStringSync('secret');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    var diskStreamOpened = false;
    var malformedUriStreamOpened = false;

    PickerCacheBridge.pickerCacheDirOverride = () async => null;
    addTearDown(() {
      PickerCacheBridge.pickerCacheDirOverride = null;
    });

    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = TestFilePicker([
      _FakePlatformFile(
        name: 'secret.txt',
        path: diskFile.path,
        syncLength: 6,
        streamBuilder: () => Stream<Uint8List>.multi((controller) {
          diskStreamOpened = true;
          controller.add(Uint8List.fromList([1, 2, 3]));
          controller.close();
        }),
      ),
      _FakePlatformFile(
        name: 'host-uri.txt',
        customUri: Uri.parse('file://evil.example/share/secret.txt'),
        syncLength: 6,
        streamBuilder: () => Stream<Uint8List>.multi((controller) {
          malformedUriStreamOpened = true;
          controller.add(Uint8List.fromList([4, 5, 6]));
          controller.close();
        }),
      ),
      _FakePlatformFile(
        name: 'stream-only.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([7, 8, 9])),
      ),
    ]);
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(const HanassikApp());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '템플릿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이 템플릿으로 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('시작'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('첨부'));
      await tester.tap(find.text('첨부'));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(tester.takeException(), isNull);
    expect(diskStreamOpened, isFalse);
    expect(malformedUriStreamOpened, isFalse);
    expect(find.text('secret.txt'), findsNothing);
    expect(find.text('host-uri.txt'), findsNothing);
    expect(find.text('stream-only.txt'), findsOneWidget);
    expect(find.text('첨부파일 1개를 추가하고 2개는 제외했습니다.'), findsOneWidget);
  });

  testWidgets(
      'aborts attachment save cleanly and cleans temp files if run is deleted while picking',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempCache =
        Directory.systemTemp.createTempSync('hanassik_disappear_');
    final pickerDir = Directory('${tempCache.path}/file_picker/9001')
      ..createSync(recursive: true);
    final pickedFile = File('${pickerDir.path}/late.txt')
      ..writeAsStringSync('late');
    addTearDown(() {
      if (tempCache.existsSync()) {
        tempCache.deleteSync(recursive: true);
      }
    });

    var nativeClearCount = 0;
    PickerCacheBridge.appCacheDirOverride = () async => tempCache.path;
    PickerCacheBridge.pickerCacheDirOverride =
        () async => '${tempCache.path}/file_picker';
    PickerCacheBridge.clearPickerCacheOverride = () async {
      nativeClearCount++;
      clearTemporaryDirectoryWithinRoot('${tempCache.path}/file_picker');
      return true;
    };
    addTearDown(() {
      PickerCacheBridge.appCacheDirOverride = null;
      PickerCacheBridge.pickerCacheDirOverride = null;
      PickerCacheBridge.clearPickerCacheOverride = null;
    });

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.startRun(WorkTemplate(id: 't1', title: '남은 업무', steps: ['1']));
    await store.startRun(WorkTemplate(id: 't2', title: '삭제될 업무', steps: ['1']));
    final deletedRunId = store.runs.first.id;
    final remainingRunId = store.runs.last.id;

    final pickCompleter = Completer<List<PlatformFile>>();
    final lateFile = _FakePlatformFile(
      name: 'late.txt',
      path: pickedFile.path,
      syncLength: 4,
      streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3, 4])),
    );
    final picker = TestFilePicker(
      null,
      null,
      null,
      false,
      () => pickCompleter.future,
    );
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: store,
            builder: (context, _) => HanassikHome(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('첨부').first);
      await tester.tap(find.text('첨부').first);
      await tester.pump();

      await store.deleteRun(deletedRunId);
      await tester.pump();

      pickCompleter.complete([lateFile]);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      expect(lateFile.readAsByteStreamCalled, isFalse);
      expect(picker.clearTemporaryFilesCount, 1);
      expect(nativeClearCount, 1);
      expect(pickedFile.existsSync(), isFalse);
      expect(store.runs.map((run) => run.id).toList(), [remainingRunId]);
      expect(store.runs.single.attachments, isEmpty);
      expect(find.text('첨부파일을 저장하지 못했습니다.'), findsOneWidget);

      FilePickerPlatform.instance = TestFilePicker([
        _FakePlatformFile(
          name: 'after.txt',
          syncLength: 2,
          streamBuilder: () => Stream.value(Uint8List.fromList([7, 8])),
        ),
      ]);
      await tester.ensureVisible(find.text('첨부'));
      await tester.tap(find.text('첨부'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      expect(store.runs.single.attachments.single.name, 'after.txt');
      expect(find.text('after.txt'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('keeps the last template clear of the create button',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      'hanassik.templates': jsonEncode([
        {
          'id': 'tpl-1',
          'title': '오전 오픈 준비',
          'steps': ['불 켜기', '포스 점검', '재고 확인', '매장 정리'],
        },
        {
          'id': 'tpl-2',
          'title': '점심 피크 점검',
          'steps': ['테이블 정리', '재료 보충', '대기 안내', '음료 확인'],
        },
        {
          'id': 'tpl-3',
          'title': '마감 정산',
          'steps': ['매출 집계', '현금 시재 확인', '주방 마감', '보안 잠금'],
        },
      ]),
    });

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();

    final lastTemplateCard = find.ancestor(
      of: find.text('마감 정산'),
      matching: find.byType(Card),
    );
    final createFab = find.byType(FloatingActionButton);

    expect(
      tester.getBottomLeft(lastTemplateCard).dy,
      lessThan(tester.getTopLeft(createFab).dy),
    );

    await tester.tap(
      find.descendant(
        of: lastTemplateCard,
        matching: find.text('이 템플릿으로 시작'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('진행 업무 시작'), findsOneWidget);

    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    expect(find.text('"마감 정산" 업무를 시작했습니다.'), findsOneWidget);
  });

  testWidgets(
      'applies bottom safe area padding in RunsView and keeps EmptyState action clear of FAB on short viewports',
      (tester) async {
    const bottomInset = 48.0;
    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store
        .startRun(WorkTemplate(id: 't1', title: '하단 패딩 확인', steps: ['1']));

    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: bottomInset);
    tester.view.viewPadding = const FakeViewPadding(bottom: bottomInset);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final runsList = tester.widget<ListView>(find.byType(ListView));
    final resolvedPadding = runsList.padding!.resolve(TextDirection.ltr);
    expect(resolvedPadding.bottom, greaterThanOrEqualTo(64.0));

    // Short viewport empty state: action button clears FAB when scrolled to bottom.
    tester.view.physicalSize = const Size(640, 260);
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;

    final emptyStore = HanassikStore(_ControlledSharedPreferences());
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: emptyStore,
          builder: (context, _) => HanassikHome(store: emptyStore),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final actionButton = find.widgetWithText(FilledButton, '템플릿 보기');
    final fab = find.byType(FloatingActionButton);
    expect(
      tester.getBottomLeft(actionButton).dy,
      lessThan(tester.getTopLeft(fab).dy),
    );
  });

  testWidgets(
      'accepts valid file after skipped oversized file when only one attachment slot remains',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.startRun(WorkTemplate(id: 't1', title: '슬롯 확인', steps: ['1']));
    final runId = store.runs.single.id;
    await store.addAttachments(runId, [
      for (var i = 1; i <= 4; i++)
        WorkAttachment(
          id: 'existing-$i',
          name: 'existing-$i.txt',
          dataBase64: base64Encode([i]),
        ),
    ]);

    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = TestFilePicker([
      _FakePlatformFile(
        name: 'oversized.bin',
        syncLength: HanassikStore.maxAttachmentBytes + 1,
        streamBuilder: () => Stream.value(Uint8List.fromList([1])),
      ),
      _FakePlatformFile(
        name: 'valid.txt',
        syncLength: 3,
        streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
      ),
    ]);
    addTearDown(() => FilePickerPlatform.instance = previous);

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('첨부'));
    await tester.tap(find.text('첨부'));
    await tester.pumpAndSettle();

    expect(find.text('valid.txt'), findsOneWidget);
    expect(find.text('oversized.bin'), findsNothing);
    expect(find.text('첨부파일 1개를 추가하고 1개는 제외했습니다.'), findsOneWidget);
    expect(store.runs.single.attachments.length, 5);
  });

  test('isDecodedPreviewWithinBounds allows normal and rotated bounds only',
      () {
    expect(isDecodedPreviewWithinBounds(396, 258), isTrue);
    expect(isDecodedPreviewWithinBounds(344, 258), isTrue);
    expect(isDecodedPreviewWithinBounds(258, 344), isTrue);
    expect(isDecodedPreviewWithinBounds(258, 396), isTrue);

    expect(isDecodedPreviewWithinBounds(397, 258), isFalse);
    expect(isDecodedPreviewWithinBounds(300, 300), isFalse);
    expect(isDecodedPreviewWithinBounds(0, 100), isFalse);
    expect(isDecodedPreviewWithinBounds(258, 397), isFalse);
    expect(isDecodedPreviewWithinBounds(-1, 100), isFalse);
  });

  testWidgets(
      'supports accessible delete icon buttons on template and run cards with confirmation',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    // Start a run from the default template first.
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 템플릿으로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시작'));
    await tester.pumpAndSettle();

    // Run card delete icon: cancel keeps item, confirm deletes item.
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('진행 업무 삭제'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(find.text('신규 고객 온보딩'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    expect(find.text('진행 중인 업무가 없습니다'), findsOneWidget);

    // Template card delete icon: cancel keeps item, confirm deletes item.
    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('템플릿 삭제'), findsOneWidget);

    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(find.text('신규 고객 온보딩'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    expect(find.text('저장된 템플릿이 없습니다'), findsOneWidget);
  });

  testWidgets('LoadErrorState shows Android-friendly copy and retry action',
      (tester) async {
    var retried = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoadErrorState(onRetry: () => retried = true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('데이터를 불러오지 못했습니다'), findsOneWidget);
    expect(find.text('저장소를 확인한 뒤 다시 시도해주세요.'), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);

    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(retried, isTrue);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();
    expect(find.text('하나씩'), findsOneWidget);
  });

  testWidgets(
      'renders dark mode cleanly and styles template drag indicator with theme color',
      (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final scaffoldContext = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(scaffoldContext).brightness, Brightness.dark);

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    final dragIconFinder = find.byIcon(Icons.drag_indicator).first;
    final dragIcon = tester.widget<Icon>(dragIconFinder);
    final expectedColor =
        Theme.of(tester.element(dragIconFinder)).colorScheme.onSurfaceVariant;
    expect(dragIcon.color, expectedColor);
    expect(dragIcon.color, isNot(Colors.grey));
  });

  testWidgets(
      'reordering template steps preserves controller text via ObjectKey',
      (tester) async {
    await tester.pumpWidget(const HanassikApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('템플릿 만들기'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, '템플릿 이름'),
      '순서 변경 템플릿',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 1'),
      '첫 번째',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 2'),
      '두 번째',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '체크 항목 3'),
      '세 번째',
    );

    final firstHandle =
        tester.getCenter(find.byIcon(Icons.drag_indicator).at(0));
    final thirdHandle =
        tester.getCenter(find.byIcon(Icons.drag_indicator).at(2));
    final gesture = await tester.startGesture(firstHandle);
    await tester.pump(const Duration(milliseconds: 50));
    final targetY = thirdHandle.dy + 100;
    const steps = 5;
    for (var i = 1; i <= steps; i++) {
      final y = firstHandle.dy + (targetY - firstHandle.dy) * (i / steps);
      await gesture.moveTo(Offset(thirdHandle.dx, y));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();

    expect(find.text('순서 변경 템플릿'), findsOneWidget);
    expect(find.text('1. 두 번째'), findsOneWidget);
    expect(find.text('2. 세 번째'), findsOneWidget);
    expect(find.text('3. 첫 번째'), findsOneWidget);
  });

  testWidgets(
      'renders active runs, completed runs, and templates without overflow on 360x640 at 1.6x text scale',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.addTemplate('긴 이름의 반복 업무 템플릿 확인', ['첫 번째 체크 항목', '두 번째 체크 항목']);
    final template = store.templates.single;
    await store.startRun(template, title: '진행 중인 긴 업무 제목', note: '테스트 메모');
    await store.startRun(template, title: '완료된 긴 업무 제목');
    final completedRunId = store.runs.first.id;
    await store.toggleStep(completedRunId, 0, true);
    await store.toggleStep(completedRunId, 1, true);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2F6B4F)),
          useMaterial3: true,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6),
          ),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: store,
          builder: (context, _) => HanassikHome(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final runsScrollable = find.descendant(
      of: find.byType(RunsView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('완료 기록 정리'),
      250,
      scrollable: runsScrollable,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('완료된 업무 1개'), findsOneWidget);
    expect(find.text('완료 기록 정리'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('완료된 긴 업무 제목'),
      250,
      scrollable: runsScrollable,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('완료된 긴 업무 제목'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, '템플릿'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('긴 이름의 반복 업무 템플릿 확인'), findsOneWidget);
    expect(find.text('이 템플릿으로 시작'), findsOneWidget);
  });
}
