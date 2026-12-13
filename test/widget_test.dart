import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanassik/attachment_guard.dart';
import 'package:hanassik/hanassik_store.dart';
import 'package:hanassik/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class TestFilePicker extends FilePickerPlatform {
  TestFilePicker({
    this.filesToReturn,
    this.returnNull = false,
    this.errorToThrow,
  });

  final List<PlatformFile>? filesToReturn;
  final bool returnNull;
  final Object? errorToThrow;
  bool? requestedStream;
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
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    if (returnNull) {
      return null;
    }
    return FilePickerResult(
      filesToReturn ??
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
    expect(picker.clearTemporaryFilesCount, 1);
    expect(find.text('sample.txt'), findsOneWidget);
  });

  testWidgets('clears temporary files on cancelled and failing picks',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = FilePickerPlatform.instance;
    final cancelledPicker = TestFilePicker(returnNull: true);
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
        errorToThrow: StateError('picker failed'),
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
      'rejects sibling-prefix escape paths, oversized files, and cleans cache',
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
    final picker = TestFilePicker(
      filesToReturn: [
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
      ],
    );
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    expect(escapedStreamOpened, isFalse);
    expect(oversizedStreamOpened, isFalse);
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
}
