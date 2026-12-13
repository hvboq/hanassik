import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class ImageHeaderInspection {
  const ImageHeaderInspection._({
    required this.isRecognizedImage,
    required this.isValid,
    this.mimeType,
    this.width = 0,
    this.height = 0,
    this.frameCount = 0,
    this.durationMs = 0,
  });

  const ImageHeaderInspection.notImage()
      : this._(isRecognizedImage: false, isValid: false);

  const ImageHeaderInspection.invalid(String mimeType)
      : this._(isRecognizedImage: true, isValid: false, mimeType: mimeType);

  const ImageHeaderInspection.valid({
    required String mimeType,
    required int width,
    required int height,
    int frameCount = 1,
    int durationMs = 0,
  }) : this._(
          isRecognizedImage: true,
          isValid: true,
          mimeType: mimeType,
          width: width,
          height: height,
          frameCount: frameCount,
          durationMs: durationMs,
        );

  final bool isRecognizedImage;
  final bool isValid;
  final String? mimeType;
  final int width;
  final int height;
  final int frameCount;
  final int durationMs;

  int get pixelCount => width * height;
}

class HanassikStore extends ChangeNotifier {
  static const _templatesKey = 'hanassik.templates';
  static const _runsKey = 'hanassik.runs';
  static const _hasSeededDefaultsKey = 'hanassik.hasSeededDefaults';

  static const maxTitleLength = 80;
  static const maxStepLength = 160;
  static const maxRunNoteLength = 1000;
  static const maxAttachmentNameLength = 120;
  static const maxStepsPerTemplate = 20;
  static const maxAttachmentsPerRun = 5;
  static const maxAttachmentBytes = 2 * 1024 * 1024;
  static const maxTotalAttachmentEncodedBytes =
      4 * ((20 * 1024 * 1024 + 2) ~/ 3);
  static const maxImageDimension = 4096;
  static const maxImagePixels = 16000000;
  static const maxImagePixelsPerRun = 32000000;
  static const maxImageFrames = 60;
  static const maxImageDurationMs = 15000;
  static const maxPreviewWidth = 396;
  static const maxPreviewHeight = 258;
  static const maxSavedTemplates = 100;
  static const maxSavedRuns = 100;

  HanassikStore(this._preferences);

  final SharedPreferences _preferences;
  final List<WorkTemplate> templates = [];
  final List<WorkRun> runs = [];
  bool recoveredFromStorage = false;

  static Future<HanassikStore> load() async {
    final preferences = await SharedPreferences.getInstance();
    final store = HanassikStore(preferences);
    final hasSeededDefaults =
        preferences.getBool(_hasSeededDefaultsKey) ?? false;
    final hasStoredTemplates = preferences.containsKey(_templatesKey);
    final recoveredTemplates = store._loadTemplates();
    final recoveredRuns = store._loadRuns();
    store.recoveredFromStorage = recoveredTemplates || recoveredRuns;

    if (!hasSeededDefaults && !hasStoredTemplates) {
      store.templates.add(
        WorkTemplate(
          id: _newId(),
          title: '신규 고객 온보딩',
          steps: [
            '고객 요청 내용 확인',
            '필요 자료 체크',
            '담당자 배정',
            '진행 상태 공유',
            '완료 후 결과 기록',
          ],
        ),
      );
      await store._saveTemplates();
    }
    if (!hasSeededDefaults) {
      await preferences.setBool(_hasSeededDefaultsKey, true);
    }

    if (recoveredTemplates) {
      await store._saveTemplates();
    }
    if (recoveredRuns) {
      await store._saveRuns();
    }

    return store;
  }

  Future<void> addTemplate(String title, List<String> steps) async {
    final template = _buildTemplate(title: title, steps: steps);
    if (template == null) {
      return;
    }

    final nextTemplates = [
      template,
      ...templates,
    ].take(maxSavedTemplates).toList();

    await _saveTemplates(nextTemplates);
    templates
      ..clear()
      ..addAll(nextTemplates);
    notifyListeners();
  }

  Future<void> deleteTemplate(String id) async {
    final nextTemplates =
        templates.where((template) => template.id != id).toList();
    if (nextTemplates.length == templates.length) {
      return;
    }

    await _saveTemplates(nextTemplates);
    templates
      ..clear()
      ..addAll(nextTemplates);
    notifyListeners();
  }

