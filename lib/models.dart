import 'dart:convert';
import 'dart:typed_data';

class WorkTemplate {
  WorkTemplate({
    required this.id,
    required this.title,
    required List<String> steps,
  }) : steps = List<String>.unmodifiable(steps);

  final String id;
  final String title;
  final List<String> steps;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'steps': steps,
    };
  }

  factory WorkTemplate.fromJson(Map<String, dynamic> json) {
    return WorkTemplate(
      id: _readString(json['id']),
      title: _readString(json['title']),
      steps: _readStringList(json['steps']),
    );
  }
}

class WorkAttachment {
  WorkAttachment({
    required this.id,
    required this.name,
    required this.dataBase64,
    this.mimeType,
  });

  final String id;
  final String name;
  final String dataBase64;
  final String? mimeType;

  bool get isImage => mimeType?.startsWith('image/') ?? false;

  Uint8List get bytes {
    if (validatedDecodedLength(dataBase64) == null) {
      throw const FormatException('Invalid canonical base64 attachment data.');
    }
    return base64Decode(dataBase64);
  }

  int get byteLength {
    final length = validatedDecodedLength(dataBase64);
    if (length == null) {
      throw const FormatException('Invalid canonical base64 attachment data.');
    }
    return length;
  }

  static int? validatedDecodedLength(
    String value, {
    int? maxDecodedBytes,
  }) {
    final length = value.length;
    if (length == 0 || (length & 3) != 0) {
      return null;
    }
    if (maxDecodedBytes != null) {
      if (maxDecodedBytes <= 0) {
        return null;
      }
      final maxEncodedLength = 4 * ((maxDecodedBytes + 2) ~/ 3);
      if (length > maxEncodedLength) {
        return null;
      }
    }

    var padding = 0;
    if (value.codeUnitAt(length - 1) == 0x3D) {
      padding = 1;
      if (value.codeUnitAt(length - 2) == 0x3D) {
        padding = 2;
      }
    }

    final decodedLength = (length ~/ 4) * 3 - padding;
    if (decodedLength <= 0 ||
        (maxDecodedBytes != null && decodedLength > maxDecodedBytes)) {
      return null;
    }

    final dataEnd = length - padding;
    for (var i = 0; i < dataEnd; i++) {
      if (_base64Sextet(value.codeUnitAt(i)) < 0) {
        return null;
      }
    }

    if (padding == 1) {
      final lastSextet = _base64Sextet(value.codeUnitAt(dataEnd - 1));
      if ((lastSextet & 0x03) != 0) {
        return null;
      }
    } else if (padding == 2) {
      final lastSextet = _base64Sextet(value.codeUnitAt(dataEnd - 1));
      if ((lastSextet & 0x0F) != 0) {
        return null;
      }
    }

    return decodedLength;
  }

  WorkAttachment copyWith({
    String? id,
    String? name,
    String? dataBase64,
    String? mimeType,
    bool clearMimeType = false,
  }) {
    return WorkAttachment(
      id: id ?? this.id,
      name: name ?? this.name,
      dataBase64: dataBase64 ?? this.dataBase64,
      mimeType: clearMimeType ? null : mimeType ?? this.mimeType,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'dataBase64': dataBase64,
      'mimeType': mimeType,
    };
  }

  factory WorkAttachment.fromJson(Map<String, dynamic> json) {
    return WorkAttachment(
      id: _readString(json['id']),
      name: _readString(json['name']),
      dataBase64: _readString(json['dataBase64']),
      mimeType: _readNullableString(json['mimeType']),
    );
  }
}

class WorkRun {
  WorkRun({
    required this.id,
    required this.title,
    required this.templateTitle,
    required List<String> steps,
    required List<bool> checked,
    required this.startedAt,
    List<WorkAttachment> attachments = const [],
    this.note = '',
    this.endedAt,
  })  : steps = List<String>.unmodifiable(steps),
        checked = List<bool>.unmodifiable(_fitChecked(checked, steps.length)),
        attachments = List<WorkAttachment>.unmodifiable(attachments);

  final String id;
  final String title;
  final String templateTitle;
  final String note;
  final List<String> steps;
  final List<bool> checked;
  final List<WorkAttachment> attachments;
  final DateTime startedAt;
  final DateTime? endedAt;

  int get completedCount {
    var count = 0;
    final length =
        checked.length < steps.length ? checked.length : steps.length;
    for (var index = 0; index < length; index++) {
      if (checked[index]) {
        count++;
      }
    }
    return count;
  }

  int get remainingCount => steps.length - completedCount;

