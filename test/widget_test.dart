import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
    int? syncLength,
    Future<int?> Function()? asyncLength,
    Stream<Uint8List> Function()? streamBuilder,
  })  : _path = path,
        _syncLength = syncLength,
        _asyncLength = asyncLength,
        _streamBuilder = streamBuilder;

  @override
  final String name;

  final String? _path;
  final int? _syncLength;
  final Future<int?> Function()? _asyncLength;
  final Stream<Uint8List> Function()? _streamBuilder;

  bool readAsByteStreamCalled = false;
  bool readAsBytesCalled = false;

  @override
  Uri get uri => _path != null ? Uri.file(_path) : Uri.file(name);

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
  TestFilePicker({
    this.filesToReturn = const [],
    this.errorToThrow,
    this.onPick,
  });

  List<PlatformFile> filesToReturn;
  Object? errorToThrow;
  final Future<List<PlatformFile>> Function()? onPick;
  int clearTemporaryFilesCount = 0;
  int pickFilesCallCount = 0;

  bool get clearedTemporaryFiles => clearTemporaryFilesCount > 0;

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
    final error = errorToThrow;
    if (error != null) {
      throw error;
    }
    return filesToReturn;
  }

  @override
  Future<void> clearTemporaryFiles() async {
    clearTemporaryFilesCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> startRunForAttachmentTest(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
  }

  Future<void> tapAttachAndSettle(WidgetTester tester) async {
    await tester.tap(find.text('첨부'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('adds a selected attachment using a stream', (tester) async {
    final previous = FilePickerPlatform.instance;
    final file = _FakePlatformFile(
      name: 'sample.txt',
      syncLength: 3,
      streamBuilder: () => Stream.fromIterable([
        Uint8List.fromList([1, 2]),
        Uint8List.fromList([3]),
      ]),
    );
    final picker = TestFilePicker(filesToReturn: [file]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(picker.pickFilesCallCount, 1);
    expect(file.readAsByteStreamCalled, isTrue);
    expect(file.readAsBytesCalled, isFalse);
    expect(picker.clearedTemporaryFiles, isTrue);
    expect(picker.clearTemporaryFilesCount, 1);
    expect(find.text('sample.txt'), findsOneWidget);
    expect(find.text('첨부파일 1개를 추가했습니다.'), findsOneWidget);
  });

  testWidgets('skips oversized attachments by metadata and stream size',
      (tester) async {
    final previous = FilePickerPlatform.instance;
    final validFile = _FakePlatformFile(
      name: 'valid.txt',
      syncLength: 3,
      streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
    );
    final oversizedMetadataFile = _FakePlatformFile(
      name: 'too_big_meta.bin',
      syncLength: HanassikStore.maxAttachmentBytes + 1,
      streamBuilder: () => Stream.value(Uint8List(1)),
    );
    final oversizedStreamFile = _FakePlatformFile(
      name: 'too_big_stream.bin',
      syncLength: null,
      streamBuilder: () async* {
        yield Uint8List(HanassikStore.maxAttachmentBytes);
        yield Uint8List.fromList([1]);
      },
    );
    final picker = TestFilePicker(
      filesToReturn: [validFile, oversizedMetadataFile, oversizedStreamFile],
    );
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(validFile.readAsByteStreamCalled, isTrue);
    expect(validFile.readAsBytesCalled, isFalse);
    expect(oversizedMetadataFile.readAsByteStreamCalled, isFalse);
    expect(oversizedStreamFile.readAsByteStreamCalled, isTrue);
    expect(picker.clearedTemporaryFiles, isTrue);
    expect(find.text('valid.txt'), findsOneWidget);
    expect(find.text('too_big_meta.bin'), findsNothing);
    expect(find.text('too_big_stream.bin'), findsNothing);
    expect(find.text('첨부파일 1개를 추가하고 2개는 제외했습니다.'), findsOneWidget);
  });

  testWidgets(
      'handles file picker errors and cleans temporary files on Android',
      (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = TestFilePicker(errorToThrow: StateError('picker failed'));
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(picker.clearedTemporaryFiles, isTrue);
    expect(find.text('첨부파일을 선택하지 못했습니다.'), findsOneWidget);
  });

  testWidgets(
      'handles stream read errors and cleans temporary files on Android',
      (tester) async {
    final previous = FilePickerPlatform.instance;
    final failingFile = _FakePlatformFile(
      name: 'broken.txt',
      syncLength: 4,
      streamBuilder: () => Stream<Uint8List>.error(StateError('boom')),
    );
    final picker = TestFilePicker(filesToReturn: [failingFile]);
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(failingFile.readAsByteStreamCalled, isTrue);
    expect(picker.clearedTemporaryFiles, isTrue);
    expect(find.text('broken.txt'), findsNothing);
    expect(find.text('첨부파일을 선택하지 못했습니다.'), findsOneWidget);
  });

  testWidgets('clears temporary files on cancelled and failing picks',
      (tester) async {
    final previous = FilePickerPlatform.instance;
    final cancelledPicker = TestFilePicker();
    FilePickerPlatform.instance = cancelledPicker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);

      expect(cancelledPicker.clearTemporaryFilesCount, 1);

      final failingPicker = TestFilePicker(
        errorToThrow: StateError('picker failed'),
      );
      FilePickerPlatform.instance = failingPicker;
      await tapAttachAndSettle(tester);

      expect(failingPicker.clearTemporaryFilesCount, 1);
      expect(find.text('첨부파일을 선택하지 못했습니다.'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'rejects sibling-prefix escape paths, oversized files, and cleans cache',
      (tester) async {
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
    final escapedPlatformFile = _FakePlatformFile(
      name: '../../file_picker_evil/evil.txt',
      path: escapedFile.path,
      syncLength: 7,
      streamBuilder: () => Stream<Uint8List>.multi((controller) {
        escapedStreamOpened = true;
        controller.add(Uint8List.fromList([1, 2, 3]));
        controller.close();
      }),
    );
    final oversizedPlatformFile = _FakePlatformFile(
      name: 'huge.bin',
      path: oversizedFile.path,
      syncLength: HanassikStore.maxAttachmentBytes + 1,
      streamBuilder: () => Stream<Uint8List>.multi((controller) {
        oversizedStreamOpened = true;
        controller.add(Uint8List.fromList([1]));
        controller.close();
      }),
    );
    final validPlatformFile = _FakePlatformFile(
      name: 'ok.png',
      path: validFile.path,
      syncLength: validFile.lengthSync(),
      streamBuilder: () => Stream.value(base64Decode(_oneByOnePngBase64)),
    );
    final picker = TestFilePicker(
      filesToReturn: [
        escapedPlatformFile,
        oversizedPlatformFile,
        validPlatformFile,
      ],
    );
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await startRunForAttachmentTest(tester);
      await tapAttachAndSettle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(escapedStreamOpened, isFalse);
    expect(escapedPlatformFile.readAsByteStreamCalled, isFalse);
    expect(oversizedStreamOpened, isFalse);
    expect(oversizedPlatformFile.readAsByteStreamCalled, isFalse);
    expect(validPlatformFile.readAsByteStreamCalled, isTrue);
    expect(validPlatformFile.readAsBytesCalled, isFalse);
    expect(picker.clearTemporaryFilesCount, 1);
    expect(nativeClearCount, 1);
    expect(validFile.existsSync(), isFalse);
    expect(oversizedFile.existsSync(), isFalse);
    expect(escapedFile.existsSync(), isFalse);
    expect(find.text('ok.png'), findsOneWidget);
    expect(find.text('evil.txt'), findsNothing);
    expect(find.text('huge.bin'), findsNothing);
    expect(find.text('첨부파일 1개를 추가하고 2개는 제외했습니다.'), findsOneWidget);

    final previewImage = tester.widget<Image>(find.byType(Image));
    expect(previewImage.image, isA<ResizeImage>());
    final resized = previewImage.image as ResizeImage;
    expect(resized.width, 396);
    expect(resized.height, 258);
    expect(resized.policy, ResizeImagePolicy.fit);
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
    FilePickerPlatform.instance = TestFilePicker(
      filesToReturn: [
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
      ],
    );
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
    final picker = TestFilePicker(onPick: () => pickCompleter.future);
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
    FilePickerPlatform.instance = TestFilePicker(
      filesToReturn: [
        _FakePlatformFile(
          name: 'ok.txt',
          syncLength: 3,
          streamBuilder: () => Stream.value(Uint8List.fromList([1, 2, 3])),
        ),
      ],
    );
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
    final picker = TestFilePicker(onPick: () => pickCompleter.future);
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

      FilePickerPlatform.instance = TestFilePicker(
        filesToReturn: [
          _FakePlatformFile(
            name: 'after.txt',
            syncLength: 2,
            streamBuilder: () => Stream.value(Uint8List.fromList([7, 8])),
          ),
        ],
      );
      await tapAttachAndSettle(tester);

      expect(store.runs.single.attachments.single.name, 'after.txt');
      expect(find.text('after.txt'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