  Future<bool> updateTemplate(
    String id,
    String title,
    List<String> steps,
  ) async {
    final templateIndex = templates.indexWhere((template) => template.id == id);
    if (templateIndex == -1) {
      return false;
    }

    final template = _buildTemplate(title: title, steps: steps, id: id);
    if (template == null) {
      return false;
    }

    final nextTemplates = List<WorkTemplate>.from(templates);
    nextTemplates[templateIndex] = template;

    await _saveTemplates(nextTemplates);
    templates
      ..clear()
      ..addAll(nextTemplates);
    notifyListeners();
    return true;
  }

  Future<void> startRun(
    WorkTemplate template, {
    String? title,
    String note = '',
  }) async {
    final normalizedTemplate = _buildTemplate(
      title: template.title,
      steps: template.steps,
      id: template.id,
    );
    if (normalizedTemplate == null) {
      return;
    }

    final normalizedTitle = _normalizeOptionalText(title, maxTitleLength) ??
        normalizedTemplate.title;
    final normalizedNote = _normalizeOptionalText(note, maxRunNoteLength) ?? '';

    final nextRuns = [
      WorkRun(
        id: _newId(),
        title: normalizedTitle,
        templateTitle: normalizedTemplate.title,
        note: normalizedNote,
        steps: List<String>.from(normalizedTemplate.steps),
        checked: List<bool>.filled(normalizedTemplate.steps.length, false),
        startedAt: DateTime.now(),
      ),
      ...runs,
    ].take(maxSavedRuns).toList();

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
  }

  Future<bool> updateRunDetails(
    String runId, {
    required String title,
    required String note,
  }) async {
    final runIndex = runs.indexWhere((run) => run.id == runId);
    if (runIndex == -1 || runs[runIndex].isDone) {
      return false;
    }

    final normalizedTitle = _normalizeRequiredText(title, maxTitleLength);
    if (normalizedTitle == null) {
      return false;
    }
    final normalizedNote = _normalizeOptionalText(note, maxRunNoteLength) ?? '';

    final nextRuns = List<WorkRun>.from(runs);
    nextRuns[runIndex] = runs[runIndex].copyWith(
      title: normalizedTitle.value,
      note: normalizedNote,
    );

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
    return true;
  }

  Future<void> toggleStep(String runId, int index, bool value) async {
    final runIndex = runs.indexWhere((run) => run.id == runId);
    if (runIndex == -1 || index < 0 || index >= runs[runIndex].checked.length) {
      return;
    }

    final checked = List<bool>.from(runs[runIndex].checked);
    checked[index] = value;

    final wasDone = runs[runIndex].isDone;
    final updatedRun = runs[runIndex].copyWith(checked: checked);
    final nextRuns = List<WorkRun>.from(runs);
    nextRuns[runIndex] = updatedRun.isDone
        ? updatedRun.copyWith(
            endedAt: wasDone ? runs[runIndex].endedAt : DateTime.now(),
          )
        : updatedRun.copyWith(clearEndedAt: true);

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
  }

  Future<bool> addAttachments(
    String runId,
    List<WorkAttachment> attachments,
  ) async {
    final runIndex = runs.indexWhere((run) => run.id == runId);
    if (runIndex == -1 || attachments.isEmpty) {
      return false;
    }

    final run = runs[runIndex];
    final remainingSlots = maxAttachmentsPerRun - run.attachments.length;
    if (remainingSlots <= 0) {
      return false;
    }

    final normalizedAttachments = <WorkAttachment>[];
    final seenIds = {
      for (final attachment in run.attachments) attachment.id,
    };
    var totalImagePixels = runImagePixelCount(run.attachments);
    for (final attachment in attachments) {
      if (normalizedAttachments.length == remainingSlots) {
        break;
      }

      final normalized = _normalizeAttachment(attachment, seenIds);
      if (normalized == null) {
        continue;
      }
      if (normalized.imagePixels > 0 &&
          totalImagePixels + normalized.imagePixels > maxImagePixelsPerRun) {
        continue;
      }
      totalImagePixels += normalized.imagePixels;
      normalizedAttachments.add(normalized.value);
    }

    if (normalizedAttachments.isEmpty) {
      return false;
    }

    final existingBytes = runs.fold<int>(
      0,
      (total, run) =>
          total +
          run.attachments.fold<int>(
            0,
            (sum, attachment) => sum + attachment.dataBase64.length,
          ),
    );
    final newBytes = normalizedAttachments.fold<int>(
      0,
      (total, attachment) => total + attachment.dataBase64.length,
    );
    if (existingBytes + newBytes > maxTotalAttachmentEncodedBytes) {
      return false;
    }

    final nextRuns = List<WorkRun>.from(runs);
    nextRuns[runIndex] = run.copyWith(
      attachments: [
        ...run.attachments,
        ...normalizedAttachments,
      ],
    );

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
    return true;
  }