  int? get nextUncheckedIndex {
    for (var index = 0; index < steps.length; index++) {
      if (!checked[index]) {
        return index;
      }
    }

    return null;
  }

  double get progress {
    if (steps.isEmpty) {
      return 0;
    }
    return completedCount / steps.length;
  }

  bool get isDone => steps.isNotEmpty && completedCount == steps.length;

  WorkRun copyWith({
    String? title,
    String? note,
    List<bool>? checked,
    List<WorkAttachment>? attachments,
    DateTime? endedAt,
    bool clearEndedAt = false,
  }) {
    return WorkRun(
      id: id,
      title: title ?? this.title,
      templateTitle: templateTitle,
      note: note ?? this.note,
      steps: steps,
      checked: checked ?? this.checked,
      attachments: attachments ?? this.attachments,
      startedAt: startedAt,
      endedAt: clearEndedAt ? null : endedAt ?? this.endedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'templateTitle': templateTitle,
      'note': note,
      'steps': steps,
      'checked': checked,
      'attachments':
          attachments.map((attachment) => attachment.toJson()).toList(),
      'startedAt': startedAt.toIso8601String(),
      'endedAt': endedAt?.toIso8601String(),
    };
  }

  factory WorkRun.fromJson(Map<String, dynamic> json) {
    final steps = _readStringList(json['steps']);
    final rawChecked = _readBoolList(json['checked']);
    final templateTitle = _readString(json['templateTitle']);
    final title = _readString(json['title']);
    final checked = List<bool>.generate(
      steps.length,
      (index) => index < rawChecked.length ? rawChecked[index] : false,
    );
    final startedAt =
        DateTime.tryParse(_readString(json['startedAt'])) ?? DateTime.now();
    var endedAt = DateTime.tryParse(_readString(json['endedAt']));
    final isDone = steps.isNotEmpty && checked.every((item) => item);
    if (!isDone) {
      endedAt = null;
    } else if (endedAt != null && endedAt.isBefore(startedAt)) {
      endedAt = startedAt;
    }

    return WorkRun(
      id: _readString(json['id']),
      title: title.isEmpty ? templateTitle : title,
      templateTitle: templateTitle,
      note: _readString(json['note']),
      steps: steps,
      checked: checked,
      attachments: _readAttachmentList(json['attachments']),
      startedAt: startedAt,
      endedAt: endedAt,
    );
  }
}

String _readString(Object? value) {
  if (value is String) {
    return value.trim();
  }
  return '';
}

String? _readNullableString(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  return null;
}

List<String> _readStringList(Object? value) {
  if (value is! List) {
    return [];
  }

  return value
      .whereType<String>()
      .map((text) => text.trim())
      .where((text) => text.isNotEmpty)
      .toList();
}

List<WorkAttachment> _readAttachmentList(Object? value) {
  if (value is! List) {
    return [];
  }

  final attachments = <WorkAttachment>[];
  final seenIds = <String>{};
  for (final item in value) {
    if (item is! Map) {
      continue;
    }
    final mapped = <String, dynamic>{};
    var validKeys = true;
    for (final entry in item.entries) {
      final key = entry.key;
      if (key is! String) {
        validKeys = false;
        break;
      }
      mapped[key] = entry.value;
    }
    if (!validKeys) {
      continue;
    }
    final attachment = WorkAttachment.fromJson(mapped);
    if (attachment.id.isEmpty ||
        attachment.name.isEmpty ||
        WorkAttachment.validatedDecodedLength(attachment.dataBase64) == null ||
        !seenIds.add(attachment.id)) {
      continue;
    }
    attachments.add(attachment);
  }
  return attachments;
}

int _base64Sextet(int codeUnit) {
  if (codeUnit >= 0x41 && codeUnit <= 0x5A) {
    return codeUnit - 0x41;
  }
  if (codeUnit >= 0x61 && codeUnit <= 0x7A) {
    return codeUnit - 0x61 + 26;
  }
  if (codeUnit >= 0x30 && codeUnit <= 0x39) {
    return codeUnit - 0x30 + 52;
  }
  if (codeUnit == 0x2B) {
    return 62;
  }
  if (codeUnit == 0x2F) {
    return 63;
  }
  return -1;
}

List<bool> _readBoolList(Object? value) {
  if (value is! List) {
    return [];
  }

  return value.whereType<bool>().toList();
}

List<bool> _fitChecked(List<bool> checked, int length) {
  if (checked.length == length) {
    return List<bool>.from(checked);
  }

  if (checked.length > length) {
    return checked.take(length).toList();
  }

  return [
    ...checked,
    ...List<bool>.filled(length - checked.length, false),
  ];
}
