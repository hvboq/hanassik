import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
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

const _oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class TestFilePicker extends FilePickerPlatform {
  TestFilePicker([
    this.files,
    this.pickFilesError,
    this.clearTemporaryFilesError,
    this.returnNull = false,
  ]);

  final List<PlatformFile>? files;
  final Object? pickFilesError;
  final Object? clearTemporaryFilesError;
  final bool returnNull;
  bool? requestedStream;
  bool? requestedMultiple;
  int clearTemporaryFilesCount = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async {
    requestedStream = withReadStream && !withData;
    requestedMultiple = allowMultiple;
    if (pickFilesError != null) {
      throw pickFilesError!;
    }
    if (returnNull) {
      return null;
    }
    return FilePickerResult(
      files ??
          [
            PlatformFile(
              name: 'sample.txt',
              size: 3,
              readStream: Stream.value([1, 2, 3]),
            ),
          ],
    );
  }

  @override
  Future<bool?> clearTemporaryFiles() async {
    clearTemporaryFilesCount++;
    if (clearTemporaryFilesError != null) {
      throw clearTemporaryFilesError!;
    }
    return true;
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
    final picker = TestFilePicker();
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

    expect(picker.requestedStream, isTrue);
    expect(picker.requestedMultiple, isTrue);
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
    Stream<List<int>> oversizedStream() async* {
      final chunk = List<int>.filled(512 * 1024, 65);
      for (var i = 0; i < 10; i++) {
        oversizedChunksRead++;
        yield chunk;
      }
    }

    Stream<List<int>> excessStream() async* {
      excessStreamRead = true;
      yield [1, 2, 3];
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

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      PlatformFile(
        name: 'oversized.bin',
        size: 100, // Deliberately understated metadata to exercise stream cap
        readStream: oversizedStream(),
      ),
      PlatformFile(
        name: 'bomb.png',
        size: bombPng.length,
        readStream: Stream.value(bombPng.takeBytes()),
      ),
      PlatformFile(
        name: 'fake.png',
        size: 5,
        readStream: Stream.value(utf8.encode('hello')),
      ),
      PlatformFile(
        name: 'ok1.txt',
        size: 3,
        readStream: Stream.value([1, 2, 3]),
      ),
      PlatformFile(
        name: 'ok2.txt',
        size: 3,
        readStream: Stream.value([4, 5, 6]),
      ),
      PlatformFile(
        name: 'sixth-excess.txt',
        size: 3,
        readStream: excessStream(),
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
    // 6th file beyond maxAttachmentsPerRun (5) was never streamed.
    expect(excessStreamRead, isFalse);
    // Oversized stream and PNG dimension bomb were rejected before persistence.
    expect(find.text('oversized.bin'), findsNothing);
    expect(find.text('bomb.png'), findsNothing);
    // Spoofed fake.png is kept only as a non-image file tile (never decoded).
    expect(find.text('fake.png'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsNothing);
    expect(
      find.byIcon(Icons.insert_drive_file_outlined),
      findsNWidgets(3),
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
      PlatformFile(
        name: '../../file_picker_evil/evil.txt',
        path: escapedFile.path,
        size: 7,
        readStream: Stream<List<int>>.multi((controller) {
          escapedStreamOpened = true;
          controller.add([1, 2, 3]);
          controller.close();
        }),
      ),
      PlatformFile(
        name: 'huge.bin',
        path: oversizedFile.path,
        size: HanassikStore.maxAttachmentBytes + 1,
        readStream: Stream<List<int>>.multi((controller) {
          oversizedStreamOpened = true;
          controller.add([1]);
          controller.close();
        }),
      ),
      PlatformFile(
        name: 'ok.png',
        path: validFile.path,
        size: validFile.lengthSync(),
        readStream: Stream.value(base64Decode(_oneByOnePngBase64)),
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
    Stream<List<int>> dotDotStream() async* {
      dotDotStreamRead = true;
      yield [1, 2, 3];
    }

    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker([
      PlatformFile(
        name: '..',
        size: 3,
        readStream: dotDotStream(),
      ),
      PlatformFile(
        name: '../../etc/passwd',
        size: 4,
        readStream: Stream.value(utf8.encode('test')),
      ),
      PlatformFile(
        name: 'vector\u202E.svg',
        size: 26,
        readStream: Stream.value(utf8.encode('<svg onload=alert(1)></svg>')),
      ),
      PlatformFile(
        name: 'fake.pdf',
        size: 20,
        readStream: Stream.value(utf8.encode('<html>not-pdf</html>')),
      ),
      PlatformFile(
        name: 'real.pdf',
        size: 9,
        readStream: Stream.value(utf8.encode('%PDF-1.7\n')),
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
      PlatformFile(
        name: 'flood.gif',
        size: floodGifBytes.length,
        readStream: Stream.value(floodGifBytes),
      ),
      PlatformFile(
        name: 'ok.txt',
        size: 3,
        readStream: Stream.value([1, 2, 3]),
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
}