  Future<bool> removeAttachment(String runId, String attachmentId) async {
    final runIndex = runs.indexWhere((run) => run.id == runId);
    if (runIndex == -1) {
      return false;
    }

    final run = runs[runIndex];
    final nextAttachments = run.attachments
        .where((attachment) => attachment.id != attachmentId)
        .toList();
    if (nextAttachments.length == run.attachments.length) {
      return false;
    }

    final nextRuns = List<WorkRun>.from(runs);
    nextRuns[runIndex] = run.copyWith(attachments: nextAttachments);

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
    return true;
  }

  Future<void> deleteRun(String id) async {
    final nextRuns = runs.where((run) => run.id != id).toList();
    if (nextRuns.length == runs.length) {
      return;
    }

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
  }

  Future<int> deleteCompletedRuns() async {
    final nextRuns = runs.where((run) => !run.isDone).toList();
    final deletedCount = runs.length - nextRuns.length;
    if (deletedCount == 0) {
      return 0;
    }

    await _saveRuns(nextRuns);
    runs
      ..clear()
      ..addAll(nextRuns);
    notifyListeners();
    return deletedCount;
  }

  void dismissRecoveryNotice() {
    if (!recoveredFromStorage) {
      return;
    }

    recoveredFromStorage = false;
    notifyListeners();
  }

  bool _loadTemplates() {
    final raw = _preferences.getString(_templatesKey);
    if (raw == null) {
      return false;
    }

    final decoded = _decodeList(raw);
    if (decoded == null) {
      templates.clear();
      return true;
    }

    var recovered = false;
    final loadedTemplates = <WorkTemplate>[];
    final seenIds = <String>{};
    for (final item in decoded) {
      final template = _templateFromStorage(item, seenIds);
      if (template == null) {
        recovered = true;
        continue;
      }
      recovered = recovered || template.recovered;
      loadedTemplates.add(template.value);
    }
    if (loadedTemplates.length > maxSavedTemplates) {
      loadedTemplates.removeRange(maxSavedTemplates, loadedTemplates.length);
      recovered = true;
    }

    templates
      ..clear()
      ..addAll(loadedTemplates);
    return recovered;
  }

  bool _loadRuns() {
    final raw = _preferences.getString(_runsKey);
    if (raw == null) {
      return false;
    }

    final decoded = _decodeList(raw);
    if (decoded == null) {
      runs.clear();
      return true;
    }

    var recovered = false;
    final loadedRuns = <WorkRun>[];
    final seenIds = <String>{};
    var totalAttachmentEncodedBytes = 0;
    for (final item in decoded) {
      if (loadedRuns.length == maxSavedRuns) {
        recovered = true;
        break;
      }
      final run = _runFromStorage(item, seenIds);
      if (run == null) {
        recovered = true;
        continue;
      }
      var runValue = run.value;
      recovered = recovered || run.recovered;
      if (runValue.attachments.isNotEmpty) {
        final boundedAttachments = <WorkAttachment>[];
        for (final attachment in runValue.attachments) {
          final nextTotal =
              totalAttachmentEncodedBytes + attachment.dataBase64.length;
          if (nextTotal > maxTotalAttachmentEncodedBytes) {
            recovered = true;
            continue;
          }
          totalAttachmentEncodedBytes = nextTotal;
          boundedAttachments.add(attachment);
        }
        if (boundedAttachments.length != runValue.attachments.length) {
          runValue = runValue.copyWith(attachments: boundedAttachments);
        }
      }
      loadedRuns.add(runValue);
    }

    runs
      ..clear()
      ..addAll(loadedRuns);
    return recovered;
  }

  Future<void> _saveTemplates([List<WorkTemplate>? value]) async {
    final saved = await _preferences.setString(
      _templatesKey,
      jsonEncode(
        (value ?? templates).map((template) => template.toJson()).toList(),
      ),
    );
    if (!saved) {
      throw StateError('템플릿 저장에 실패했습니다.');
    }
    await _preferences.setBool(_hasSeededDefaultsKey, true);
  }

  Future<void> _saveRuns([List<WorkRun>? value]) async {
    final saved = await _preferences.setString(
      _runsKey,
      jsonEncode((value ?? runs).map((run) => run.toJson()).toList()),
    );
    if (!saved) {
      throw StateError('진행 업무 저장에 실패했습니다.');
    }
  }

