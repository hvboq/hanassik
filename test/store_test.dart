import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanassik/hanassik_store.dart';
import 'package:hanassik/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _templatesKey = 'hanassik.templates';
const _runsKey = 'hanassik.runs';

class _ControlledSharedPreferences extends Fake implements SharedPreferences {
  final Map<String, Object> _data = {};
  bool failNextStringWrite = false;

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
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    if (failNextStringWrite) {
      failNextStringWrite = false;
      return false;
    }
    _data[key] = value;
    return true;
  }
}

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
          dataBase64: base64Encode([1, 2, 3]),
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
              'dataBase64': base64Encode([1, 2, 3]),
              'mimeType': 'image/jpeg',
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

  test(
      'load recovers from wrong-typed SharedPreferences entries without throwing',
      () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: 123,
      _runsKey: true,
      'hanassik.hasSeededDefaults': 'invalid-bool',
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.templates, isEmpty);
    expect(store.runs, isEmpty);

    final reloaded = await HanassikStore.load();
    expect(reloaded.recoveredFromStorage, isFalse);
  });

  test('load clears stale endedAt on incomplete runs', () async {
    SharedPreferences.setMockInitialValues({
      _templatesKey: '[]',
      _runsKey: jsonEncode([
        {
          'id': 'run-1',
          'title': '미완료 업무',
          'templateTitle': '미완료 업무',
          'note': '',
          'steps': ['1단계', '2단계'],
          'checked': [true],
          'startedAt': '2026-06-24T00:00:00.000Z',
          'endedAt': '2026-06-24T01:00:00.000Z',
        },
      ]),
    });

    final store = await HanassikStore.load();

    expect(store.recoveredFromStorage, isTrue);
    expect(store.runs.single.isDone, isFalse);
    expect(store.runs.single.endedAt, isNull);
  });

  test('concurrent store mutations are serialized without losing updates',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    await store.startRun(
      WorkTemplate(id: 't1', title: '동시성 업무', steps: ['1', '2', '3']),
    );
    final runId = store.runs.single.id;
    await store.addAttachments(runId, [
      WorkAttachment(id: 'a1', name: '1.txt', dataBase64: base64Encode([1])),
      WorkAttachment(id: 'a2', name: '2.txt', dataBase64: base64Encode([2])),
    ]);

    await Future.wait([
      store.toggleStep(runId, 0, true),
      store.toggleStep(runId, 1, true),
      store.removeAttachment(runId, 'a1'),
      store.removeAttachment(runId, 'a2'),
      store.addTemplate('템플릿 A', ['단계 A']),
      store.addTemplate('템플릿 B', ['단계 B']),
    ]);

    expect(store.runs.single.checked, [true, true, false]);
    expect(store.runs.single.attachments, isEmpty);
    expect(
      store.templates.map((template) => template.title),
      containsAll(['템플릿 A', '템플릿 B']),
    );
  });

  test('failed mutation does not poison subsequent queued mutations', () async {
    final prefs = _ControlledSharedPreferences();
    final store = HanassikStore(prefs);
    await store.startRun(
      WorkTemplate(id: 't1', title: '오류 복구', steps: ['1', '2']),
    );
    final runId = store.runs.single.id;

    prefs.failNextStringWrite = true;
    final first = store.toggleStep(runId, 0, true);
    final second = store.toggleStep(runId, 1, true);

    await expectLater(first, throwsStateError);
    await second;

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
}

String _repeat(String value, int count) {
  return List<String>.filled(count, value).join();
}
