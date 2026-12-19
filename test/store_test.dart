import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanassik/hanassik_store.dart';
import 'package:hanassik/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _templatesKey = 'hanassik.templates';
const _runsKey = 'hanassik.runs';
const _oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('load recovers from corrupted storage JSON without throwing', () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '{not valid json',
      _runsKey: '{"not":"a list"}',
    });

    final store = await HanassikStore.load();
    final preferences = await SharedPreferences.getInstance();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, isEmpty);
    expect(store.runs, isEmpty);
    expect(preferences.getString(_templatesKey), '[]');
    expect(preferences.getString(_runsKey), '[]');
  });

  test('load keeps valid templates and skips invalid template entries',
      () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: jsonEncode([
        {
          'id': 'valid',
          'title': '  유효한 템플릿  ',
          'steps': ['  첫 번째  ', '', '두 번째'],
        },
        {
          'id': 'empty-title',
          'title': ' ',
          'steps': ['단계'],
        },
        {
          'id': 'empty-steps',
          'title': '빈 단계',
          'steps': [' ', ''],
        },
        'not a map',
      ]),
      _runsKey: '[]',
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, hasLength(1));
    expect(store.templates.first.id, 'valid');
    expect(store.templates.first.title, '유효한 템플릿');
    expect(store.templates.first.steps, ['첫 번째', '두 번째']);
  });

  test('load repairs run checked lengths and trims text', () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'short',
          'templateTitle': '  짧은 체크  ',
          'steps': ['  첫 번째  ', '두 번째', '세 번째'],
          'checked': [true],
          'startedAt': '2026-06-24T00:00:00.000Z',
        },
        {
          'id': 'long',
          'templateTitle': '긴 체크',
          'steps': ['하나'],
          'checked': [false, true],
          'startedAt': '2026-06-24T00:00:00.000Z',
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs, hasLength(2));
    expect(store.runs[0].title, '짧은 체크');
    expect(store.runs[0].templateTitle, '짧은 체크');
    expect(store.runs[0].steps, ['첫 번째', '두 번째', '세 번째']);
    expect(store.runs[0].checked, [true, false, false]);
    expect(store.runs[1].checked, [false]);
  });

  test('default template is not seeded again after templates are deleted',
      () async {
    final firstLoad = await HanassikStore.load();

    expect(firstLoad.templates, isNotEmpty);

    for (final template in List<WorkTemplate>.from(firstLoad.templates)) {
      await firstLoad.deleteTemplate(template.id);
    }

    expect(firstLoad.templates, isEmpty);

    final secondLoad = await HanassikStore.load();

    expect(secondLoad.templates, isEmpty);
    expect(secondLoad.recoveredFromStorage, isFalse);
  });

  test('updateTemplate edits an existing template in place', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);

    await store.addTemplate('기존 템플릿', ['첫 번째']);

    final originalId = store.templates.single.id;

    final updated = await store.updateTemplate(
      originalId,
      '  수정한 템플릿  ',
      ['', '  새 첫 번째  ', '새 두 번째'],
    );

    expect(updated, isTrue);
    expect(store.templates, hasLength(1));
    expect(store.templates.single.id, originalId);
    expect(store.templates.single.title, '수정한 템플릿');
    expect(store.templates.single.steps, ['새 첫 번째', '새 두 번째']);

    final missingUpdate = await store.updateTemplate(
      'missing',
      '없는 템플릿',
      ['단계'],
    );
    final invalidUpdate = await store.updateTemplate(
      originalId,
      ' ',
      ['단계'],
    );

    expect(missingUpdate, isFalse);
    expect(invalidUpdate, isFalse);
    expect(store.templates.single.title, '수정한 템플릿');
  });

  test('addTemplate and startRun apply storage limits', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    final longTitle = _repeat('제목', 60);
    final longStep = _repeat('단계', 100);
    final manySteps = List<String>.generate(
      25,
      (index) => ' $longStep $index ',
    );

    await store.addTemplate(' $longTitle ', ['', '   ', ...manySteps]);

    expect(store.templates, hasLength(1));
    expect(store.templates.first.title.length, HanassikStore.maxTitleLength);
    expect(store.templates.first.steps,
        hasLength(HanassikStore.maxStepsPerTemplate));
    expect(
      store.templates.first.steps.every(
        (step) =>
            step.isNotEmpty &&
            step == step.trim() &&
            step.length <= HanassikStore.maxStepLength,
      ),
      isTrue,
    );

    await store.addTemplate('   ', ['유효한 단계']);
    await store.addTemplate('빈 단계', [' ', '']);

    expect(store.templates, hasLength(1));

    for (var index = 0; index < 105; index++) {
      await store.addTemplate('템플릿 $index', ['단계 $index']);
    }

    expect(store.templates, hasLength(HanassikStore.maxSavedTemplates));

    await store.startRun(
      WorkTemplate(id: 'dirty', title: ' $longTitle ', steps: manySteps),
      title: ' $longTitle ',
      note: ' ${_repeat('메모', 600)} ',
    );

    expect(store.runs.first.title.length, HanassikStore.maxTitleLength);
    expect(store.runs.first.templateTitle.length, HanassikStore.maxTitleLength);
    expect(store.runs.first.note.length, HanassikStore.maxRunNoteLength);
    expect(
        store.runs.first.steps, hasLength(HanassikStore.maxStepsPerTemplate));
    expect(
        store.runs.first.checked, hasLength(HanassikStore.maxStepsPerTemplate));

    for (var index = 0; index < 105; index++) {
      await store.startRun(
        WorkTemplate(id: 'run-$index', title: '진행 $index', steps: ['단계']),
      );
    }

    expect(store.runs, hasLength(HanassikStore.maxSavedRuns));

    await store.startRun(
      WorkTemplate(id: 'bad-title', title: ' ', steps: ['단계']),
    );
    await store.startRun(
      WorkTemplate(id: 'bad-steps', title: '진행', steps: [' ', '']),
    );

    expect(store.runs, hasLength(HanassikStore.maxSavedRuns));
  });

  test('updateRunDetails edits active run title and note', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);

    await store.startRun(
      WorkTemplate(id: 'active', title: '기본 업무', steps: ['확인']),
    );

    final runId = store.runs.single.id;
    final updated = await store.updateRunDetails(
      runId,
      title: '  현장 점검  ',
      note: '  사진 확인 후 공유  ',
    );

    expect(updated, isTrue);
    expect(store.runs.single.title, '현장 점검');
    expect(store.runs.single.note, '사진 확인 후 공유');

    final savedRuns = jsonDecode(preferences.getString(_runsKey)!) as List;
    final savedRun = savedRuns.single as Map<String, dynamic>;
    expect(savedRun['title'], '현장 점검');
    expect(savedRun['note'], '사진 확인 후 공유');

    final invalidUpdate = await store.updateRunDetails(
      runId,
      title: ' ',
      note: '무시',
    );

    expect(invalidUpdate, isFalse);
    expect(store.runs.single.title, '현장 점검');
    expect(store.runs.single.note, '사진 확인 후 공유');

    await store.toggleStep(runId, 0, true);
    final completedUpdate = await store.updateRunDetails(
      runId,
      title: '완료 후 수정',
      note: '',
    );

    expect(completedUpdate, isFalse);
    expect(store.runs.single.title, '현장 점검');
  });

  test('deleteCompletedRuns removes only completed runs', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);

    await store.startRun(
      WorkTemplate(id: 'done', title: '완료 업무', steps: ['마무리']),
    );
    await store.startRun(
      WorkTemplate(id: 'active', title: '진행 업무', steps: ['확인']),
    );

    final doneRun = store.runs.firstWhere(
      (run) => run.templateTitle == '완료 업무',
    );
    await store.toggleStep(doneRun.id, 0, true);

    final deletedCount = await store.deleteCompletedRuns();

    expect(deletedCount, 1);
    expect(store.runs, hasLength(1));
    expect(store.runs.single.templateTitle, '진행 업무');
    expect(store.runs.single.isDone, isFalse);

    final secondDeleteCount = await store.deleteCompletedRuns();

    expect(secondDeleteCount, 0);
    expect(store.runs, hasLength(1));
  });

  test('toggleStep records and clears run end time', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'timed', title: '시간 기록 업무', steps: ['마무리']),
    );

    final runId = store.runs.single.id;

    await store.toggleStep(runId, 0, true);

    expect(store.runs.single.isDone, isTrue);
    expect(store.runs.single.endedAt, isNotNull);

    final savedRuns = jsonDecode(preferences.getString(_runsKey)!) as List;
    expect(savedRuns.single, contains('endedAt'));
    expect(savedRuns.single['endedAt'], isA<String>());

    await store.toggleStep(runId, 0, false);

    expect(store.runs.single.isDone, isFalse);
    expect(store.runs.single.endedAt, isNull);
  });

  test('addAttachments stores valid run attachments and applies limits',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'attached', title: '첨부 업무', steps: ['확인']),
    );

    final runId = store.runs.single.id;
    final saved = await store.addAttachments(
      runId,
      [
        WorkAttachment(
          id: 'image',
          name: '  현장 사진.png  ',
          dataBase64: _oneByOnePngBase64,
          mimeType: ' image/png ',
        ),
        WorkAttachment(
          id: 'empty',
          name: '빈 파일',
          dataBase64: '',
        ),
        WorkAttachment(
          id: 'oversized',
          name: 'large.bin',
          dataBase64: base64Encode(List.filled(
            HanassikStore.maxAttachmentBytes + 1,
            0,
          )),
        ),
        for (var index = 0; index < 10; index++)
          WorkAttachment(
            id: 'extra-$index',
            name: '추가 $index.txt',
            dataBase64: base64Encode([index]),
            mimeType: 'text/plain',
          ),
      ],
    );

    expect(saved, isTrue);
    expect(store.runs.single.attachments,
        hasLength(HanassikStore.maxAttachmentsPerRun));
    expect(store.runs.single.attachments.first.name, '현장 사진.png');
    expect(store.runs.single.attachments.first.mimeType, 'image/png');
    expect(store.runs.single.attachments.any((item) => item.id == 'oversized'),
        isFalse);

    final savedRuns = jsonDecode(preferences.getString(_runsKey)!) as List;
    expect(savedRuns.single['attachments'], isA<List>());
    expect(savedRuns.single['attachments'],
        hasLength(HanassikStore.maxAttachmentsPerRun));
  });

  test('attachment total limit preserves existing data', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'attached', title: '첨부 업무', steps: ['확인']),
    );
    final run = store.runs.single;
    final existing = WorkAttachment(
      id: 'existing',
      name: 'existing.bin',
      dataBase64: 'A' * HanassikStore.maxTotalAttachmentEncodedBytes,
    );
    store.runs[0] = run.copyWith(attachments: [existing]);

    final saved = await store.addAttachments(run.id, [
      WorkAttachment(id: 'new', name: 'new.txt', dataBase64: 'AA=='),
    ]);

    expect(saved, isFalse);
    expect(store.runs.single.attachments.single.id, 'existing');
  });

  test('load enforces total attachment storage budget across runs', () async {
    final chunkBase64 = base64Encode(Uint8List(2097150));
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        for (var index = 0; index < 11; index++)
          {
            'id': 'run-$index',
            'templateTitle': '첨부 예산 $index',
            'steps': ['확인'],
            'checked': [false],
            'startedAt': '2026-06-24T00:00:00.000Z',
            'attachments': [
              {
                'id': 'att-$index',
                'name': 'file-$index.bin',
                'dataBase64': chunkBase64,
              },
            ],
          },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs, hasLength(11));
    for (var index = 0; index < 10; index++) {
      expect(store.runs[index].attachments, hasLength(1));
    }
    expect(store.runs[10].attachments, isEmpty);

    final cleared = store.runs.first.attachments.single
        .copyWith(mimeType: 'text/plain')
        .copyWith(clearMimeType: true);
    expect(cleared.mimeType, isNull);
  });

  test('load recovers invalid attachments and removeAttachment deletes one',
      () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'run',
          'templateTitle': '첨부 복구',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'valid',
              'name': '사진.jpg',
              'dataBase64': base64Encode(_minimalJpeg(1, 1)),
              'mimeType': 'image/jpeg',
            },
            {
              'id': 'spoofed-image',
              'name': 'fake.png',
              'dataBase64': base64Encode([1, 2, 3]),
              'mimeType': 'image/png',
            },
            {
              'id': 'huge-png',
              'name': 'bomb.png',
              'dataBase64': base64Encode(_minimalPng(5000, 1)),
              'mimeType': 'image/png',
            },
            {
              'id': 'broken',
              'name': '깨진 파일',
              'dataBase64': 'not-base64',
            },
          ],
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs.single.attachments, hasLength(1));
    expect(store.runs.single.attachments.single.id, 'valid');

    final removed = await store.removeAttachment('run', 'valid');

    expect(removed, isTrue);
    expect(store.runs.single.attachments, isEmpty);
  });

  test('inspectImageBytes validates headers, dimensions, animation, and types',
      () {
    final validPng = HanassikStore.inspectImageBytes(_minimalPng(100, 200));
    expect(validPng.isValid, isTrue);
    expect(validPng.mimeType, 'image/png');
    expect(validPng.pixelCount, 20000);

    expect(
        HanassikStore.inspectImageBytes(_minimalPng(4097, 1)).isValid, isFalse);
    expect(HanassikStore.inspectImageBytes(_minimalPng(4096, 4096)).isValid,
        isFalse);
    expect(
      HanassikStore.inspectImageBytes(
        _minimalPng(10, 10, apngFrames: HanassikStore.maxImageFrames + 1),
      ).isValid,
      isFalse,
    );

    final validJpeg = HanassikStore.inspectImageBytes(_minimalJpeg(640, 480));
    expect(validJpeg.isValid, isTrue);
    expect(validJpeg.mimeType, 'image/jpeg');
    expect(HanassikStore.inspectImageBytes(_minimalJpeg(5000, 10)).isValid,
        isFalse);

    final validGif =
        HanassikStore.inspectImageBytes(_minimalGif(10, 10, frames: 2));
    expect(validGif.isValid, isTrue);
    expect(validGif.mimeType, 'image/gif');
    expect(validGif.frameCount, 2);
    expect(
      HanassikStore.inspectImageBytes(
        _minimalGif(10, 10, frames: HanassikStore.maxImageFrames + 1),
      ).isValid,
      isFalse,
    );
    expect(
      HanassikStore.inspectImageBytes(
        _minimalGif(10, 10, frames: 2, delayCs: 1000),
      ).isValid,
      isFalse,
    );

    final validWebp = HanassikStore.inspectImageBytes(_minimalWebpVp8l(32, 16));
    expect(validWebp.isValid, isTrue);
    expect(validWebp.mimeType, 'image/webp');
    expect(
      HanassikStore.inspectImageBytes(
        _minimalAnimatedWebp(10, 10, frames: HanassikStore.maxImageFrames + 1),
      ).isValid,
      isFalse,
    );

    final validBmp = HanassikStore.inspectImageBytes(_minimalBmp(16, 16));
    expect(validBmp.isValid, isTrue);
    expect(validBmp.mimeType, 'image/bmp');
    expect(
        HanassikStore.inspectImageBytes(_minimalBmp(5000, 1)).isValid, isFalse);

    final plainText =
        HanassikStore.inspectImageBytes(Uint8List.fromList(utf8.encode('hi')));
    expect(plainText.isRecognizedImage, isFalse);
    expect(plainText.isValid, isFalse);
  });

  test('addAttachments enforces image validation and per-run pixel budget',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'img-budget', title: '이미지 제한', steps: ['확인']),
    );
    final runId = store.runs.single.id;

    // 4000x4000 = 16M pixels; two fit within 32M per-run budget, third is rejected.
    final bigValidPng = base64Encode(_minimalPng(4000, 4000));
    final saved = await store.addAttachments(runId, [
      WorkAttachment(
        id: 'spoof',
        name: 'spoof.png',
        dataBase64: base64Encode([1, 2, 3]),
        mimeType: 'image/png',
      ),
      WorkAttachment(
        id: 'mislabeled',
        name: 'actually-png.jpg',
        dataBase64: bigValidPng,
        mimeType: 'image/jpeg',
      ),
      WorkAttachment(
        id: 'second',
        name: 'second.png',
        dataBase64: bigValidPng,
        mimeType: 'image/png',
      ),
      WorkAttachment(
        id: 'third-over-budget',
        name: 'third.png',
        dataBase64: _oneByOnePngBase64,
        mimeType: 'image/png',
      ),
    ]);

    expect(saved, isTrue);
    expect(store.runs.single.attachments, hasLength(2));
    expect(store.runs.single.attachments.first.id, 'mislabeled');
    expect(store.runs.single.attachments.first.mimeType, 'image/png');
    expect(
      store.runs.single.attachments.any((a) => a.id == 'third-over-budget'),
      isFalse,
    );
  });

  test('load enforces total attachment encoded byte limit across runs',
      () async {
    final chunkBase64 = base64Encode(
      List<int>.filled(HanassikStore.maxAttachmentBytes, 1),
    );
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        for (var runIndex = 0; runIndex < 3; runIndex++)
          {
            'id': 'run-$runIndex',
            'templateTitle': '대용량 복구 $runIndex',
            'steps': ['확인'],
            'checked': [false],
            'startedAt': '2026-06-24T00:00:00.000Z',
            'attachments': [
              for (var fileIndex = 0;
                  fileIndex < HanassikStore.maxAttachmentsPerRun;
                  fileIndex++)
                {
                  'id': 'att-$runIndex-$fileIndex',
                  'name': 'file-$runIndex-$fileIndex.bin',
                  'dataBase64': chunkBase64,
                },
            ],
          },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(
      store.totalAttachmentEncodedBytes,
      lessThanOrEqualTo(HanassikStore.maxTotalAttachmentEncodedBytes),
    );
    final totalCount = store.runs.fold<int>(
      0,
      (sum, run) => sum + run.attachments.length,
    );
    expect(totalCount, 9);
  });

  test('addAttachments sanitizes path traversal attachment names', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'attached', title: '이름 정리', steps: ['확인']),
    );

    final saved = await store.addAttachments(store.runs.single.id, [
      WorkAttachment(
        id: 'trav',
        name: '../../file_picker_evil/report.pdf',
        dataBase64: base64Encode([1, 2, 3]),
        mimeType: 'application/pdf',
      ),
      WorkAttachment(
        id: 'dots',
        name: '..',
        dataBase64: base64Encode([4, 5, 6]),
      ),
    ]);

    expect(saved, isTrue);
    expect(store.runs.single.attachments, hasLength(1));
    expect(store.runs.single.attachments.single.name, 'report.pdf');
    expect(store.runs.single.attachments.single.mimeType, isNull);
  });

  test('WorkRun exposes remaining count and next unchecked step', () {
    final run = WorkRun(
      id: 'run',
      title: '점검',
      templateTitle: '점검',
      steps: ['첫 번째', '두 번째', '세 번째'],
      checked: [true, false, false],
      startedAt: DateTime(2026, 6, 24),
    );

    expect(run.completedCount, 1);
    expect(run.remainingCount, 2);
    expect(run.nextUncheckedIndex, 1);

    final doneRun = run.copyWith(checked: [true, true, true]);

    expect(doneRun.remainingCount, 0);
    expect(doneRun.nextUncheckedIndex, isNull);
  });

  test('load bounds JSON depth, object field count, list scan, and ID length',
      () async {
    final deeplyNested = '${'[' * 2000}${']' * 2000}';
    SharedPreferences.setMockInitialValues({
      _templatesKey: deeplyNested,
      _runsKey: deeplyNested,
    });

    final nestedStore = await HanassikStore.load();
    expect(nestedStore.recoveredFromStorage, isTrue);
    expect(nestedStore.templates, isEmpty);
    expect(nestedStore.runs, isEmpty);

    final bloatedObject = <String, dynamic>{
      'id': 'bloated',
      'title': '과다 필드',
      'steps': ['단계'],
      for (var i = 0; i < HanassikStore.maxJsonObjectFields + 5; i++)
        'extra_$i': i,
    };
    const bracketTitle = '[[[[[[[[[[[[[[[[[[[[제목]]]]]]]]]]]]]]]]]]]]';
    SharedPreferences.setMockInitialValues({
      _templatesKey: jsonEncode([
        bloatedObject,
        {
          'id': 'x' * (HanassikStore.maxIdLength + 10),
          'title': bracketTitle,
          'steps': ['단계\u202E1'],
        },
        for (var i = 0; i < HanassikStore.maxDecodedListItems + 20; i++)
          'invalid-$i',
      ]),
      _runsKey: '[]',
    });

    final store = await HanassikStore.load();
    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, hasLength(1));
    expect(store.templates.single.title, bracketTitle);
    expect(store.templates.single.steps, ['단계1']);
    expect(
      store.templates.single.id.length,
      lessThanOrEqualTo(HanassikStore.maxIdLength),
    );
  });

  test('sanitizes attachment names, MIME allowlist, and text hygiene',
      () async {
    expect(
      HanassikStore.sanitizeAttachmentName('../../etc/passwd'),
      'passwd',
    );
    expect(
      HanassikStore.sanitizeAttachmentName(r'..\Windows\System32\cmd.exe'),
      'cmd.exe',
    );
    expect(
      HanassikStore.sanitizeAttachmentName('invoice_\u202Egnp.exe'),
      'invoice_gnp.exe',
    );
    expect(
      HanassikStore.sanitizeAttachmentName('evil.exe\x00.png'),
      'evil.exe.png',
    );
    expect(HanassikStore.sanitizeAttachmentName('..'), isNull);
    expect(HanassikStore.sanitizeAttachmentName('.'), isNull);
    expect(HanassikStore.sanitizeAttachmentName('folder/..'), isNull);
    expect(HanassikStore.sanitizeAttachmentName('folder/'), isNull);
    expect(HanassikStore.sanitizeAttachmentName('\x00\u202E'), isNull);

    final svgBytes = Uint8List.fromList(utf8.encode('<svg><script/></svg>'));
    final htmlBytes = Uint8List.fromList(utf8.encode('<html><script/></html>'));
    final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7\n'));

    expect(HanassikStore.detectNonImageMimeType('fake.pdf', htmlBytes), isNull);
    expect(
      HanassikStore.detectNonImageMimeType('real.pdf', pdfBytes),
      'application/pdf',
    );
    expect(HanassikStore.detectNonImageMimeType('evil.svg', svgBytes), isNull);
    expect(
      HanassikStore.detectNonImageMimeType('evil.html', htmlBytes),
      isNull,
    );

    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'run-1',
          'title': '업무\u202E제목\x00',
          'templateTitle': '템플릿',
          'note': '첫째 줄\r\n둘째 줄\x00\u202E',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'svg-rejected',
              'name': 'vector.svg',
              'dataBase64': base64Encode(svgBytes),
              'mimeType': 'IMAGE/SVG+XML',
            },
            {
              'id': 'traversal-rejected',
              'name': '../..',
              'dataBase64': base64Encode([1, 2, 3]),
              'mimeType': 'text/plain',
            },
            {
              'id': 'html-stripped',
              'name': '../../report.html',
              'dataBase64': base64Encode(htmlBytes),
              'mimeType': 'text/html',
            },
            {
              'id': 'fake-pdf-stripped',
              'name': 'fake.pdf',
              'dataBase64': base64Encode(htmlBytes),
              'mimeType': 'application/pdf',
            },
            {
              'id': 'real-pdf-kept',
              'name': 'real.pdf',
              'dataBase64': base64Encode(pdfBytes),
              'mimeType': 'APPLICATION/PDF',
            },
            {
              'id': 'upper-png-normalized',
              'name': 'photo.png',
              'dataBase64': _oneByOnePngBase64,
              'mimeType': 'IMAGE/PNG',
            },
          ],
        },
      ]),
    });

    final store = await HanassikStore.load();
    expect(store.recoveredFromStorage, isTrue);
    final run = store.runs.single;
    expect(run.title, '업무제목');
    expect(run.note, '첫째 줄\n둘째 줄');
    expect(run.attachments.map((a) => a.id), [
      'html-stripped',
      'fake-pdf-stripped',
      'real-pdf-kept',
      'upper-png-normalized',
    ]);
    expect(run.attachments[0].name, 'report.html');
    expect(run.attachments[0].mimeType, isNull);
    expect(run.attachments[1].mimeType, isNull);
    expect(run.attachments[2].mimeType, 'application/pdf');
    expect(run.attachments[3].mimeType, 'image/png');
  });

  test('inspectImageBytes blocks malformed header and animation bypasses', () {
    // 1. PNG with >512 ancillary chunks smuggling acTL past scan cap
    final smuggledApng = BytesBuilder()
      ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    final ihdr = ByteData(13)
      ..setUint32(0, 10, Endian.big)
      ..setUint32(4, 10, Endian.big)
      ..setUint8(8, 8)
      ..setUint8(9, 2);
    _addPngChunk(smuggledApng, 'IHDR', ihdr.buffer.asUint8List());
    for (var i = 0; i < 515; i++) {
      _addPngChunk(smuggledApng, 'tEXt', const []);
    }
    final hugeActl = ByteData(8)
      ..setUint32(0, 999, Endian.big)
      ..setUint32(4, 0, Endian.big);
    _addPngChunk(smuggledApng, 'acTL', hugeActl.buffer.asUint8List());
    _addPngChunk(smuggledApng, 'IEND', const []);
    expect(
      HanassikStore.inspectImageBytes(smuggledApng.takeBytes()).isValid,
      isFalse,
    );

    // 2. PNG with fcTL frame larger than IHDR canvas
    final badFctlPng = BytesBuilder()
      ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    _addPngChunk(badFctlPng, 'IHDR', ihdr.buffer.asUint8List());
    final oneFrameActl = ByteData(8)
      ..setUint32(0, 1, Endian.big)
      ..setUint32(4, 0, Endian.big);
    _addPngChunk(badFctlPng, 'acTL', oneFrameActl.buffer.asUint8List());
    final oversizedFctl = ByteData(26)
      ..setUint32(4, 20, Endian.big)
      ..setUint32(8, 10, Endian.big);
    _addPngChunk(badFctlPng, 'fcTL', oversizedFctl.buffer.asUint8List());
    _addPngChunk(badFctlPng, 'IEND', const []);
    expect(
      HanassikStore.inspectImageBytes(badFctlPng.takeBytes()).isValid,
      isFalse,
    );

    // 3. Truncated PNG missing IDAT/IEND
    final truncatedPng = BytesBuilder()
      ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    _addPngChunk(truncatedPng, 'IHDR', ihdr.buffer.asUint8List());
    expect(
      HanassikStore.inspectImageBytes(truncatedPng.takeBytes()).isValid,
      isFalse,
    );

    // 4. JPEG with non-0xFF garbage before SOF
    final badJpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      0x00,
      0x02,
      0x41, // Stray garbage byte instead of 0xFF marker
      ..._minimalJpeg(10, 10).sublist(2),
    ]);
    expect(HanassikStore.inspectImageBytes(badJpeg).isValid, isFalse);

    // 5. WebP VP8X with animation flag cleared smuggling ANMF chunk
    final smuggledWebp = _minimalAnimatedWebp(10, 10, frames: 2);
    smuggledWebp[20] = 0x00; // Clear animation flag
    expect(HanassikStore.inspectImageBytes(smuggledWebp).isValid, isFalse);

    // 6. WebP VP8X animated with oversized ANMF frame dimensions (5000x10)
    final bombAnmfWebp = _minimalAnimatedWebp(10, 10, frames: 1);
    const anmfPayloadStart = 30 + 8;
    const hugeFrameWidth = 5000 - 1;
    bombAnmfWebp[anmfPayloadStart + 6] = hugeFrameWidth & 0xFF;
    bombAnmfWebp[anmfPayloadStart + 7] = (hugeFrameWidth >> 8) & 0xFF;
    bombAnmfWebp[anmfPayloadStart + 8] = (hugeFrameWidth >> 16) & 0xFF;
    expect(HanassikStore.inspectImageBytes(bombAnmfWebp).isValid, isFalse);

    // 7. Truncated BMP claiming 40-byte DIB header in 30 bytes
    final truncatedBmp = _minimalBmp(16, 16).sublist(0, 30);
    expect(HanassikStore.inspectImageBytes(truncatedBmp).isValid, isFalse);
  });

  test(
      'inspectImageBytes enforces cumulative animation pixel budgets and header bounds',
      () async {
    // 1. APNG cumulative pixel flood: 4000x4000 x 2 frames = 32M > 16M
    expect(
      HanassikStore.inspectImageBytes(
        _minimalPng(4000, 4000, apngFrames: 2),
      ).isValid,
      isFalse,
    );
    expect(
      HanassikStore.inspectImageBytes(
        _minimalPng(1000, 1000, apngFrames: 17),
      ).isValid,
      isFalse,
    );
    final validApng = HanassikStore.inspectImageBytes(
      _minimalPng(1000, 1000, apngFrames: 16),
    );
    expect(validApng.isValid, isTrue);
    expect(validApng.totalPixels, 16000000);

    // 2. GIF cumulative pixel flood & per-run budget accounting
    expect(
      HanassikStore.inspectImageBytes(
        _minimalGif(4000, 4000, frames: 2),
      ).isValid,
      isFalse,
    );
    final budgetGifBytes = _minimalGif(1000, 1000, frames: 16);
    final validBudgetGif = HanassikStore.inspectImageBytes(budgetGifBytes);
    expect(validBudgetGif.isValid, isTrue);
    expect(validBudgetGif.totalPixels, 16000000);

    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 'anim-budget', title: '애니메이션 예산', steps: ['확인']),
    );
    final runId = store.runs.single.id;
    final budgetGifBase64 = base64Encode(budgetGifBytes);
    final saved = await store.addAttachments(runId, [
      WorkAttachment(
        id: 'gif-1',
        name: 'a.gif',
        dataBase64: budgetGifBase64,
        mimeType: 'image/gif',
      ),
      WorkAttachment(
        id: 'gif-2',
        name: 'b.gif',
        dataBase64: budgetGifBase64,
        mimeType: 'image/gif',
      ),
      WorkAttachment(
        id: 'gif-3-over-budget',
        name: 'c.gif',
        dataBase64: _oneByOnePngBase64,
        mimeType: 'image/png',
      ),
    ]);
    expect(saved, isTrue);
    expect(store.runs.single.attachments.map((a) => a.id), ['gif-1', 'gif-2']);

    // 3. WebP animated cumulative pixel flood, out-of-canvas ANMF, and inner VP8L smuggling
    expect(
      HanassikStore.inspectImageBytes(
        _minimalAnimatedWebp(4000, 4000, frames: 2),
      ).isValid,
      isFalse,
    );
    final offsetOverflowWebp = _minimalAnimatedWebp(10, 10, frames: 1);
    const anmfPayloadStart = 30 + 8;
    offsetOverflowWebp[anmfPayloadStart] =
        5; // frameX = 2 * 5 = 10 -> 10 + 1 > 10
    expect(
      HanassikStore.inspectImageBytes(offsetOverflowWebp).isValid,
      isFalse,
    );
    final smuggledInnerVp8lWebp = _animatedWebpWithInnerVp8l(
      canvasWidth: 10,
      canvasHeight: 10,
      frameWidth: 10,
      frameHeight: 10,
      innerWidth: 20,
      innerHeight: 10,
    );
    expect(
      HanassikStore.inspectImageBytes(smuggledInnerVp8lWebp).isValid,
      isFalse,
    );

    // 4. JPEG duplicate SOF smuggling
    final singleSof = _minimalJpeg(10, 10);
    final sofBody = singleSof.sublist(2, singleSof.length - 2);
    final dupSofJpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      ...sofBody,
      ...sofBody,
      0xFF,
      0xD9,
    ]);
    expect(HanassikStore.inspectImageBytes(dupSofJpeg).isValid, isFalse);

    // 5. BMP pixel offset past end of file
    final badOffsetBmp = _minimalBmp(16, 16);
    ByteData.sublistView(badOffsetBmp).setUint32(10, 100, Endian.little);
    expect(HanassikStore.inspectImageBytes(badOffsetBmp).isValid, isFalse);
  });

  test(
      'inspectImageBytes enforces GIF trailer, frame bounds, GCE format, and sub-block cap',
      () {
    // Missing 0x3B trailer
    final fullGif = _minimalGif(10, 10, frames: 1);
    final noTrailerGif = fullGif.sublist(0, fullGif.length - 1);
    expect(HanassikStore.inspectImageBytes(noTrailerGif).isValid, isFalse);

    // Frame larger than logical screen (1x1 canvas, 10x10 frame)
    final oversizedFrameGif = _minimalGif(10, 10, frames: 1);
    ByteData.sublistView(oversizedFrameGif)
      ..setUint16(6, 1, Endian.little)
      ..setUint16(8, 1, Endian.little);
    expect(HanassikStore.inspectImageBytes(oversizedFrameGif).isValid, isFalse);

    // Invalid LZW minimum code size (0)
    final badLzwGif = _minimalGif(10, 10, frames: 1);
    // Header (13) + GCE (8) + Image Descriptor (10) = offset 31 is LZW min code size
    badLzwGif[31] = 0;
    expect(HanassikStore.inspectImageBytes(badLzwGif).isValid, isFalse);

    // Malformed GCE (missing 0x00 terminator)
    final badGceGif = _minimalGif(10, 10, frames: 1);
    badGceGif[13 + 7] = 1;
    expect(HanassikStore.inspectImageBytes(badGceGif).isValid, isFalse);

    // Sub-block cap exceeded (> maxGifSubBlocks)
    final subBlockStorm = BytesBuilder()..add(ascii.encode('GIF89a'));
    final lsd = ByteData(7)
      ..setUint16(0, 10, Endian.little)
      ..setUint16(2, 10, Endian.little);
    subBlockStorm.add(lsd.buffer.asUint8List());
    final desc = ByteData(10)
      ..setUint8(0, 0x2C)
      ..setUint16(5, 10, Endian.little)
      ..setUint16(7, 10, Endian.little);
    subBlockStorm
      ..add(desc.buffer.asUint8List())
      ..addByte(2); // LZW min code size
    for (var i = 0; i <= HanassikStore.maxGifSubBlocks; i++) {
      subBlockStorm
        ..addByte(1)
        ..addByte(0x4C);
    }
    subBlockStorm
      ..addByte(0)
      ..addByte(0x3B);
    expect(
      HanassikStore.inspectImageBytes(subBlockStorm.takeBytes()).isValid,
      isFalse,
    );
  });

  test('validates canonical base64 and decoded length before decoding', () {
    expect(WorkAttachment.validatedDecodedLength('AA=='), 1);
    expect(WorkAttachment.validatedDecodedLength('AAA='), 2);
    expect(WorkAttachment.validatedDecodedLength('AAAA'), 3);

    // Rejects malformed / non-canonical encodings
    expect(WorkAttachment.validatedDecodedLength(''), isNull);
    expect(WorkAttachment.validatedDecodedLength('AAA'), isNull);
    expect(WorkAttachment.validatedDecodedLength('AA =='), isNull);
    expect(WorkAttachment.validatedDecodedLength('AA\n=='), isNull);
    expect(WorkAttachment.validatedDecodedLength('AA-_'), isNull);
    expect(WorkAttachment.validatedDecodedLength('AA=A'), isNull);
    expect(WorkAttachment.validatedDecodedLength('A==='), isNull);
    expect(WorkAttachment.validatedDecodedLength('AB=='), isNull);
    expect(WorkAttachment.validatedDecodedLength('AAB='), isNull);

    // Boundary: maxAttachmentBytes = 2 MiB (2097152 % 3 == 2 -> 1 '=' padding)
    final oneByteTooLarge = 'A' * HanassikStore.maxAttachmentEncodedLength;
    expect(
      WorkAttachment.validatedDecodedLength(
        oneByteTooLarge,
        maxDecodedBytes: HanassikStore.maxAttachmentBytes,
      ),
      isNull,
    );
    expect(HanassikStore.tryDecodeAttachmentBase64(oneByteTooLarge), isNull);

    final exactMax = '${'A' * (HanassikStore.maxAttachmentEncodedLength - 1)}=';
    expect(
      WorkAttachment.validatedDecodedLength(
        exactMax,
        maxDecodedBytes: HanassikStore.maxAttachmentBytes,
      ),
      HanassikStore.maxAttachmentBytes,
    );

    final nonCanonicalAttachment = WorkAttachment(
      id: 'bad-b64',
      name: 'bad.txt',
      dataBase64: 'AB==',
    );
    expect(() => nonCanonicalAttachment.byteLength, throwsFormatException);
    expect(() => nonCanonicalAttachment.bytes, throwsFormatException);

    final validAttachment = WorkAttachment(
      id: 'ok-b64',
      name: 'ok.txt',
      dataBase64: 'AA==',
    );
    expect(validAttachment.byteLength, 1);
    expect(validAttachment.bytes, Uint8List.fromList([0]));
  });

  test(
      'prevents duplicate ID shadowing across invalid entries and repairs run/attachment state',
      () async {
    final bigValidPng = base64Encode(_minimalPng(4000, 4000));
    SharedPreferences.setMockInitialValues({
      _templatesKey: jsonEncode([
        {
          'id': 'keep-tpl',
          'title': '   ', // invalid template attempting to shadow keep-tpl
          'steps': ['단계'],
        },
        {
          'id': 'keep-tpl',
          'title': '유효 템플릿',
          'steps': ['단계'],
        },
        {
          'id': 'keep-tpl', // duplicate valid template ID must be reassigned
          'title': '중복 템플릿',
          'steps': ['단계'],
        },
      ]),
      _runsKey: jsonEncode([
        {
          'id': 'keep-run',
          'templateTitle': '', // invalid run attempting to shadow keep-run
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T10:00:00.000Z',
        },
        {
          'id': 'keep-run',
          'title': '진행 업무',
          'templateTitle': '유효 템플릿',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T10:00:00.000Z',
          'endedAt': '2026-06-24T11:00:00.000Z', // invalid on incomplete run
          'attachments': [
            {
              'id': 'keep-att',
              'name': 'broken.txt',
              'dataBase64':
                  'AB==', // non-canonical base64 attempting to shadow keep-att
            },
            {
              'id': 'keep-att',
              'name': '  valid.txt  ',
              'dataBase64': '  AA==  ',
              'mimeType': 123, // corrupt non-string mimeType
            },
            {
              'id': 'img-1',
              'name': 'a.png',
              'dataBase64': bigValidPng,
              'mimeType': 'image/png',
            },
            {
              'id': 'img-2',
              'name': 'b.png',
              'dataBase64': bigValidPng,
              'mimeType': 'image/png',
            },
            {
              'id': 'after-budget',
              'name': 'over-budget.png',
              'dataBase64': _oneByOnePngBase64,
              'mimeType': 'image/png',
            },
            {
              'id': 'after-budget',
              'name': 'note.txt',
              'dataBase64': 'AA==',
              'mimeType': 'text/plain',
            },
          ],
        },
        {
          'id': 'done-run',
          'title': '완료 업무',
          'templateTitle': '유효 템플릿',
          'steps': ['확인'],
          'checked': [true],
          'startedAt': '2026-06-24T10:00:00.000Z',
          'endedAt': '2026-06-24T09:00:00.000Z', // before startedAt -> clamped
        },
      ]),
    });

    final store = await HanassikStore.load();
    expect(store.recoveredFromStorage, isTrue);

    expect(store.templates, hasLength(2));
    expect(store.templates[0].id, 'keep-tpl');
    expect(store.templates[1].id, isNot('keep-tpl'));

    expect(store.runs, hasLength(2));
    final activeRun = store.runs[0];
    expect(activeRun.id, 'keep-run');
    expect(activeRun.endedAt, isNull);
    expect(
      activeRun.attachments.map((a) => a.id),
      ['keep-att', 'img-1', 'img-2', 'after-budget'],
    );
    expect(activeRun.attachments[0].name, 'valid.txt');
    expect(activeRun.attachments[0].dataBase64, 'AA==');
    expect(activeRun.attachments[0].mimeType, isNull);

    final doneRun = store.runs[1];
    expect(doneRun.endedAt, DateTime.parse('2026-06-24T10:00:00.000Z'));

    // WorkRun.fromJson safely ignores non-string-keyed maps and deduplicates IDs
    final parsedRun = WorkRun.fromJson({
      'id': 'direct',
      'templateTitle': '직접 파싱',
      'steps': ['확인'],
      'checked': [false],
      'startedAt': '2026-06-24T10:00:00.000Z',
      'endedAt': '2026-06-24T11:00:00.000Z',
      'attachments': [
        {1: 'non-string-key'},
        {'id': 'bad-b64', 'name': 'broken.txt', 'dataBase64': 'AB=='},
        {'id': 'dup', 'name': 'first.txt', 'dataBase64': 'AA=='},
        {'id': 'dup', 'name': 'second.txt', 'dataBase64': 'AA=='},
      ],
    });
    expect(parsedRun.endedAt, isNull);
    expect(parsedRun.attachments, hasLength(1));
    expect(parsedRun.attachments.single.name, 'first.txt');

    final clampedDoneRun = WorkRun.fromJson({
      'id': 'clamped',
      'templateTitle': '종료 보정',
      'steps': ['확인'],
      'checked': [true],
      'startedAt': '2026-06-24T10:00:00.000Z',
      'endedAt': '2026-06-24T09:00:00.000Z',
    });
    expect(clampedDoneRun.endedAt, DateTime.parse('2026-06-24T10:00:00.000Z'));
  });

  test(
      'enforces serialized payload budget before setString and recovers oversized web storage',
      () async {
    expect(HanassikStore.utf8ByteLength('abc'), utf8.encode('abc').length);
    expect(
      HanassikStore.utf8ByteLength('하나씩😀'),
      utf8.encode('하나씩😀').length,
    );

    final basePrefs = await SharedPreferences.getInstance();
    final spyPrefs = _SpySharedPreferences(basePrefs);
    final webStore = HanassikStore(
      spyPrefs,
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );

    await webStore.startRun(
      WorkTemplate(id: 'web-run', title: '웹 저장소 테스트', steps: ['확인']),
    );
    final runId = webStore.runs.single.id;
    final twoMiBBase64 = base64Encode(Uint8List(2 * 1024 * 1024));

    final firstSaved = await webStore.addAttachments(runId, [
      WorkAttachment(
        id: 'att-1',
        name: 'first.bin',
        dataBase64: twoMiBBase64,
      ),
    ]);
    expect(firstSaved, isTrue);

    final callsBeforeRejected = spyPrefs.setStringCalls;
    final secondSaved = await webStore.addAttachments(runId, [
      WorkAttachment(
        id: 'att-2',
        name: 'second.bin',
        dataBase64: twoMiBBase64,
      ),
    ]);
    expect(secondSaved, isFalse);
    expect(spyPrefs.setStringCalls, callsBeforeRejected);
    expect(webStore.runs.single.attachments, hasLength(1));

    // Combined templates + runs budget rejects growth before setString,
    // rolls back memory, and still permits shrinking/deleting items.
    SharedPreferences.setMockInitialValues({});
    final tightBasePrefs = await SharedPreferences.getInstance();
    final tightSpyPrefs = _SpySharedPreferences(tightBasePrefs);
    final tightStore = HanassikStore(
      tightSpyPrefs,
      maxTotalStorageBytes: 512,
    );
    await tightStore.addTemplate('짧은 템플릿', ['단계 1']);
    final persistedBefore = tightBasePrefs.getString(_templatesKey);
    final writesBefore = tightSpyPrefs.setStringCalls;

    await expectLater(
      tightStore.addTemplate(
        _repeat('가', 60),
        [_repeat('나', 120), _repeat('다', 120)],
      ),
      throwsStateError,
    );
    expect(tightSpyPrefs.setStringCalls, writesBefore);
    expect(tightStore.templates, hasLength(1));
    expect(tightBasePrefs.getString(_templatesKey), persistedBefore);

    // Load under web 4 MiB budget trims excess legacy attachments cleanly.
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        for (var i = 0; i < 3; i++)
          {
            'id': 'legacy-$i',
            'templateTitle': '웹 복구 $i',
            'steps': ['확인'],
            'checked': [false],
            'startedAt': '2026-06-24T00:00:00.000Z',
            'attachments': [
              {
                'id': 'legacy-att-$i',
                'name': 'blob-$i.bin',
                'dataBase64': twoMiBBase64,
              },
            ],
          },
      ]),
    });

    final recoveredWebStore = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    final reloadedPrefs = await SharedPreferences.getInstance();
    final savedRunsJson = reloadedPrefs.getString(_runsKey)!;

    expect(recoveredWebStore.recoveredFromStorage, isTrue);
    expect(recoveredWebStore.runs, hasLength(3));
    expect(
      HanassikStore.utf8ByteLength(savedRunsJson),
      lessThanOrEqualTo(HanassikStore.maxWebTotalStorageBytes),
    );
    expect(recoveredWebStore.runs[0].attachments, hasLength(1));
    expect(recoveredWebStore.runs[1].attachments, isEmpty);
    expect(recoveredWebStore.runs[2].attachments, isEmpty);

    // Deleting/shrinking still works even if storage already exceeds budget.
    final alreadyOverBasePrefs = await SharedPreferences.getInstance();
    await alreadyOverBasePrefs.setString(
      _runsKey,
      jsonEncode([
        WorkRun(
          id: 'over-1',
          title: '초과 1',
          templateTitle: '초과 1',
          steps: const ['확인'],
          checked: const [false],
          startedAt: DateTime(2026, 6, 24),
          attachments: [
            WorkAttachment(
              id: 'a1',
              name: 'a1.txt',
              dataBase64: base64Encode(Uint8List(300)),
            ),
            WorkAttachment(
              id: 'a2',
              name: 'a2.txt',
              dataBase64: base64Encode(Uint8List(300)),
            ),
          ],
        ).toJson(),
      ]),
    );
    final shrinkingStore = HanassikStore(
      alreadyOverBasePrefs,
      maxTotalStorageBytes: 700,
    );
    shrinkingStore.runs.add(
      WorkRun(
        id: 'over-1',
        title: '초과 1',
        templateTitle: '초과 1',
        steps: const ['확인'],
        checked: const [false],
        startedAt: DateTime(2026, 6, 24),
        attachments: [
          WorkAttachment(
            id: 'a1',
            name: 'a1.txt',
            dataBase64: base64Encode(Uint8List(300)),
          ),
          WorkAttachment(
            id: 'a2',
            name: 'a2.txt',
            dataBase64: base64Encode(Uint8List(300)),
          ),
        ],
      ),
    );
    expect(await shrinkingStore.removeAttachment('over-1', 'a2'), isTrue);
    expect(shrinkingStore.runs.single.attachments, hasLength(1));
  });

  test(
      'preserves atomic rollback on storage failure and serializes concurrent mutations',
      () async {
    final basePrefs = await SharedPreferences.getInstance();
    final spyPrefs = _SpySharedPreferences(basePrefs);
    final store = HanassikStore(spyPrefs);

    await store.addTemplate('원본 템플릿', ['단계 1', '단계 2', '단계 3']);
    final template = store.templates.single;
    await store.startRun(template);
    final runId = store.runs.single.id;

    // 1. Storage write exception rolls back memory atomically and leaves queue usable.
    spyPrefs.throwOnSetString = StateError('QuotaExceededError');
    await expectLater(
      store.updateRunDetails(runId, title: '실패할 수정', note: '메모'),
      throwsStateError,
    );
    expect(store.runs.single.title, '원본 템플릿');
    expect(store.runs.single.note, isEmpty);

    // 2. setString returning false also rolls back atomically.
    spyPrefs
      ..throwOnSetString = null
      ..failSetString = true;
    await expectLater(
      store.updateTemplate(template.id, '실패할 템플릿', ['단계']),
      throwsStateError,
    );
    expect(store.templates.single.title, '원본 템플릿');

    // 3. setBool failure after setString succeeds does not desync memory from disk.
    spyPrefs
      ..failSetString = false
      ..throwOnSetBool = StateError('flag failed');
    final updated = await store.updateTemplate(template.id, '성공 템플릿', ['단계 1']);
    expect(updated, isTrue);
    expect(store.templates.single.title, '성공 템플릿');

    // 4. Concurrent mutations under delayed persistence preserve all updates.
    spyPrefs
      ..throwOnSetBool = null
      ..setStringDelay = const Duration(milliseconds: 10);
    await Future.wait([
      store.toggleStep(runId, 0, true),
      store.toggleStep(runId, 1, true),
      store.toggleStep(runId, 2, true),
    ]);
    expect(store.runs.single.checked, [true, true, true]);
    expect(store.runs.single.isDone, isTrue);
    final persistedRuns = jsonDecode(basePrefs.getString(_runsKey)!) as List;
    expect(
      (persistedRuns.single as Map<String, dynamic>)['checked'],
      [true, true, true],
    );
  });

  test(
      'bounds oversized raw text/filename/MIME sanitization and freezes model lists',
      () async {
    final hugeNullPrefix = '${'\x00' * 20000}정상제목';
    expect(
      HanassikStore.sanitizeSingleLineText(
        hugeNullPrefix,
        maxLength: HanassikStore.maxTitleLength,
      ),
      isEmpty,
    );
    expect(
      HanassikStore.sanitizeSingleLineText(
        '제목\u0085\u2028\u2029\u202E끝',
        maxLength: HanassikStore.maxTitleLength,
      ),
      '제목끝',
    );
    // Preserves surrogate pairs without splitting at maxLength boundary
    final emojiBoundary = '${'a' * 79}😀';
    expect(
      HanassikStore.sanitizeSingleLineText(
        emojiBoundary,
        maxLength: HanassikStore.maxTitleLength,
      ),
      'a' * 79,
    );
    expect(
      HanassikStore.sanitizeAttachmentName('${'/' * 50000}report\u2028.pdf'),
      'report.pdf',
    );

    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    expect(await store.addTemplate('\u202E\x00', ['단계']), isFalse);
    expect(store.templates, isEmpty);

    // Oversized raw MIME type in storage is stripped cleanly without DoS
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'mime-bound',
          'templateTitle': '테스트',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'long-mime',
              'name': 'note.txt',
              'dataBase64': 'AA==',
              'mimeType': 'text/${'x' * 1000}',
            },
          ],
        },
      ]),
    });
    final loaded = await HanassikStore.load();
    expect(loaded.recoveredFromStorage, isTrue);
    expect(loaded.runs.single.attachments.single.mimeType, isNull);

    // Model step/checked lists are unmodifiable snapshots
    final mutableSteps = ['하나'];
    final mutableChecked = [false];
    final tpl = WorkTemplate(id: 't1', title: '템플릿', steps: mutableSteps);
    final run = WorkRun(
      id: 'r1',
      title: '실행',
      templateTitle: '템플릿',
      steps: mutableSteps,
      checked: mutableChecked,
      startedAt: DateTime(2026, 6, 24),
    );
    mutableSteps.add('둘');
    mutableChecked.add(true);
    expect(tpl.steps, ['하나']);
    expect(run.steps, ['하나']);
    expect(run.checked, [false]);
    expect(() => tpl.steps.add('x'), throwsUnsupportedError);
    expect(() => run.steps.add('x'), throwsUnsupportedError);
    expect(() => run.checked.add(true), throwsUnsupportedError);
  });

  test(
      'recovers from wrong-typed SharedPreferences entries without throwing TypeError',
      () async {
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': 'not-a-bool',
      _templatesKey: 12345,
      _runsKey: true,
    });

    final store = await HanassikStore.load();
    final preferences = await SharedPreferences.getInstance();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, isEmpty);
    expect(store.runs, isEmpty);
    expect(preferences.getString(_templatesKey), '[]');
    expect(preferences.getString(_runsKey), '[]');
    expect(preferences.getBool('hanassik.hasSeededDefaults'), isTrue);

    expect(await store.addTemplate('복구 후 템플릿', ['확인']), isTrue);
    expect(store.templates, hasLength(1));
  });

  test(
      'recovers dual-key budget conflicts and default seeding when runs fill storage',
      () async {
    final twoMiBBase64 = base64Encode(Uint8List(2 * 1024 * 1024));
    final oversizedRuns = jsonEncode([
      for (var i = 0; i < 3; i++)
        {
          'id': 'run-$i',
          'templateTitle': '초과 업무 $i',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'att-$i',
              'name': 'blob-$i.bin',
              'dataBase64': twoMiBBase64,
            },
          ],
        },
    ]);

    // 1. Empty malformed templates (0 bytes -> 2 bytes "[]") + oversized runs
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: '',
      _runsKey: oversizedRuns,
    });
    final emptyTplStore = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    expect(emptyTplStore.recoveredFromStorage, isTrue);
    expect(emptyTplStore.templates, isEmpty);
    expect(emptyTplStore.runs, hasLength(3));

    // 2. Template growing on ID regeneration + oversized runs under web budget
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: jsonEncode([
        {
          'id': '',
          'title': '아이디 생성',
          'steps': ['단계']
        },
      ]),
      _runsKey: oversizedRuns,
    });
    final grownTplStore = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    expect(grownTplStore.recoveredFromStorage, isTrue);
    expect(grownTplStore.templates, hasLength(1));
    expect(grownTplStore.templates.single.id, isNotEmpty);

    // 3. Default template seeding when runs already exceed total budget
    SharedPreferences.setMockInitialValues({
      _runsKey: oversizedRuns,
    });
    final seededStore = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    expect(seededStore.recoveredFromStorage, isTrue);
    expect(seededStore.templates, hasLength(1));
    expect(seededStore.templates.single.title, '신규 고객 온보딩');
    final prefsAfterSeed = await SharedPreferences.getInstance();
    final combinedBytes =
        HanassikStore.utf8ByteLength(prefsAfterSeed.getString(_templatesKey)!) +
            HanassikStore.utf8ByteLength(prefsAfterSeed.getString(_runsKey)!);
    expect(
      combinedBytes,
      lessThanOrEqualTo(HanassikStore.maxWebTotalStorageBytes),
    );
  });

  test(
      'compacts bloated raw JSON with whitespace or unknown fields so writes are not blocked',
      () async {
    // 1. Unknown field smuggling oversized payload in runs
    final bloatedRuns = jsonEncode([
      {
        'id': 'r1',
        'title': '정상 업무',
        'templateTitle': '정상 업무',
        'note': '',
        'steps': ['확인'],
        'checked': [false],
        'attachments': [
          {
            'id': 'a1',
            'name': 'note.txt',
            'dataBase64': 'AA==',
            'mimeType': 'text/plain',
            'smuggled': 'x' * 1000,
          },
        ],
        'startedAt': '2026-06-24T00:00:00.000Z',
        'endedAt': null,
        'junk': 'A' * (HanassikStore.maxWebTotalStorageBytes + 10000),
      },
    ]);
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: '[]',
      _runsKey: bloatedRuns,
    });

    final store = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    final prefs = await SharedPreferences.getInstance();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs, hasLength(1));
    expect(prefs.getString(_runsKey), isNot(contains('junk')));
    expect(prefs.getString(_runsKey), isNot(contains('smuggled')));
    expect(await store.addTemplate('새 템플릿', ['단계']), isTrue);

    // 2. Oversized whitespace-padded empty runs array
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: '[]',
      _runsKey: '[${' ' * (HanassikStore.maxWebTotalStorageBytes + 1000)}]',
    });

    final paddedStore = await HanassikStore.load(
      maxTotalStorageBytes: HanassikStore.maxWebTotalStorageBytes,
    );
    final paddedPrefs = await SharedPreferences.getInstance();

    expect(paddedStore.recoveredFromStorage, isTrue);
    expect(paddedPrefs.getString(_runsKey), '[]');
    expect(await paddedStore.addTemplate('공백 복구 후 템플릿', ['단계']), isTrue);
  });

  test('load preserves normal runs without notes without false recovery notice',
      () async {
    final store = await HanassikStore.load();
    await store.startRun(store.templates.first);
    await store.startRun(
      store.templates.first,
      title: '메모 있는 업무',
      note: '정상 메모',
    );
    await store.toggleStep(store.runs.first.id, 0, true);

    final reloaded = await HanassikStore.load();

    expect(reloaded.recoveredFromStorage, isFalse);
    expect(reloaded.runs, hasLength(2));
    expect(reloaded.runs[1].note, '');
    expect(reloaded.runs[0].note, '정상 메모');
  });

  test('failed mutation does not poison subsequent queued mutations', () async {
    final inner = await SharedPreferences.getInstance();
    final spy = _SpySharedPreferences(inner);
    final store = HanassikStore(spy);
    await store.startRun(
      WorkTemplate(id: 't1', title: '오류 복구', steps: ['1', '2']),
    );
    final runId = store.runs.single.id;

    spy.failSetString = true;
    final first = store.toggleStep(runId, 0, true);
    await expectLater(first, throwsStateError);
    spy.failSetString = false;
    await store.toggleStep(runId, 1, true);

    expect(store.runs.single.checked, [false, true]);
  });

  test('addAttachments clears whitespace-only mimeType to null', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 't1', title: '첨부', steps: ['확인']),
    );

    final saved = await store.addAttachments(store.runs.single.id, [
      WorkAttachment(
        id: 'att1',
        name: 'file.bin',
        dataBase64: base64Encode([1, 2, 3]),
        mimeType: '   ',
      ),
    ]);

    expect(saved, isTrue);
    expect(store.runs.single.attachments.single.mimeType, isNull);
    expect(
      WorkAttachment(
        id: 'a',
        name: 'a.png',
        dataBase64: 'AQ==',
        mimeType: 'image/png',
      ).copyWith(clearMimeType: true).mimeType,
      isNull,
    );
  });

  test('truncating text preserves valid UTF-16 pairs and trims trailing space',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    final titleWithBoundaryEmoji =
        '${'a' * (HanassikStore.maxTitleLength - 1)}😀';
    final stepWithBoundarySpace =
        '${'a' * (HanassikStore.maxStepLength - 1)} x';

    final saved = await store.addTemplate(
      titleWithBoundaryEmoji,
      [stepWithBoundarySpace],
    );

    expect(saved, isTrue);
    final storedTitle = store.templates.single.title;
    final lastUnit = storedTitle.codeUnitAt(storedTitle.length - 1);
    expect(lastUnit >= 0xD800 && lastUnit <= 0xDBFF, isFalse);
    expect(storedTitle.length, lessThanOrEqualTo(HanassikStore.maxTitleLength));

    final storedStep = store.templates.single.steps.single;
    expect(storedStep, storedStep.trim());
    expect(storedStep.length, lessThanOrEqualTo(HanassikStore.maxStepLength));

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
  });

  test(
      'addAttachments rejects truncated dot names and preserves UTF-16 safety across reloads',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 't1', title: '첨부', steps: ['확인']),
    );

    final rejected = await store.addAttachments(store.runs.single.id, [
      WorkAttachment(
        id: 'dot-space',
        name: '..${' ' * (HanassikStore.maxAttachmentNameLength - 2)}x.txt',
        dataBase64: base64Encode([1, 2, 3]),
      ),
    ]);
    expect(rejected, isFalse);

    final saved = await store.addAttachments(store.runs.single.id, [
      WorkAttachment(
        id: 'emoji-name',
        name: '${'a' * (HanassikStore.maxAttachmentNameLength - 1)}😀.png',
        dataBase64: base64Encode([4, 5, 6]),
      ),
    ]);
    expect(saved, isTrue);

    final storedName = store.runs.single.attachments.single.name;
    final lastUnit = storedName.codeUnitAt(storedName.length - 1);
    expect(lastUnit >= 0xD800 && lastUnit <= 0xDBFF, isFalse);

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
    expect(reloaded.runs.single.attachments.single.name, storedName);
  });

  test('load does not let invalid runs or attachments pollute valid IDs',
      () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'run-1',
          'templateTitle': '',
          'steps': [],
        },
        {
          'id': 'run-1',
          'title': '정상 업무',
          'templateTitle': '정상 업무',
          'note': '',
          'steps': ['단계'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'att-1',
              'name': 'broken.bin',
              'dataBase64': 'not-valid-base64!!!',
            },
            {
              'id': 'att-1',
              'name': 'valid.txt',
              'dataBase64': base64Encode([1, 2, 3]),
            },
          ],
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs.single.id, 'run-1');
    expect(store.runs.single.attachments.single.id, 'att-1');
  });

  test('load flags wrong-typed attachment mimeType as recovered and cleans it',
      () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'run-1',
          'title': '업무',
          'templateTitle': '업무',
          'note': '',
          'steps': ['단계'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'att-1',
              'name': 'valid.txt',
              'dataBase64': base64Encode([1, 2, 3]),
              'mimeType': 12345,
            },
          ],
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs.single.attachments.single.mimeType, isNull);

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
  });

  test(
      'compacts many runs and attachments linearly to fit tight storage budget',
      () async {
    final payload = base64Encode(List<int>.filled(1024, 65));
    final rawRuns = [
      for (var r = 0; r < 20; r++)
        {
          'id': 'run-$r',
          'title': '업무 $r',
          'templateTitle': '템플릿 $r',
          'note': '',
          'steps': ['단계 1'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            for (var a = 0; a < 5; a++)
              {
                'id': 'att-$r-$a',
                'name': 'file-$r-$a.txt',
                'dataBase64': payload,
                'mimeType': 'text/plain',
              },
          ],
        },
    ];
    const tightBudget = 12 * 1024;
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: '[]',
      _runsKey: jsonEncode(rawRuns),
    });

    final store = await HanassikStore.load(maxTotalStorageBytes: tightBudget);
    final prefs = await SharedPreferences.getInstance();
    final storedRuns = prefs.getString(_runsKey)!;

    expect(store.recoveredFromStorage, isTrue);
    expect(HanassikStore.utf8ByteLength(storedRuns) + 2,
        lessThanOrEqualTo(tightBudget));
    expect(store.runs, isNotEmpty);
    expect(store.runs.first.id, 'run-0');
    expect(store.runs.first.attachments, isNotEmpty);
    expect(store.runs.last.attachments, isEmpty);

    final reloaded =
        await HanassikStore.load(maxTotalStorageBytes: tightBudget);
    expect(reloaded.recoveredFromStorage, isFalse);
    expect(reloaded.runs.length, store.runs.length);
  });

  test(
      'WorkAttachment null and omitted mimeType round-trip and reload without false recovery',
      () async {
    final encoded = base64Encode([1, 2, 3]);
    final created = WorkAttachment(
      id: 'att-null',
      name: 'note.bin',
      dataBase64: encoded,
    );
    final serialized = created.toJson();
    expect(serialized.containsKey('mimeType'), isTrue);
    expect(serialized['mimeType'], isNull);

    expect(WorkAttachment.fromJson(serialized).mimeType, isNull);
    final legacyJson = Map<String, dynamic>.from(serialized)
      ..remove('mimeType');
    expect(WorkAttachment.fromJson(legacyJson).mimeType, isNull);

    final store = await HanassikStore.load();
    await store.startRun(
      WorkTemplate(id: 't-null', title: '널 MIME 테스트', steps: ['확인']),
    );
    final added = await store.addAttachments(store.runs.single.id, [created]);
    expect(added, isTrue);

    final prefs = await SharedPreferences.getInstance();
    final savedRuns = jsonDecode(prefs.getString(_runsKey)!) as List;
    final savedAttachments = savedRuns.single['attachments'] as List;
    expect(savedAttachments.single.containsKey('mimeType'), isTrue);
    expect(savedAttachments.single['mimeType'], isNull);

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
    expect(reloaded.runs.single.attachments.single.mimeType, isNull);

    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      'hanassik.hasSeededDefaults': true,
      _runsKey: jsonEncode([
        {
          'id': 'legacy-run',
          'title': '레거시 업무',
          'templateTitle': '레거시 업무',
          'note': '',
          'steps': ['단계'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'legacy-att',
              'name': 'legacy.bin',
              'dataBase64': encoded,
            },
          ],
        },
      ]),
    });

    final legacyStore = await HanassikStore.load();
    expect(legacyStore.recoveredFromStorage, isFalse);
    expect(legacyStore.runs.single.attachments.single.id, 'legacy-att');
    expect(legacyStore.runs.single.attachments.single.mimeType, isNull);
  });

  test('addAttachments returns false when target run is missing', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 't1', title: '존재 업무', steps: ['확인']),
    );

    final saved = await store.addAttachments('missing-run-id', [
      WorkAttachment(
        id: 'att1',
        name: 'file.txt',
        dataBase64: base64Encode([1, 2, 3]),
      ),
    ]);

    expect(saved, isFalse);
    expect(store.runs.single.attachments, isEmpty);
  });

  test(
      'load preserves genuine legacy HEIC attachments as files while rejecting spoofed HEIC',
      () async {
    final standardHeic = _minimalIsoBmffHeic(
      majorBrand: 'heic',
      compatibleBrands: const ['mif1'],
    );
    final compatMif1Heic = _minimalIsoBmffHeic(
      majorBrand: 'iso6',
      compatibleBrands: const ['mif1'],
      useUnboundedBoxSize: true,
    );
    final extendedSizeHeic = _minimalIsoBmffHeic(
      majorBrand: 'heix',
      compatibleBrands: const ['heic'],
      useExtendedBoxSize: true,
    );
    final truncatedHeic = Uint8List.fromList([
      0, 0, 0, 24, // declares 24 bytes, only 16 provided
      ...ascii.encode('ftypheic'),
      0, 0, 0, 0,
    ]);
    final invalidSmallBoxHeic = Uint8List.fromList([
      0, 0, 0, 8, // invalid boxSize in 2..11
      ...ascii.encode('ftypheic'),
      0, 0, 0, 0,
    ]);
    final invalidExtendedSizeHeic = Uint8List.fromList([
      0, 0, 0, 1,
      ...ascii.encode('ftyp'),
      0, 0, 0, 0, 0, 0, 0, 16, // < 20
      ...ascii.encode('heic'),
    ]);

    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'heic-run',
          'title': '레거시 HEIC',
          'templateTitle': '레거시 HEIC',
          'note': '',
          'steps': ['확인'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'attachments': [
            {
              'id': 'legacy-heic',
              'name': 'photo.heic',
              'dataBase64': base64Encode(standardHeic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'legacy-mif1',
              'name': 'compat.heic',
              'dataBase64': base64Encode(compatMif1Heic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'legacy-ext64',
              'name': 'ext64.heic',
              'dataBase64': base64Encode(extendedSizeHeic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'spoofed-heic',
              'name': 'fake.heic',
              'dataBase64': base64Encode(utf8.encode('not-heic-payload')),
              'mimeType': 'image/heic',
            },
            {
              'id': 'truncated-heic',
              'name': 'trunc.heic',
              'dataBase64': base64Encode(truncatedHeic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'bad-box-heic',
              'name': 'badbox.heic',
              'dataBase64': base64Encode(invalidSmallBoxHeic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'bad-ext-heic',
              'name': 'badext.heic',
              'dataBase64': base64Encode(invalidExtendedSizeHeic),
              'mimeType': 'image/heic',
            },
            {
              'id': 'wrong-mime-heic',
              'name': 'wrong.png',
              'dataBase64': base64Encode(standardHeic),
              'mimeType': 'image/png',
            },
          ],
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(
      store.runs.single.attachments.map((a) => a.id),
      ['legacy-heic', 'legacy-mif1', 'legacy-ext64'],
    );
    for (final attachment in store.runs.single.attachments) {
      expect(attachment.mimeType, isNull);
    }

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
    expect(
      reloaded.runs.single.attachments.map((a) => a.id),
      ['legacy-heic', 'legacy-mif1', 'legacy-ext64'],
    );
  });

  test('inspectImageBytes accepts WebP VP8X with odd final top-level chunk',
      () {
    final oddFinalVp8x = _minimalVp8xStillWithOddFinalChunk(16, 12);
    final inspection = HanassikStore.inspectImageBytes(oddFinalVp8x);

    expect(inspection.isValid, isTrue);
    expect(inspection.mimeType, 'image/webp');
    expect(inspection.width, 16);
    expect(inspection.height, 12);

    final truncated = oddFinalVp8x.sublist(0, oddFinalVp8x.length - 1);
    expect(HanassikStore.inspectImageBytes(truncated).isValid, isFalse);
  });

  test(
      'load recovers partial wrong-typed templates key while preserving valid runs',
      () async {
    SharedPreferences.setMockInitialValues({
      'hanassik.hasSeededDefaults': true,
      _templatesKey: 42,
      _runsKey: jsonEncode([
        {
          'id': 'valid-run',
          'title': '유지할 업무',
          'templateTitle': '유지할 업무',
          'note': '중요 메모',
          'steps': ['단계 1'],
          'checked': [false],
          'startedAt': '2026-06-24T00:00:00.000Z',
        },
      ]),
    });

    final store = await HanassikStore.load();
    final preferences = await SharedPreferences.getInstance();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, isEmpty);
    expect(store.runs, hasLength(1));
    expect(store.runs.single.id, 'valid-run');
    expect(store.runs.single.note, '중요 메모');
    expect(preferences.getString(_templatesKey), '[]');

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
    expect(reloaded.runs, hasLength(1));
    expect(reloaded.runs.single.id, 'valid-run');
  });

  test(
      'in-flight concurrently queued rejected write leaves next queued edit usable',
      () async {
    final basePrefs = await SharedPreferences.getInstance();
    final spyPrefs = _SpySharedPreferences(basePrefs);
    final store = HanassikStore(spyPrefs);

    await store.startRun(
      WorkTemplate(id: 't1', title: '초기 업무', steps: ['확인']),
    );
    final runId = store.runs.single.id;

    spyPrefs
      ..setStringDelay = const Duration(milliseconds: 10)
      ..failNextSetStringCalls = 1;

    final firstEdit = store.updateRunDetails(
      runId,
      title: '실패할 제목',
      note: '실패 메모',
    );
    final secondEdit = store.updateRunDetails(
      runId,
      title: '성공할 제목',
      note: '성공 메모',
    );

    await expectLater(firstEdit, throwsStateError);
    expect(await secondEdit, isTrue);
    expect(store.runs.single.title, '성공할 제목');
    expect(store.runs.single.note, '성공 메모');

    final persistedRuns = jsonDecode(basePrefs.getString(_runsKey)!) as List;
    final persisted = persistedRuns.single as Map<String, dynamic>;
    expect(persisted['title'], '성공할 제목');
    expect(persisted['note'], '성공 메모');
  });

  test('deleteRun handles success, missing ID, and write failure rollback',
      () async {
    final basePrefs = await SharedPreferences.getInstance();
    final spyPrefs = _SpySharedPreferences(basePrefs);
    final store = HanassikStore(spyPrefs);

    await store.startRun(
      WorkTemplate(id: 't1', title: '첫 업무', steps: ['확인']),
    );
    await store.startRun(
      WorkTemplate(id: 't2', title: '둘째 업무', steps: ['확인']),
    );
    final firstRunId = store.runs.first.id;
    final secondRunId = store.runs.last.id;

    var notifications = 0;
    store.addListener(() => notifications++);

    // Missing ID is a no-op and does not write or notify.
    final writesBeforeMissing = spyPrefs.setStringCalls;
    await store.deleteRun('missing-id');
    expect(store.runs, hasLength(2));
    expect(spyPrefs.setStringCalls, writesBeforeMissing);
    expect(notifications, 0);

    // Failed write preserves in-memory state and does not notify.
    spyPrefs.failSetString = true;
    await expectLater(store.deleteRun(firstRunId), throwsStateError);
    expect(store.runs, hasLength(2));
    expect(notifications, 0);

    // Successful delete removes run, persists, and notifies.
    spyPrefs.failSetString = false;
    await store.deleteRun(firstRunId);
    expect(store.runs.map((r) => r.id), [secondRunId]);
    expect(notifications, 1);
    final persistedRuns = jsonDecode(basePrefs.getString(_runsKey)!) as List;
    expect(persistedRuns, hasLength(1));
    expect((persistedRuns.single as Map<String, dynamic>)['id'], secondRunId);
  });

  test('dismissRecoveryNotice toggles once and ignores no-op calls', () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '{broken',
      _runsKey: '[]',
    });
    final store = await HanassikStore.load();
    expect(store.recoveredFromStorage, isTrue);

    var notifications = 0;
    store.addListener(() => notifications++);

    store.dismissRecoveryNotice();
    expect(store.recoveredFromStorage, isFalse);
    expect(notifications, 1);

    store.dismissRecoveryNotice();
    expect(store.recoveredFromStorage, isFalse);
    expect(notifications, 1);
  });

  test('toggleStep ignores missing runId and out-of-bounds indices', () async {
    final basePrefs = await SharedPreferences.getInstance();
    final spyPrefs = _SpySharedPreferences(basePrefs);
    final store = HanassikStore(spyPrefs);

    await store.startRun(
      WorkTemplate(id: 't1', title: '범위 검사', steps: ['단계 1', '단계 2']),
    );
    final runId = store.runs.single.id;

    var notifications = 0;
    store.addListener(() => notifications++);
    final writesBefore = spyPrefs.setStringCalls;

    await store.toggleStep('missing-run', 0, true);
    await store.toggleStep(runId, -1, true);
    await store.toggleStep(runId, 2, true);

    expect(store.runs.single.checked, [false, false]);
    expect(store.runs.single.endedAt, isNull);
    expect(spyPrefs.setStringCalls, writesBefore);
    expect(notifications, 0);
  });
}

class _SpySharedPreferences implements SharedPreferences {
  _SpySharedPreferences(this._inner);

  final SharedPreferences _inner;
  int setStringCalls = 0;
  bool failSetString = false;
  int failNextSetStringCalls = 0;
  Object? throwOnSetString;
  Object? throwOnSetBool;
  Duration setStringDelay = Duration.zero;

  @override
  Future<bool> setString(String key, String value) async {
    setStringCalls++;
    if (setStringDelay > Duration.zero) {
      await Future<void>.delayed(setStringDelay);
    }
    if (throwOnSetString != null) {
      throw throwOnSetString!;
    }
    if (failNextSetStringCalls > 0) {
      failNextSetStringCalls--;
      return false;
    }
    if (failSetString) {
      return false;
    }
    return _inner.setString(key, value);
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    if (throwOnSetBool != null) {
      throw throwOnSetBool!;
    }
    return _inner.setBool(key, value);
  }

  @override
  Object? get(String key) => _inner.get(key);

  @override
  String? getString(String key) => _inner.getString(key);

  @override
  bool? getBool(String key) => _inner.getBool(key);

  @override
  bool containsKey(String key) => _inner.containsKey(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _repeat(String value, int count) {
  return List<String>.filled(count, value).join();
}

Uint8List _minimalPng(int width, int height, {int? apngFrames}) {
  final builder = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = ByteData(13)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  _addPngChunk(builder, 'IHDR', ihdr.buffer.asUint8List());
  if (apngFrames != null) {
    final actl = ByteData(8)
      ..setUint32(0, apngFrames, Endian.big)
      ..setUint32(4, 0, Endian.big);
    _addPngChunk(builder, 'acTL', actl.buffer.asUint8List());
  }
  _addPngChunk(builder, 'IEND', const []);
  return builder.takeBytes();
}

void _addPngChunk(BytesBuilder builder, String type, List<int> data) {
  final header = ByteData(4)..setUint32(0, data.length, Endian.big);
  builder
    ..add(header.buffer.asUint8List())
    ..add(ascii.encode(type))
    ..add(data)
    ..add(const [0, 0, 0, 0]);
}

Uint8List _minimalJpeg(int width, int height) {
  final sof = ByteData(13)
    ..setUint8(0, 0xFF)
    ..setUint8(1, 0xC0)
    ..setUint16(2, 11, Endian.big)
    ..setUint8(4, 8)
    ..setUint16(5, height, Endian.big)
    ..setUint16(7, width, Endian.big)
    ..setUint8(9, 1)
    ..setUint8(10, 1)
    ..setUint8(11, 0x11)
    ..setUint8(12, 0);
  return Uint8List.fromList([
    0xFF,
    0xD8,
    ...sof.buffer.asUint8List(),
    0xFF,
    0xD9,
  ]);
}

Uint8List _minimalGif(
  int width,
  int height, {
  int frames = 1,
  int delayCs = 10,
}) {
  final builder = BytesBuilder()..add(ascii.encode('GIF89a'));
  final lsd = ByteData(7)
    ..setUint16(0, width, Endian.little)
    ..setUint16(2, height, Endian.little);
  builder.add(lsd.buffer.asUint8List());
  for (var i = 0; i < frames; i++) {
    final gce = ByteData(8)
      ..setUint8(0, 0x21)
      ..setUint8(1, 0xF9)
      ..setUint8(2, 4)
      ..setUint8(3, 0)
      ..setUint16(4, delayCs, Endian.little)
      ..setUint8(6, 0)
      ..setUint8(7, 0);
    builder.add(gce.buffer.asUint8List());
    final desc = ByteData(10)
      ..setUint8(0, 0x2C)
      ..setUint16(5, width, Endian.little)
      ..setUint16(7, height, Endian.little);
    builder
      ..add(desc.buffer.asUint8List())
      ..add(const [2, 2, 0x4C, 0x01, 0]);
  }
  builder.addByte(0x3B);
  return builder.takeBytes();
}

Uint8List _minimalWebpVp8l(int width, int height) {
  final bits = ((width - 1) & 0x3FFF) | (((height - 1) & 0x3FFF) << 14);
  final payload = ByteData(5)
    ..setUint8(0, 0x2F)
    ..setUint32(1, bits, Endian.little);
  final bytes = BytesBuilder()
    ..add(ascii.encode('RIFF'))
    ..add((ByteData(4)..setUint32(0, 17, Endian.little)).buffer.asUint8List())
    ..add(ascii.encode('WEBP'))
    ..add(ascii.encode('VP8L'))
    ..add((ByteData(4)..setUint32(0, 5, Endian.little)).buffer.asUint8List())
    ..add(payload.buffer.asUint8List());
  return bytes.takeBytes();
}

Uint8List _minimalAnimatedWebp(int width, int height, {required int frames}) {
  final body = BytesBuilder()
    ..add(ascii.encode('WEBP'))
    ..add(ascii.encode('VP8X'))
    ..add((ByteData(4)..setUint32(0, 10, Endian.little)).buffer.asUint8List())
    ..add([
      0x02,
      0,
      0,
      0,
      (width - 1) & 0xFF,
      ((width - 1) >> 8) & 0xFF,
      ((width - 1) >> 16) & 0xFF,
      (height - 1) & 0xFF,
      ((height - 1) >> 8) & 0xFF,
      ((height - 1) >> 16) & 0xFF,
    ]);
  for (var i = 0; i < frames; i++) {
    body
      ..add(ascii.encode('ANMF'))
      ..add((ByteData(4)..setUint32(0, 16, Endian.little)).buffer.asUint8List())
      ..add(List<int>.filled(16, 0));
  }
  final bodyBytes = body.takeBytes();
  return (BytesBuilder()
        ..add(ascii.encode('RIFF'))
        ..add(
          (ByteData(4)..setUint32(0, bodyBytes.length, Endian.little))
              .buffer
              .asUint8List(),
        )
        ..add(bodyBytes))
      .takeBytes();
}

Uint8List _animatedWebpWithInnerVp8l({
  required int canvasWidth,
  required int canvasHeight,
  required int frameWidth,
  required int frameHeight,
  required int innerWidth,
  required int innerHeight,
}) {
  final innerBits =
      ((innerWidth - 1) & 0x3FFF) | (((innerHeight - 1) & 0x3FFF) << 14);
  final vp8lPayload = ByteData(5)
    ..setUint8(0, 0x2F)
    ..setUint32(1, innerBits, Endian.little);
  final anmfPayload = BytesBuilder()
    ..add([
      0,
      0,
      0,
      0,
      0,
      0,
      (frameWidth - 1) & 0xFF,
      ((frameWidth - 1) >> 8) & 0xFF,
      ((frameWidth - 1) >> 16) & 0xFF,
      (frameHeight - 1) & 0xFF,
      ((frameHeight - 1) >> 8) & 0xFF,
      ((frameHeight - 1) >> 16) & 0xFF,
      10,
      0,
      0,
      0,
    ])
    ..add(ascii.encode('VP8L'))
    ..add((ByteData(4)..setUint32(0, 5, Endian.little)).buffer.asUint8List())
    ..add(vp8lPayload.buffer.asUint8List())
    ..addByte(0); // pad odd chunk length
  final anmfBytes = anmfPayload.takeBytes();
  final body = BytesBuilder()
    ..add(ascii.encode('WEBP'))
    ..add(ascii.encode('VP8X'))
    ..add((ByteData(4)..setUint32(0, 10, Endian.little)).buffer.asUint8List())
    ..add([
      0x02,
      0,
      0,
      0,
      (canvasWidth - 1) & 0xFF,
      ((canvasWidth - 1) >> 8) & 0xFF,
      ((canvasWidth - 1) >> 16) & 0xFF,
      (canvasHeight - 1) & 0xFF,
      ((canvasHeight - 1) >> 8) & 0xFF,
      ((canvasHeight - 1) >> 16) & 0xFF,
    ])
    ..add(ascii.encode('ANMF'))
    ..add(
      (ByteData(4)..setUint32(0, anmfBytes.length, Endian.little))
          .buffer
          .asUint8List(),
    )
    ..add(anmfBytes);
  final bodyBytes = body.takeBytes();
  return (BytesBuilder()
        ..add(ascii.encode('RIFF'))
        ..add(
          (ByteData(4)..setUint32(0, bodyBytes.length, Endian.little))
              .buffer
              .asUint8List(),
        )
        ..add(bodyBytes))
      .takeBytes();
}

Uint8List _minimalBmp(int width, int height) {
  final header = ByteData(54)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, 54, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little);
  return header.buffer.asUint8List();
}

Uint8List _minimalIsoBmffHeic({
  required String majorBrand,
  List<String> compatibleBrands = const [],
  bool useUnboundedBoxSize = false,
  bool useExtendedBoxSize = false,
}) {
  final body = BytesBuilder()
    ..add(ascii.encode(majorBrand))
    ..add(const [0, 0, 0, 0]);
  for (final brand in compatibleBrands) {
    body.add(ascii.encode(brand));
  }
  final bodyBytes = body.takeBytes();
  final builder = BytesBuilder();
  if (useExtendedBoxSize) {
    final totalSize = 16 + bodyBytes.length;
    builder
      ..add((ByteData(4)..setUint32(0, 1, Endian.big)).buffer.asUint8List())
      ..add(ascii.encode('ftyp'))
      ..add(
        (ByteData(8)
              ..setUint32(0, 0, Endian.big)
              ..setUint32(4, totalSize, Endian.big))
            .buffer
            .asUint8List(),
      )
      ..add(bodyBytes);
  } else {
    final boxSize = useUnboundedBoxSize ? 0 : 8 + bodyBytes.length;
    builder
      ..add(
        (ByteData(4)..setUint32(0, boxSize, Endian.big)).buffer.asUint8List(),
      )
      ..add(ascii.encode('ftyp'))
      ..add(bodyBytes);
  }
  return builder.takeBytes();
}

Uint8List _minimalVp8xStillWithOddFinalChunk(int width, int height) {
  final bits = ((width - 1) & 0x3FFF) | (((height - 1) & 0x3FFF) << 14);
  final vp8lPayload = ByteData(5)
    ..setUint8(0, 0x2F)
    ..setUint32(1, bits, Endian.little);
  final body = BytesBuilder()
    ..add(ascii.encode('WEBP'))
    ..add(ascii.encode('VP8X'))
    ..add((ByteData(4)..setUint32(0, 10, Endian.little)).buffer.asUint8List())
    ..add([
      0x00,
      0,
      0,
      0,
      (width - 1) & 0xFF,
      ((width - 1) >> 8) & 0xFF,
      ((width - 1) >> 16) & 0xFF,
      (height - 1) & 0xFF,
      ((height - 1) >> 8) & 0xFF,
      ((height - 1) >> 16) & 0xFF,
    ])
    ..add(ascii.encode('VP8L'))
    ..add((ByteData(4)..setUint32(0, 5, Endian.little)).buffer.asUint8List())
    ..add(vp8lPayload.buffer.asUint8List());
  final bodyBytes = body.takeBytes();
  return (BytesBuilder()
        ..add(ascii.encode('RIFF'))
        ..add(
          (ByteData(4)..setUint32(0, bodyBytes.length, Endian.little))
              .buffer
              .asUint8List(),
        )
        ..add(bodyBytes))
      .takeBytes();
}
