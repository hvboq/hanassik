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