  static List<dynamic>? _decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded;
      }
    } on FormatException {
      return null;
    }

    return null;
  }

  static _StorageItem<WorkTemplate>? _templateFromStorage(
    Object? item,
    Set<String> seenIds,
  ) {
    final json = _asStringKeyedMap(item);
    if (json == null) {
      return null;
    }

    final steps = json['steps'];
    if (steps is! List) {
      return null;
    }

    return _buildTemplateItem(
      title: json['title'],
      steps: steps,
      id: json['id'],
      seenIds: seenIds,
    );
  }

  static _StorageItem<WorkRun>? _runFromStorage(
    Object? item,
    Set<String> seenIds,
  ) {
    final json = _asStringKeyedMap(item);
    if (json == null) {
      return null;
    }

    final rawSteps = json['steps'];
    if (rawSteps is! List) {
      return null;
    }

    var recovered = false;

    final id = _normalizeId(json['id'], seenIds);
    recovered = recovered || id.recovered;

    final templateTitle = _normalizeRequiredText(
      json['templateTitle'],
      maxTitleLength,
    );
    if (templateTitle == null) {
      return null;
    }
    recovered = recovered || templateTitle.recovered;

    final rawTitle = json.containsKey('title') ? json['title'] : null;
    final title = _normalizeOptionalText(rawTitle, maxTitleLength);
    recovered = recovered || rawTitle is String && rawTitle.trim() != title;
    if (rawTitle != null && rawTitle is! String) {
      recovered = true;
    }

    final rawNote = json.containsKey('note') ? json['note'] : null;
    final note = _normalizeOptionalText(rawNote, maxRunNoteLength);
    recovered = recovered || rawNote is String && rawNote.trim() != note;
    if (rawNote != null && rawNote is! String) {
      recovered = true;
    }

    final rawChecked = json['checked'];
    final checkedSource = rawChecked is List ? rawChecked : const <dynamic>[];
    if (rawChecked is! List) {
      recovered = true;
    }

    final steps = <String>[];
    final checked = <bool>[];

    for (var index = 0; index < rawSteps.length; index++) {
      final step = _normalizeRequiredText(rawSteps[index], maxStepLength);
      if (step == null) {
        recovered = true;
        continue;
      }

      if (steps.length == maxStepsPerTemplate) {
        recovered = true;
        continue;
      }

      steps.add(step.value);
      recovered = recovered || step.recovered;

      final checkedValue =
          index < checkedSource.length ? checkedSource[index] : null;
      if (checkedValue is bool) {
        checked.add(checkedValue);
      } else {
        checked.add(false);
        recovered = true;
      }
    }

    if (steps.isEmpty) {
      return null;
    }

    if (checkedSource.length > rawSteps.length) {
      recovered = true;
    }

    final startedAt = _normalizeStartedAt(json['startedAt']);
    recovered = recovered || startedAt.recovered;
    final endedAt = _normalizeEndedAt(json['endedAt']);
    recovered = recovered || endedAt.recovered;
    final attachments = _normalizeAttachments(json['attachments']);
    recovered = recovered || attachments.recovered;

    return _StorageItem(
      WorkRun(
        id: id.value,
        title: title ?? templateTitle.value,
        templateTitle: templateTitle.value,
        note: note ?? '',
        steps: steps,
        checked: checked,
        attachments: attachments.values,
        startedAt: startedAt.value,
        endedAt: endedAt.value,
      ),
      recovered,
    );
  }

  static WorkTemplate? _buildTemplate({
    required String title,
    required List<String> steps,
    String? id,
  }) {
    return _buildTemplateItem(
      title: title,
      steps: steps,
      id: id,
      seenIds: <String>{},
    )?.value;
  }

  static _StorageItem<WorkTemplate>? _buildTemplateItem({
    required Object? title,
    required List<dynamic> steps,
    required Object? id,
    required Set<String> seenIds,
  }) {
    var recovered = false;

    final normalizedTitle = _normalizeRequiredText(title, maxTitleLength);
    if (normalizedTitle == null) {
      return null;
    }
    recovered = recovered || normalizedTitle.recovered;

    final normalizedSteps = _normalizeSteps(steps);
    if (normalizedSteps.values.isEmpty) {
      return null;
    }
    recovered = recovered || normalizedSteps.recovered;

    final normalizedId = _normalizeId(id, seenIds);
    recovered = recovered || normalizedId.recovered;

    return _StorageItem(
      WorkTemplate(
        id: normalizedId.value,
        title: normalizedTitle.value,
        steps: normalizedSteps.values,
      ),
      recovered,
    );
  }

  static _StorageList<String> _normalizeSteps(List<dynamic> rawSteps) {
    var recovered = false;
    final steps = <String>[];

    for (final rawStep in rawSteps) {
      final step = _normalizeRequiredText(rawStep, maxStepLength);
      if (step == null) {
        recovered = true;
        continue;
      }

      if (steps.length == maxStepsPerTemplate) {
        recovered = true;
        continue;
      }

      steps.add(step.value);
      recovered = recovered || step.recovered;
    }

    return _StorageList(steps, recovered);
  }

  static _StorageList<WorkAttachment> _normalizeAttachments(Object? raw) {
    if (raw == null) {
      return const _StorageList(<WorkAttachment>[], false);
    }
    if (raw is! List) {
      return const _StorageList(<WorkAttachment>[], true);
    }

    var recovered = false;
    final attachments = <WorkAttachment>[];
    final seenIds = <String>{};
    var totalImagePixels = 0;
    for (final item in raw) {
      final json = _asStringKeyedMap(item);
      if (json == null) {
        recovered = true;
        continue;
      }

      if (attachments.length == maxAttachmentsPerRun) {
        recovered = true;
        continue;
      }

      final attachment = _normalizeAttachment(
        WorkAttachment.fromJson(json),
        seenIds,
      );
      if (attachment == null) {
        recovered = true;
        continue;
      }
      if (attachment.imagePixels > 0 &&
          totalImagePixels + attachment.imagePixels > maxImagePixelsPerRun) {
        recovered = true;
        continue;
      }

      totalImagePixels += attachment.imagePixels;
      attachments.add(attachment.value);
      recovered = recovered || attachment.recovered;
    }

    return _StorageList(attachments, recovered);
  }

  static int runImagePixelCount(List<WorkAttachment> attachments) {
    var total = 0;
    for (final attachment in attachments) {
      if (!attachment.isImage) {
        continue;
      }
      try {
        final inspection = inspectImageBytes(attachment.bytes);
        if (inspection.isValid) {
          total += inspection.pixelCount;
        }
      } on FormatException {
        continue;
      }
    }
    return total;
  }

  static ImageHeaderInspection inspectImageBytes(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return _inspectPng(bytes);
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return _inspectJpeg(bytes);
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return _inspectGif(bytes);
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return _inspectWebp(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return _inspectBmp(bytes);
    }
    return const ImageHeaderInspection.notImage();
  }

  static bool _isWithinDimensionBounds(int width, int height) {
    return width > 0 &&
        height > 0 &&
        width <= maxImageDimension &&
        height <= maxImageDimension &&
        width * height <= maxImagePixels;
  }

  static ImageHeaderInspection _inspectPng(Uint8List bytes) {
    const mime = 'image/png';
    if (bytes.length < 33) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final data = ByteData.sublistView(bytes);
    final ihdrLen = data.getUint32(8, Endian.big);
    final ihdrType = data.getUint32(12, Endian.big);
    if (ihdrLen != 13 || ihdrType != 0x49484452) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final width = data.getUint32(16, Endian.big);
    final height = data.getUint32(20, Endian.big);
    if (!_isWithinDimensionBounds(width, height)) {
      return const ImageHeaderInspection.invalid(mime);
    }

    var offset = 33;
    var chunks = 0;
    var frameCount = 1;
    var durationMs = 0;
    var hasActl = false;
    while (offset + 12 <= bytes.length && chunks < 512) {
      chunks++;
      final len = data.getUint32(offset, Endian.big);
      final type = data.getUint32(offset + 4, Endian.big);
      if (len > bytes.length - offset - 12) {
        return const ImageHeaderInspection.invalid(mime);
      }
      if (type == 0x6163544C) {
        // acTL (APNG animation control)
        if (len != 8) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final numFrames = data.getUint32(offset + 8, Endian.big);
        if (numFrames <= 0 || numFrames > maxImageFrames) {
          return const ImageHeaderInspection.invalid(mime);
        }
        frameCount = numFrames;
        hasActl = true;
      } else if (type == 0x6663544C) {
        // fcTL (APNG frame control)
        if (len != 26) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final delayNum = data.getUint16(offset + 28, Endian.big);
        final delayDen = data.getUint16(offset + 30, Endian.big);
        final den = delayDen == 0 ? 100 : delayDen;
        durationMs += (delayNum * 1000) ~/ den;
        if (durationMs > maxImageDurationMs) {
          return const ImageHeaderInspection.invalid(mime);
        }
      } else if (type == 0x49454E44) {
        // IEND
        break;
      } else if (type == 0x49444154 && !hasActl) {
        // Per APNG spec, acTL must precede the first IDAT.
        break;
      }
      offset += 12 + len;
    }
    if (hasActl && chunks >= 512) {
      return const ImageHeaderInspection.invalid(mime);
    }

    return ImageHeaderInspection.valid(
      mimeType: mime,
      width: width,
      height: height,
      frameCount: frameCount,
      durationMs: durationMs,
    );
  }

  static ImageHeaderInspection _inspectJpeg(Uint8List bytes) {
    const mime = 'image/jpeg';
    final data = ByteData.sublistView(bytes);
    var offset = 2;
    var markers = 0;
    while (offset < bytes.length && markers < 512) {
      while (offset < bytes.length && bytes[offset] != 0xFF) {
        offset++;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }
      if (offset >= bytes.length) {
        break;
      }
      final marker = bytes[offset++];
      markers++;
      if (marker == 0xD9 || marker == 0xDA) {
        break;
      }
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
        continue;
      }
      if (offset + 2 > bytes.length) {
        return const ImageHeaderInspection.invalid(mime);
      }
      final segLen = data.getUint16(offset, Endian.big);
      if (segLen < 2 || segLen > bytes.length - offset) {
        return const ImageHeaderInspection.invalid(mime);
      }
      final isSof = marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof) {
        if (segLen < 7) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final height = data.getUint16(offset + 3, Endian.big);
        final width = data.getUint16(offset + 5, Endian.big);
        if (!_isWithinDimensionBounds(width, height)) {
          return const ImageHeaderInspection.invalid(mime);
        }
        return ImageHeaderInspection.valid(
          mimeType: mime,
          width: width,
          height: height,
        );
      }
      offset += segLen;
    }
    return const ImageHeaderInspection.invalid(mime);
  }

  static ImageHeaderInspection _inspectGif(Uint8List bytes) {
    const mime = 'image/gif';
    if (bytes.length < 13) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final data = ByteData.sublistView(bytes);
    final width = data.getUint16(6, Endian.little);
    final height = data.getUint16(8, Endian.little);
    if (!_isWithinDimensionBounds(width, height)) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final packed = bytes[10];
    final gctSize = (packed & 0x80) != 0 ? 3 * (1 << ((packed & 0x07) + 1)) : 0;
    var offset = 13 + gctSize;
    if (offset > bytes.length) {
      return const ImageHeaderInspection.invalid(mime);
    }

    var frameCount = 0;
    var durationMs = 0;
    var blocks = 0;
    while (offset < bytes.length && blocks < 1024) {
      final introducer = bytes[offset];
      if (introducer == 0x3B) {
        break;
      }
      blocks++;
      if (introducer == 0x2C) {
        if (offset + 10 > bytes.length) {
          return const ImageHeaderInspection.invalid(mime);
        }
        frameCount++;
        if (frameCount > maxImageFrames) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final fw = data.getUint16(offset + 5, Endian.little);
        final fh = data.getUint16(offset + 7, Endian.little);
        if (!_isWithinDimensionBounds(fw, fh)) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final lctPacked = bytes[offset + 9];
        final lctSize =
            (lctPacked & 0x80) != 0 ? 3 * (1 << ((lctPacked & 0x07) + 1)) : 0;
        offset += 10 + lctSize + 1;
        offset = _skipGifSubBlocks(bytes, offset);
        if (offset < 0) {
          return const ImageHeaderInspection.invalid(mime);
        }
      } else if (introducer == 0x21) {
        if (offset + 2 > bytes.length) {
          return const ImageHeaderInspection.invalid(mime);
        }
        final label = bytes[offset + 1];
        offset += 2;
        if (label == 0xF9 && offset + 6 <= bytes.length && bytes[offset] == 4) {
          final delayCs = data.getUint16(offset + 2, Endian.little);
          durationMs += delayCs * 10;
          if (durationMs > maxImageDurationMs) {
            return const ImageHeaderInspection.invalid(mime);
          }
        }
        offset = _skipGifSubBlocks(bytes, offset);
        if (offset < 0) {
          return const ImageHeaderInspection.invalid(mime);
        }
      } else {
        return const ImageHeaderInspection.invalid(mime);
      }
    }
    if (frameCount == 0 || blocks >= 1024) {
      return const ImageHeaderInspection.invalid(mime);
    }

    return ImageHeaderInspection.valid(
      mimeType: mime,
      width: width,
      height: height,
      frameCount: frameCount,
      durationMs: durationMs,
    );
  }

  static int _skipGifSubBlocks(Uint8List bytes, int offset) {
    if (offset > bytes.length) {
      return -1;
    }
    while (offset < bytes.length) {
      final subLen = bytes[offset++];
      if (subLen == 0) {
        return offset;
      }
      if (subLen > bytes.length - offset) {
        return -1;
      }
      offset += subLen;
    }
    return -1;
  }

  static ImageHeaderInspection _inspectWebp(Uint8List bytes) {
    const mime = 'image/webp';
    if (bytes.length < 20) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final data = ByteData.sublistView(bytes);
    final fourCc = data.getUint32(12, Endian.big);
    final chunkSize = data.getUint32(16, Endian.little);
    if (fourCc == 0x56503820) {
      // VP8 (lossy)
      if (bytes.length < 30 ||
          bytes[23] != 0x9D ||
          bytes[24] != 0x01 ||
          bytes[25] != 0x2A) {
        return const ImageHeaderInspection.invalid(mime);
      }
      final width = data.getUint16(26, Endian.little) & 0x3FFF;
      final height = data.getUint16(28, Endian.little) & 0x3FFF;
      if (!_isWithinDimensionBounds(width, height)) {
        return const ImageHeaderInspection.invalid(mime);
      }
      return ImageHeaderInspection.valid(
        mimeType: mime,
        width: width,
        height: height,
      );
    }
    if (fourCc == 0x5650384C) {
      // VP8L (lossless)
      if (bytes.length < 25 || bytes[20] != 0x2F) {
        return const ImageHeaderInspection.invalid(mime);
      }
      final bits = data.getUint32(21, Endian.little);
      final width = (bits & 0x3FFF) + 1;
      final height = ((bits >> 14) & 0x3FFF) + 1;
      if (!_isWithinDimensionBounds(width, height)) {
        return const ImageHeaderInspection.invalid(mime);
      }
      return ImageHeaderInspection.valid(
        mimeType: mime,
        width: width,
        height: height,
      );
    }
    if (fourCc == 0x56503858) {
      // VP8X (extended)
      if (bytes.length < 30 || chunkSize < 10) {
        return const ImageHeaderInspection.invalid(mime);
      }
      final flags = bytes[20];
      final width = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final height = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      if (!_isWithinDimensionBounds(width, height)) {
        return const ImageHeaderInspection.invalid(mime);
      }
      if ((flags & 0x02) == 0) {
        return ImageHeaderInspection.valid(
          mimeType: mime,
          width: width,
          height: height,
        );
      }
      final paddedFirst = chunkSize + (chunkSize & 1);
      if (paddedFirst > bytes.length - 20) {
        return const ImageHeaderInspection.invalid(mime);
      }
      var offset = 20 + paddedFirst;
      var chunks = 0;
      var frameCount = 0;
      var durationMs = 0;
      while (offset + 8 <= bytes.length && chunks < 512) {
        chunks++;
        final tag = data.getUint32(offset, Endian.big);
        final len = data.getUint32(offset + 4, Endian.little);
        final padded = len + (len & 1);
        if (len > bytes.length - offset - 8 ||
            padded > bytes.length - offset - 8) {
          return const ImageHeaderInspection.invalid(mime);
        }
        if (tag == 0x414E4D46) {
          // ANMF
          if (len < 16) {
            return const ImageHeaderInspection.invalid(mime);
          }
          frameCount++;
          if (frameCount > maxImageFrames) {
            return const ImageHeaderInspection.invalid(mime);
          }
          final p = offset + 8;
          final frameDur =
              bytes[p + 12] | (bytes[p + 13] << 8) | (bytes[p + 14] << 16);
          durationMs += frameDur;
          if (durationMs > maxImageDurationMs) {
            return const ImageHeaderInspection.invalid(mime);
          }
        }
        offset += 8 + padded;
      }
      if (frameCount == 0 || chunks >= 512) {
        return const ImageHeaderInspection.invalid(mime);
      }
      return ImageHeaderInspection.valid(
        mimeType: mime,
        width: width,
        height: height,
        frameCount: frameCount,
        durationMs: durationMs,
      );
    }
    return const ImageHeaderInspection.invalid(mime);
  }

  static ImageHeaderInspection _inspectBmp(Uint8List bytes) {
    const mime = 'image/bmp';
    if (bytes.length < 26) {
      return const ImageHeaderInspection.invalid(mime);
    }
    final data = ByteData.sublistView(bytes);
    final dibSize = data.getUint32(14, Endian.little);
    int width;
    int height;
    if (dibSize == 12) {
      width = data.getUint16(18, Endian.little);
      height = data.getUint16(20, Endian.little);
    } else if (dibSize >= 40) {
      width = data.getInt32(18, Endian.little);
      final rawHeight = data.getInt32(22, Endian.little);
      if (rawHeight == 0 || rawHeight == -0x80000000) {
        return const ImageHeaderInspection.invalid(mime);
      }
      height = rawHeight.abs();
    } else {
      return const ImageHeaderInspection.invalid(mime);
    }
    if (!_isWithinDimensionBounds(width, height)) {
      return const ImageHeaderInspection.invalid(mime);
    }
    return ImageHeaderInspection.valid(
      mimeType: mime,
      width: width,
      height: height,
    );
  }

  static _NormalizedAttachment? _normalizeAttachment(
    WorkAttachment attachment,
    Set<String> seenIds,
  ) {
    var recovered = false;

    final id = _normalizeId(attachment.id, seenIds);
    recovered = recovered || id.recovered;

    final name = _normalizeRequiredText(
      attachment.name,
      maxAttachmentNameLength,
    );
    if (name == null) {
      return null;
    }
    recovered = recovered || name.recovered;

    final dataBase64 = attachment.dataBase64.trim();
    if (dataBase64.isEmpty ||
        dataBase64.length > 4 * ((maxAttachmentBytes + 2) ~/ 3)) {
      return null;
    }
    recovered = recovered || dataBase64 != attachment.dataBase64;

    final Uint8List bytes;
    try {
      bytes = base64Decode(dataBase64);
      if (bytes.isEmpty || bytes.lengthInBytes > maxAttachmentBytes) {
        return null;
      }
    } on FormatException {
      return null;
    }

    var mimeType = attachment.mimeType?.trim();
    recovered = recovered || mimeType != attachment.mimeType;
    if (mimeType != null && mimeType.isEmpty) {
      mimeType = null;
    }

    var imagePixels = 0;
    if (mimeType != null && mimeType.startsWith('image/')) {
      final inspection = inspectImageBytes(bytes);
      if (!inspection.isValid) {
        return null;
      }
      if (mimeType != inspection.mimeType) {
        mimeType = inspection.mimeType;
        recovered = true;
      }
      imagePixels = inspection.pixelCount;
    }

    return _NormalizedAttachment(
      WorkAttachment(
        id: id.value,
        name: name.value,
        dataBase64: dataBase64,
        mimeType: mimeType,
      ),
      recovered,
      imagePixels,
    );
  }

  static _StorageItem<String> _normalizeId(
    Object? raw,
    Set<String> seenIds,
  ) {
    var recovered = false;
    var id = '';

    if (raw is String) {
      id = raw.trim();
      recovered = id != raw;
    } else {
      recovered = true;
    }

    if (id.isEmpty || seenIds.contains(id)) {
      recovered = true;
      do {
        id = _newId();
      } while (seenIds.contains(id));
    }

    seenIds.add(id);
    return _StorageItem(id, recovered);
  }

  static _StorageItem<String>? _normalizeRequiredText(
    Object? raw,
    int maxLength,
  ) {
    if (raw is! String) {
      return null;
    }

    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final limited =
        trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
    return _StorageItem(limited, raw != limited);
  }

  static String? _normalizeOptionalText(Object? raw, int maxLength) {
    if (raw is! String) {
      return null;
    }

    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    return trimmed.length > maxLength
        ? trimmed.substring(0, maxLength)
        : trimmed;
  }

  static _StorageItem<DateTime> _normalizeStartedAt(Object? raw) {
    if (raw is String) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) {
        return _StorageItem(parsed, false);
      }
    }

    return _StorageItem(DateTime.now(), true);
  }

  static _StorageItem<DateTime?> _normalizeEndedAt(Object? raw) {
    if (raw == null) {
      return const _StorageItem(null, false);
    }

    if (raw is String) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) {
        return _StorageItem(parsed, false);
      }
    }

    return const _StorageItem(null, true);
  }

  static Map<String, dynamic>? _asStringKeyedMap(Object? item) {
    if (item is! Map) {
      return null;
    }

    final mapped = <String, dynamic>{};
    for (final entry in item.entries) {
      final key = entry.key;
      if (key is! String) {
        return null;
      }
      mapped[key] = entry.value;
    }
    return mapped;
  }

  static final Random _random = Random.secure();
  static int _idSequence = 0;

  static String _newId() {
    _idSequence = (_idSequence + 1) % 1000000;
    final randomPart = _random.nextInt(0x3fffffff).toRadixString(16);
    return '${DateTime.now().microsecondsSinceEpoch}-$_idSequence-$randomPart';
  }
}

class _StorageItem<T> {
  const _StorageItem(this.value, this.recovered);

  final T value;
  final bool recovered;
}

class _StorageList<T> {
  const _StorageList(this.values, this.recovered);

  final List<T> values;
  final bool recovered;
}

class _NormalizedAttachment {
  const _NormalizedAttachment(this.value, this.recovered, this.imagePixels);

  final WorkAttachment value;
  final bool recovered;
  final int imagePixels;
}
