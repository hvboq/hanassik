import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'attachment_guard.dart';
import 'hanassik_store.dart';
import 'models.dart';

@visibleForTesting
bool isDecodedPreviewWithinBounds(int width, int height) {
  if (width <= 0 || height <= 0) {
    return false;
  }
  final fitsNormal = width <= HanassikStore.maxPreviewWidth &&
      height <= HanassikStore.maxPreviewHeight;
  final fitsRotated = width <= HanassikStore.maxPreviewHeight &&
      height <= HanassikStore.maxPreviewWidth;
  return (fitsNormal || fitsRotated) &&
      width * height <=
          HanassikStore.maxPreviewWidth * HanassikStore.maxPreviewHeight;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<HanassikStore> _storeFuture;

  @override
  void initState() {
    super.initState();
    _storeFuture = HanassikStore.load();
  }

  void _reloadStore() {
    setState(() {
      _storeFuture = HanassikStore.load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<HanassikStore>(
      future: _storeFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SafeArea(
            bottom: false,
            child: Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }

        if (snapshot.hasError) {
          return SafeArea(
            bottom: false,
            child: Scaffold(
              body: LoadErrorState(onRetry: _reloadStore),
            ),
          );
        }

        if (!snapshot.hasData) {
          return const SafeArea(
            bottom: false,
            child: Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }

        return AnimatedBuilder(
          animation: snapshot.data!,
          builder: (context, _) => HanassikHome(store: snapshot.data!),
        );
      },
    );
  }
}

class LoadErrorState extends StatelessWidget {
  const LoadErrorState({super.key, this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline,
      title: '데이터를 불러오지 못했습니다',
      message: '저장소를 확인한 뒤 다시 시도해주세요.',
      actionLabel: onRetry == null ? null : '다시 시도',
      onAction: onRetry,
    );
  }
}

class HanassikHome extends StatelessWidget {
  const HanassikHome({super.key, required this.store});

  final HanassikStore store;

  @override
  Widget build(BuildContext context) {
    final activeCount = store.runs.where((run) => !run.isDone).length;

    return DefaultTabController(
      length: 2,
      child: Builder(
        builder: (context) {
          final tabController = DefaultTabController.of(context);

          return AnimatedBuilder(
            animation: tabController,
            builder: (context, _) {
              final isTemplatesTab = tabController.index == 1;
              final canShowCreateButton = isTemplatesTab || store.runs.isEmpty;

              return SafeArea(
                bottom: false,
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('하나씩'),
                    bottom: const TabBar(
                      tabs: [
                        Tab(text: '진행 업무'),
                        Tab(text: '템플릿'),
                      ],
                    ),
                  ),
                  floatingActionButton: canShowCreateButton
                      ? FloatingActionButton.extended(
                          onPressed: () => _showTemplateSheet(context),
                          icon: const Icon(Icons.add),
                          label: const Text('템플릿 만들기'),
                        )
                      : null,
                  body: Column(
                    children: [
                      if (store.recoveredFromStorage)
                        MaterialBanner(
                          content: const Text(
                            '일부 저장 데이터가 손상되어 사용할 수 있는 항목만 복구했습니다.',
                          ),
                          leading: const Icon(Icons.info_outline),
                          actions: [
                            TextButton(
                              onPressed: store.dismissRecoveryNotice,
                              child: const Text('확인'),
                            ),
                          ],
                        ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            RunsView(store: store, activeCount: activeCount),
                            TemplatesView(store: store),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _showTemplateSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => AddTemplateSheet(store: store),
    );
  }
}

class RunsView extends StatefulWidget {
  const RunsView({
    super.key,
    required this.store,
    required this.activeCount,
  });

  final HanassikStore store;
  final int activeCount;

  @override
  State<RunsView> createState() => _RunsViewState();
}

class _RunsViewState extends State<RunsView> {
  bool _isPickingAttachments = false;
  final Set<String> _removingAttachmentIds = <String>{};

  HanassikStore get store => widget.store;
  int get activeCount => widget.activeCount;

  @override
  Widget build(BuildContext context) {
    if (store.runs.isEmpty) {
      return const EmptyState(
        icon: Icons.playlist_add_check_circle_outlined,
        title: '진행 중인 업무가 없습니다',
        message: '템플릿 탭에서 반복 업무를 시작하면 체크리스트가 만들어집니다.',
        actionLabel: '템플릿 보기',
        hasFab: true,
      );
    }

    final activeRuns = store.runs.where((run) => !run.isDone).toList();
    final doneRuns = store.runs.where((run) => run.isDone).toList();
    final totalStepCount = store.runs.fold<int>(
      0,
      (total, run) => total + run.steps.length,
    );
    final completedStepCount = store.runs.fold<int>(
      0,
      (total, run) => total + run.completedCount,
    );
    final remainingStepCount = activeRuns.fold<int>(
      0,
      (total, run) => total + run.remainingCount,
    );
    final overallProgress =
        totalStepCount == 0 ? 0.0 : completedStepCount / totalStepCount;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        RunsSummary(
          activeCount: activeCount,
          completedCount: doneRuns.length,
          remainingStepCount: remainingStepCount,
          progress: overallProgress,
        ),
        const SizedBox(height: 20),
        Text(
          '진행 중 $activeCount개',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        for (final run in activeRuns)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Dismissible(
              key: ValueKey('dismiss_run_${run.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.only(right: 20),
                alignment: Alignment.centerRight,
                child: Icon(Icons.delete,
                    color: Theme.of(context).colorScheme.onError),
              ),
              confirmDismiss: (_) => _confirmAndDeleteRun(context, run),
              child: RunCard(
                run: run,
                onToggle: (index, value) =>
                    _toggleRunStep(context, run, index, value),
                onEditDetails: () => _editRunDetails(context, run),
                onDelete: () async {
                  await _confirmAndDeleteRun(context, run);
                },
                onAddAttachments: () => _addAttachments(context, run),
                onRemoveAttachment: (attachment) =>
                    _removeAttachment(context, run, attachment),
              ),
            ),
          ),
        if (doneRuns.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '완료된 업무 ${doneRuns.length}개',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                TextButton.icon(
                  onPressed: () =>
                      _deleteCompletedRuns(context, doneRuns.length),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('완료 기록 정리'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final run in doneRuns)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Dismissible(
                key: ValueKey('dismiss_run_${run.id}'),
                direction: DismissDirection.endToStart,
                background: Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.only(right: 20),
                  alignment: Alignment.centerRight,
                  child: Icon(Icons.delete,
                      color: Theme.of(context).colorScheme.onError),
                ),
                confirmDismiss: (_) => _confirmAndDeleteRun(context, run),
                child: RunCard(
                  run: run,
                  onToggle: (index, value) =>
                      _toggleRunStep(context, run, index, value),
                  onDelete: () async {
                    await _confirmAndDeleteRun(context, run);
                  },
                  onAddAttachments: () => _addAttachments(context, run),
                  onRemoveAttachment: (attachment) =>
                      _removeAttachment(context, run, attachment),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<bool> _confirmAndDeleteRun(BuildContext context, WorkRun run) async {
    final confirmed = await _confirmDelete(
      context,
      title: '진행 업무 삭제',
      message: '"${run.title}" 진행 기록을 삭제할까요?',
    );
    if (!confirmed) {
      return false;
    }

    try {
      await store.deleteRun(run.id);
      if (run.attachments.isNotEmpty) {
        await _clearPickerTemporaryFiles();
      }
      return true;
    } on Object {
      if (context.mounted) {
        _showError(context, '진행 업무를 삭제하지 못했습니다.');
      }
      return false;
    }
  }

  Future<void> _editRunDetails(BuildContext context, WorkRun run) async {
    final updatedRun = await showModalBottomSheet<_RunDetailsResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => EditRunDetailsSheet(
        store: store,
        run: run,
      ),
    );
    if (updatedRun == null || !context.mounted) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('"${updatedRun.title}" 업무 정보를 수정했습니다.')),
      );
  }

  Future<void> _toggleRunStep(
    BuildContext context,
    WorkRun run,
    int index,
    bool value,
  ) async {
    try {
      await store.toggleStep(run.id, index, value);
    } on Object {
      if (context.mounted) {
        _showError(context, '체크 상태를 저장하지 못했습니다.');
      }
    }
  }

  Future<void> _deleteCompletedRuns(
    BuildContext context,
    int completedCount,
  ) async {
    final confirmed = await _confirmDelete(
      context,
      title: '완료된 업무 삭제',
      message: '완료된 업무 $completedCount개를 삭제할까요?',
    );
    if (!confirmed || !context.mounted) {
      return;
    }

    try {
      final hadAttachments = store.runs.any(
        (run) => run.isDone && run.attachments.isNotEmpty,
      );
      final deletedCount = await store.deleteCompletedRuns();
      if (hadAttachments && deletedCount > 0) {
        await _clearPickerTemporaryFiles();
      }
      if (!context.mounted || deletedCount == 0) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('완료된 업무 $deletedCount개를 삭제했습니다.')),
        );
    } on Object {
      if (context.mounted) {
        _showError(context, '완료된 업무를 삭제하지 못했습니다.');
      }
    }
  }

  Future<void> _addAttachments(BuildContext context, WorkRun run) async {
    if (_isPickingAttachments) {
      return;
    }

    final initialRemainingSlots =
        HanassikStore.maxAttachmentsPerRun - run.attachments.length;
    if (initialRemainingSlots <= 0) {
      _showError(context,
          '첨부파일은 업무당 최대 ${HanassikStore.maxAttachmentsPerRun}개까지 가능합니다.');
      return;
    }

    if (store.remainingAttachmentEncodedBytes <= 0) {
      _showError(context, '첨부파일을 저장하지 못했습니다.');
      return;
    }

    _isPickingAttachments = true;
    final pickedPaths = <String>[];
    String? pickerCacheDir;

    try {
      final List<PlatformFile> files;
      try {
        files = await FilePicker.pickFiles();
      } on Object {
        if (context.mounted) {
          _showError(context, '첨부파일을 선택하지 못했습니다.');
        }
        return;
      }

      if (files.isEmpty) {
        return;
      }

      for (final file in files) {
        final extracted = _extractPickedFilePath(file);
        final path = extracted.path;
        if (path != null && path.isNotEmpty) {
          pickedPaths.add(path);
        }
      }

      if (pickedPaths.isNotEmpty) {
        pickerCacheDir = await PickerCacheBridge.getPickerCacheDir();
      }

      final currentRunIndex =
          store.runs.indexWhere((item) => item.id == run.id);
      if (currentRunIndex == -1) {
        if (context.mounted) {
          _showError(context, '첨부파일을 저장하지 못했습니다.');
        }
        return;
      }
      final currentRun = store.runs[currentRunIndex];
      final remainingSlots =
          HanassikStore.maxAttachmentsPerRun - currentRun.attachments.length;
      if (remainingSlots <= 0) {
        if (context.mounted) {
          _showError(context,
              '첨부파일은 업무당 최대 ${HanassikStore.maxAttachmentsPerRun}개까지 가능합니다.');
        }
        return;
      }

      var remainingEncodedBudget = store.remainingAttachmentEncodedBytes;
      var remainingImagePixels = HanassikStore.maxImagePixelsPerRun -
          HanassikStore.runImagePixelCount(currentRun.attachments);
      final attachments = <WorkAttachment>[];
      var skippedCount = 0;
      var hadReadError = false;
      final enforceAndroidPickerBoundary =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      for (final file in files.take(HanassikStore.maxRawAttachmentsPerEntry)) {
        if (attachments.length >= remainingSlots) {
          skippedCount++;
          continue;
        }
        final extracted = _extractPickedFilePath(file);
        if (extracted.isInvalid) {
          skippedCount++;
          continue;
        }
        final filePath = extracted.path;
        if (filePath != null && filePath.isNotEmpty) {
          if (pickerCacheDir != null) {
            if (!isFilePathWithinDirectory(pickerCacheDir, filePath)) {
              skippedCount++;
              continue;
            }
          } else if (enforceAndroidPickerBoundary) {
            skippedCount++;
            continue;
          }
        }

        final sanitizedName = sanitizeAttachmentFileName(
          file.name,
          maxLength: HanassikStore.maxAttachmentNameLength,
        );
        if (sanitizedName == null) {
          skippedCount++;
          continue;
        }

        final maxRawBytesByBudget = (remainingEncodedBudget ~/ 4) * 3;
        final maxBytesForFile = math.min(
          HanassikStore.maxAttachmentBytes,
          maxRawBytesByBudget,
        );
        if (maxBytesForFile <= 0) {
          skippedCount++;
          continue;
        }

        int? knownLength;
        try {
          knownLength = file.lengthSync() ?? await file.length();
        } on Object {
          hadReadError = true;
          skippedCount++;
          continue;
        }
        if (knownLength != null &&
            (knownLength <= 0 || knownLength > maxBytesForFile)) {
          skippedCount++;
          continue;
        }

        Uint8List? bytes;
        try {
          bytes = await readBoundedStream(
            file.readAsByteStream(),
            maxBytes: maxBytesForFile,
          );
        } on Object {
          hadReadError = true;
          bytes = null;
        }
        if (bytes == null) {
          skippedCount++;
          continue;
        }

        final inspection = HanassikStore.inspectImageBytes(bytes);
        final String? mimeType;
        if (inspection.isRecognizedImage) {
          if (!inspection.isValid ||
              inspection.totalPixels > remainingImagePixels) {
            skippedCount++;
            continue;
          }
          mimeType = inspection.mimeType;
        } else {
          mimeType = HanassikStore.detectNonImageMimeType(sanitizedName, bytes);
        }

        final encoded = base64Encode(bytes);
        if (encoded.length > remainingEncodedBudget) {
          skippedCount++;
          continue;
        }
        remainingEncodedBudget -= encoded.length;
        if (inspection.isRecognizedImage) {
          remainingImagePixels -= inspection.totalPixels;
        }

        attachments.add(
          WorkAttachment(
            id: HanassikStore.newId(),
            name: sanitizedName,
            dataBase64: encoded,
            mimeType: mimeType,
          ),
        );
      }

      if (files.length > HanassikStore.maxRawAttachmentsPerEntry) {
        skippedCount += files.length - HanassikStore.maxRawAttachmentsPerEntry;
      }

      if (attachments.isEmpty && hadReadError) {
        if (context.mounted) {
          _showError(context, '첨부파일을 선택하지 못했습니다.');
        }
        return;
      }

      bool saved;
      try {
        saved = await store.addAttachments(run.id, attachments);
      } on Object {
        saved = false;
      }
      if (!context.mounted) {
        return;
      }
      if (!saved) {
        _showError(context, '첨부파일을 저장하지 못했습니다.');
        return;
      }

      final message = skippedCount == 0
          ? '첨부파일 ${attachments.length}개를 추가했습니다.'
          : '첨부파일 ${attachments.length}개를 추가하고 $skippedCount개는 제외했습니다.';
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      try {
        await _cleanupPickerTemporaryFiles(
          pickedPaths: pickedPaths,
          pickerCacheDir: pickerCacheDir,
        );
      } finally {
        _isPickingAttachments = false;
      }
    }
  }

  static ({String? path, bool isInvalid}) _extractPickedFilePath(
    PlatformFile file,
  ) {
    try {
      return (path: file.path, isInvalid: false);
    } on Object {
      return (path: null, isInvalid: true);
    }
  }

  Future<void> _cleanupPickerTemporaryFiles({
    required List<String> pickedPaths,
    required String? pickerCacheDir,
  }) async {
    final shouldClearPlatformCache = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (!shouldClearPlatformCache && pickerCacheDir == null) {
      return;
    }

    var platformCleared = false;
    if (shouldClearPlatformCache) {
      try {
        await FilePicker.clearTemporaryFiles();
        platformCleared = true;
      } on Object {
        // Continue with bounded local cleanup below.
      }
    }

    if (pickerCacheDir != null) {
      for (final path in pickedPaths) {
        deleteTemporaryFileWithinRoot(
          pickerCacheDir,
          path,
          pruneEmptyParentWithinRoot: pickerCacheDir,
        );
      }
    }

    if (pickerCacheDir != null || !platformCleared) {
      try {
        await PickerCacheBridge.clearPickerCache();
      } on Object {
        // The operating system can still evict the temporary cache.
      }
    }
  }

  Future<void> _removeAttachment(
    BuildContext context,
    WorkRun run,
    WorkAttachment attachment,
  ) async {
    final removalKey = '${run.id}:${attachment.id}';
    if (!_removingAttachmentIds.add(removalKey)) {
      return;
    }
    try {
      final removed = await store.removeAttachment(run.id, attachment.id);
      if (removed) {
        await _clearPickerTemporaryFiles();
      } else if (context.mounted) {
        _showError(context, '첨부파일을 삭제하지 못했습니다.');
      }
    } on Object {
      if (context.mounted) {
        _showError(context, '첨부파일을 삭제하지 못했습니다.');
      }
    } finally {
      _removingAttachmentIds.remove(removalKey);
    }
  }
}

class RunsSummary extends StatelessWidget {
  const RunsSummary({
    super.key,
    required this.activeCount,
    required this.completedCount,
    required this.remainingStepCount,
    required this.progress,
  });

  final int activeCount;
  final int completedCount;
  final int remainingStepCount;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '현재 진행 상황',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: progress,
            semanticsLabel: '전체 진행률',
            semanticsValue: '${(progress * 100).round()}%',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _SummaryMetric(
                icon: Icons.play_circle_outline,
                label: '진행',
                value: '$activeCount개',
              ),
              _SummaryMetric(
                icon: Icons.radio_button_unchecked,
                label: '남은 항목',
                value: '$remainingStepCount개',
              ),
              _SummaryMetric(
                icon: Icons.check_circle_outline,
                label: '완료',
                value: '$completedCount개',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: colorScheme.primary),
          const SizedBox(width: 6),
          Text('$label $value'),
        ],
      ),
    );
  }
}

class RunCard extends StatelessWidget {
  const RunCard({
    super.key,
    required this.run,
    required this.onToggle,
    required this.onAddAttachments,
    required this.onRemoveAttachment,
    this.onEditDetails,
    this.onDelete,
  });

  final WorkRun run;
  final Future<void> Function(int index, bool value) onToggle;
  final Future<void> Function() onAddAttachments;
  final Future<void> Function(WorkAttachment attachment) onRemoveAttachment;
  final Future<void> Function()? onEditDetails;
  final Future<void> Function()? onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final nextUncheckedIndex = run.nextUncheckedIndex;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        run.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '템플릿: ${run.templateTitle}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatRunTimes(run),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (onEditDetails != null)
                  IconButton(
                    tooltip: '업무 정보 수정',
                    onPressed: onEditDetails,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                if (run.isDone)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.check_circle,
                      color: colorScheme.primary,
                      semanticLabel: '완료',
                    ),
                  ),
                if (onDelete != null)
                  IconButton(
                    tooltip: '삭제',
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: run.progress,
              semanticsLabel: '업무 진행률',
              semanticsValue: '${(run.progress * 100).round()}%',
            ),
            const SizedBox(height: 8),
            Text('${run.completedCount}/${run.steps.length} 완료'),
            if (run.note.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                run.note,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if (nextUncheckedIndex != null) ...[
              const SizedBox(height: 12),
              NextStepPanel(
                step: run.steps[nextUncheckedIndex],
                onComplete: () => onToggle(nextUncheckedIndex, true),
              ),
            ],
            const SizedBox(height: 12),
            AttachmentsSection(
              attachments: run.attachments,
              onAdd: onAddAttachments,
              onRemove: onRemoveAttachment,
            ),
            const Divider(height: 24),
            for (var index = 0; index < run.steps.length; index++)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: run.checked[index],
                onChanged: (value) => onToggle(index, value ?? false),
                title: Text(run.steps[index]),
                controlAffinity: ListTileControlAffinity.leading,
              ),
          ],
        ),
      ),
    );
  }
}

class AttachmentsSection extends StatelessWidget {
  const AttachmentsSection({
    super.key,
    required this.attachments,
    required this.onAdd,
    required this.onRemove,
  });

  final List<WorkAttachment> attachments;
  final Future<void> Function() onAdd;
  final Future<void> Function(WorkAttachment attachment) onRemove;

  @override
  Widget build(BuildContext context) {
    final canAdd = attachments.length < HanassikStore.maxAttachmentsPerRun;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '첨부파일 ${attachments.length}/${HanassikStore.maxAttachmentsPerRun}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            TextButton.icon(
              onPressed: canAdd ? onAdd : null,
              icon: const Icon(Icons.attach_file),
              label: const Text('첨부'),
            ),
          ],
        ),
        if (attachments.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final attachment in attachments)
                AttachmentTile(
                  key: ValueKey('attachment_${attachment.id}'),
                  attachment: attachment,
                  onRemove: () => onRemove(attachment),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class AttachmentTile extends StatefulWidget {
  const AttachmentTile({
    super.key,
    required this.attachment,
    required this.onRemove,
  });

  final WorkAttachment attachment;
  final Future<void> Function() onRemove;

  @override
  State<AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends State<AttachmentTile> {
  static final List<Future<void> Function()> _pendingDecodes = [];
  static bool _isDecoding = false;
  ui.Image? _preview;
  int _generation = 0;
  Future<void> Function()? _queuedDecode;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void didUpdateWidget(AttachmentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.id != widget.attachment.id ||
        oldWidget.attachment.dataBase64 != widget.attachment.dataBase64 ||
        oldWidget.attachment.mimeType != widget.attachment.mimeType) {
      _cancelQueuedDecode();
      _preview?.dispose();
      _preview = null;
      _loadPreview();
    }
  }

  void _cancelQueuedDecode() {
    final queued = _queuedDecode;
    if (queued != null) {
      _pendingDecodes.remove(queued);
      _queuedDecode = null;
    }
  }

  static Future<void> _drainDecodeQueue() async {
    if (_isDecoding) {
      return;
    }
    _isDecoding = true;
    try {
      while (_pendingDecodes.isNotEmpty) {
        final task = _pendingDecodes.removeAt(0);
        try {
          await task();
        } catch (_) {
          // Keep draining remaining previews if one fails unexpectedly.
        }
      }
    } finally {
      _isDecoding = false;
    }
  }

  void _loadPreview() {
    _cancelQueuedDecode();
    final generation = ++_generation;
    if (!widget.attachment.isImage) {
      return;
    }
    final attachment = widget.attachment;
    late final Future<void> Function() task;
    task = () async {
      if (_queuedDecode == task) {
        _queuedDecode = null;
      }
      if (!mounted || generation != _generation) {
        return;
      }
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      try {
        final bytes =
            HanassikStore.tryDecodeAttachmentBase64(attachment.dataBase64);
        if (bytes == null) {
          return;
        }
        final inspection = HanassikStore.inspectImageBytes(bytes);
        if (!inspection.isValid) {
          return;
        }
        buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final width = kIsWeb ? inspection.width : descriptor.width;
        final height = kIsWeb ? inspection.height : descriptor.height;
        if (width <= 0 ||
            height <= 0 ||
            width > HanassikStore.maxImageDimension ||
            height > HanassikStore.maxImageDimension ||
            width * height > HanassikStore.maxImagePixels) {
          return;
        }
        final scale = math.min(
          1.0,
          math.min(
            HanassikStore.maxPreviewWidth / width,
            HanassikStore.maxPreviewHeight / height,
          ),
        );
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (width * scale).round()),
          targetHeight: math.max(1, (height * scale).round()),
        );
        final frameCount = math.max(1, codec.frameCount);
        if (frameCount > HanassikStore.maxImageFrames ||
            width * height * frameCount > HanassikStore.maxImagePixels) {
          return;
        }
        final image = (await codec.getNextFrame()).image;
        if (!mounted ||
            generation != _generation ||
            !isDecodedPreviewWithinBounds(image.width, image.height)) {
          image.dispose();
        } else {
          setState(() => _preview = image);
        }
      } catch (_) {
        // Leave the attachment removable if its preview cannot be decoded.
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer?.dispose();
      }
    };
    _queuedDecode = task;
    _pendingDecodes.add(task);
    _drainDecodeQueue();
  }

  @override
  void dispose() {
    _cancelQueuedDecode();
    _generation++;
    _preview?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: 132,
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 86,
            width: double.infinity,
            child: _preview != null
                ? RawImage(image: _preview, fit: BoxFit.cover)
                : ColoredBox(
                    color: colorScheme.surfaceContainerHighest,
                    child: Center(
                      child: Icon(widget.attachment.isImage
                          ? Icons.image_outlined
                          : Icons.insert_drive_file_outlined),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.attachment.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: '첨부파일 삭제',
                  onPressed: widget.onRemove,
                  icon: const Icon(Icons.close),
                  iconSize: 18,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class NextStepPanel extends StatelessWidget {
  const NextStepPanel({
    super.key,
    required this.step,
    required this.onComplete,
  });

  final String step;
  final Future<void> Function() onComplete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.flag_outlined,
                size: 18,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 6),
              Text(
                '다음 할 일',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            step,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onPrimaryContainer,
                ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: onComplete,
              icon: const Icon(Icons.done),
              label: const Text('다음 항목 완료'),
            ),
          ),
        ],
      ),
    );
  }
}

class TemplatesView extends StatelessWidget {
  const TemplatesView({super.key, required this.store});

  final HanassikStore store;

  @override
  Widget build(BuildContext context) {
    if (store.templates.isEmpty) {
      return const EmptyState(
        icon: Icons.library_add_outlined,
        title: '저장된 템플릿이 없습니다',
        message: '반복되는 업무 순서를 템플릿으로 먼저 저장하세요.',
        hasFab: true,
      );
    }

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        96 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: store.templates.length,
      itemBuilder: (context, index) {
        final template = store.templates[index];

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Dismissible(
            key: ValueKey('dismiss_template_${template.id}'),
            direction: DismissDirection.endToStart,
            background: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.error,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.only(right: 20),
              alignment: Alignment.centerRight,
              child: Icon(Icons.delete,
                  color: Theme.of(context).colorScheme.onError),
            ),
            confirmDismiss: (_) => _confirmAndDeleteTemplate(context, template),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            template.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: '수정',
                          onPressed: () => _editTemplate(context, template),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: '삭제',
                          onPressed: () =>
                              _confirmAndDeleteTemplate(context, template),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (var stepIndex = 0;
                        stepIndex < template.steps.length;
                        stepIndex++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                            '${stepIndex + 1}. ${template.steps[stepIndex]}'),
                      ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _startRun(context, template),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('이 템플릿으로 시작'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<bool> _confirmAndDeleteTemplate(
    BuildContext context,
    WorkTemplate template,
  ) async {
    final confirmed = await _confirmDelete(
      context,
      title: '템플릿 삭제',
      message: '"${template.title}" 템플릿을 삭제할까요?',
    );
    if (!confirmed) {
      return false;
    }

    try {
      await store.deleteTemplate(template.id);
      return true;
    } on Object {
      if (context.mounted) {
        _showError(context, '템플릿을 삭제하지 못했습니다.');
      }
      return false;
    }
  }

  Future<void> _startRun(BuildContext context, WorkTemplate template) async {
    final startedRun = await showModalBottomSheet<_RunDetailsResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StartRunSheet(
        store: store,
        template: template,
      ),
    );
    if (startedRun == null || !context.mounted) {
      return;
    }

    DefaultTabController.of(context).animateTo(0);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('"${startedRun.title}" 업무를 시작했습니다.')),
      );
  }

  Future<void> _editTemplate(
    BuildContext context,
    WorkTemplate template,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => AddTemplateSheet(
        store: store,
        template: template,
      ),
    );
  }
}

class StartRunSheet extends StatelessWidget {
  const StartRunSheet({
    super.key,
    required this.store,
    required this.template,
  });

  final HanassikStore store;
  final WorkTemplate template;

  @override
  Widget build(BuildContext context) {
    return RunDetailsSheet(
      title: '진행 업무 시작',
      initialTitle: template.title,
      initialNote: '',
      actionLabel: '시작',
      savingLabel: '시작 중...',
      actionIcon: Icons.play_arrow,
      errorMessage: '진행 업무를 시작하지 못했습니다.',
      onSave: (title, note) => store.startRun(
        template,
        title: title,
        note: note,
      ),
    );
  }
}

class EditRunDetailsSheet extends StatelessWidget {
  const EditRunDetailsSheet({
    super.key,
    required this.store,
    required this.run,
  });

  final HanassikStore store;
  final WorkRun run;

  @override
  Widget build(BuildContext context) {
    return RunDetailsSheet(
      title: '진행 업무 수정',
      initialTitle: run.title,
      initialNote: run.note,
      actionLabel: '저장',
      savingLabel: '저장 중...',
      actionIcon: Icons.edit_outlined,
      errorMessage: '업무 정보를 수정하지 못했습니다.',
      onSave: (title, note) => store.updateRunDetails(
        run.id,
        title: title,
        note: note,
      ),
    );
  }
}

class RunDetailsSheet extends StatefulWidget {
  const RunDetailsSheet({
    super.key,
    required this.title,
    required this.initialTitle,
    required this.initialNote,
    required this.actionLabel,
    required this.savingLabel,
    required this.actionIcon,
    required this.errorMessage,
    required this.onSave,
  });

  final String title;
  final String initialTitle;
  final String initialNote;
  final String actionLabel;
  final String savingLabel;
  final IconData actionIcon;
  final String errorMessage;
  final Future<bool> Function(String title, String note) onSave;

  @override
  State<RunDetailsSheet> createState() => _RunDetailsSheetState();
}

class _RunDetailsSheetState extends State<RunDetailsSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _noteController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle);
    _noteController = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Form(
          key: _formKey,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(
                widget.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(labelText: '업무 제목'),
                maxLength: HanassikStore.maxTitleLength,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  final text = HanassikStore.sanitizeSingleLineText(
                    value ?? '',
                    maxLength: HanassikStore.maxTitleLength + 1,
                  );
                  if (text.isEmpty) {
                    return '업무 제목을 입력하세요.';
                  }
                  if (text.length > HanassikStore.maxTitleLength) {
                    return '업무 제목은 ${HanassikStore.maxTitleLength}자까지 입력할 수 있습니다.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteController,
                decoration: const InputDecoration(labelText: '메모'),
                maxLength: HanassikStore.maxRunNoteLength,
                maxLines: 5,
                minLines: 3,
                textInputAction: TextInputAction.newline,
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.length > HanassikStore.maxRunNoteLength) {
                    return '메모는 ${HanassikStore.maxRunNoteLength}자까지 입력할 수 있습니다.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isSaving ? null : _save,
                  icon: Icon(widget.actionIcon),
                  label: Text(
                    _isSaving ? widget.savingLabel : widget.actionLabel,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_isSaving || !_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final title = HanassikStore.sanitizeSingleLineText(
      _titleController.text,
      maxLength: HanassikStore.maxTitleLength,
    );
    final note = _noteController.text.trim();
    var didPop = false;
    try {
      final saved = await widget.onSave(title, note);
      if (!mounted) {
        return;
      }
      if (saved) {
        final route = ModalRoute.of(context);
        if (route != null && route.isCurrent) {
          didPop = true;
          Navigator.of(context).pop(_RunDetailsResult(title));
        }
      } else {
        _showError(context, widget.errorMessage);
      }
    } on Object {
      if (mounted) {
        _showError(context, widget.errorMessage);
      }
    } finally {
      if (mounted && !didPop) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }
}

class _RunDetailsResult {
  const _RunDetailsResult(this.title);

  final String title;
}

class AddTemplateSheet extends StatefulWidget {
  const AddTemplateSheet({
    super.key,
    required this.store,
    this.template,
  });

  final HanassikStore store;
  final WorkTemplate? template;

  @override
  State<AddTemplateSheet> createState() => _AddTemplateSheetState();
}

class _AddTemplateSheetState extends State<AddTemplateSheet> {
  final _formKey = GlobalKey<FormState>();
  final ScrollController _scrollController = ScrollController();
  late final TextEditingController _titleController;
  late final List<TextEditingController> _stepControllers;
  final List<TextEditingController> _pendingDisposeControllers = [];
  bool _isSaving = false;
  String? _stepsError;

  bool get _isEditing => widget.template != null;

  @override
  void initState() {
    super.initState();
    final template = widget.template;
    _titleController = TextEditingController(text: template?.title ?? '');
    _stepControllers = [
      for (final step in template?.steps ?? const <String>[])
        TextEditingController(text: step),
    ];

    if (_stepControllers.isEmpty) {
      _stepControllers.addAll([
        TextEditingController(),
        TextEditingController(),
        TextEditingController(),
      ]);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _titleController.dispose();
    for (final controller in _stepControllers) {
      controller.dispose();
    }
    for (final controller in _pendingDisposeControllers) {
      controller.dispose();
    }
    _pendingDisposeControllers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Form(
          key: _formKey,
          child: ReorderableListView(
            scrollController: _scrollController,
            buildDefaultDragHandles: false,
            onReorderItem: (oldIndex, newIndex) {
              if (_isSaving) {
                return;
              }
              setState(() {
                final item = _stepControllers.removeAt(oldIndex);
                _stepControllers.insert(newIndex, item);
              });
            },
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _isEditing ? '업무 템플릿 수정' : '업무 템플릿 만들기',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _titleController,
                  decoration: const InputDecoration(labelText: '템플릿 이름'),
                  maxLength: HanassikStore.maxTitleLength,
                  textInputAction: TextInputAction.next,
                  validator: (value) {
                    final text = HanassikStore.sanitizeSingleLineText(
                      value ?? '',
                      maxLength: HanassikStore.maxTitleLength + 1,
                    );
                    if (text.isEmpty) {
                      return '템플릿 이름을 입력하세요.';
                    }
                    if (text.length > HanassikStore.maxTitleLength) {
                      return '템플릿 이름은 ${HanassikStore.maxTitleLength}자까지 입력할 수 있습니다.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
              ],
            ),
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_stepsError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _stepsError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                TextButton.icon(
                  onPressed: _isSaving ||
                          _stepControllers.length >=
                              HanassikStore.maxStepsPerTemplate
                      ? null
                      : _addStep,
                  icon: const Icon(Icons.add),
                  label: const Text('항목 추가'),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isSaving ? null : _save,
                    child: Text(_saveButtonLabel),
                  ),
                ),
              ],
            ),
            children: [
              for (var index = 0; index < _stepControllers.length; index++)
                Padding(
                  key: ObjectKey(_stepControllers[index]),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ReorderableDragStartListener(
                        index: index,
                        enabled: !_isSaving,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16, right: 8),
                          child: Icon(
                            Icons.drag_indicator,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(
                        child: TextFormField(
                          controller: _stepControllers[index],
                          decoration: InputDecoration(
                            labelText: '체크 항목 ${index + 1}',
                          ),
                          maxLength: HanassikStore.maxStepLength,
                          onChanged: (_) => _clearStepsErrorIfNeeded(),
                          textInputAction: index == _stepControllers.length - 1
                              ? TextInputAction.done
                              : TextInputAction.next,
                          validator: (value) {
                            final text = HanassikStore.sanitizeSingleLineText(
                              value ?? '',
                              maxLength: HanassikStore.maxStepLength + 1,
                            );
                            if (text.length > HanassikStore.maxStepLength) {
                              return '체크 항목은 ${HanassikStore.maxStepLength}자까지 입력할 수 있습니다.';
                            }
                            return null;
                          },
                        ),
                      ),
                      if (_stepControllers.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(left: 8, top: 4),
                          child: IconButton(
                            tooltip: '항목 삭제',
                            onPressed: _isSaving || _stepControllers.length <= 1
                                ? null
                                : () => _removeStep(index),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }

    final formValid = _formKey.currentState!.validate();
    final validatedTitle = HanassikStore.sanitizeSingleLineText(
      _titleController.text,
      maxLength: HanassikStore.maxTitleLength + 1,
    );
    final isTitleInvalid = validatedTitle.isEmpty ||
        validatedTitle.length > HanassikStore.maxTitleLength;
    final hasOverlongStep = _stepControllers.any(
      (controller) =>
          HanassikStore.sanitizeSingleLineText(
            controller.text,
            maxLength: HanassikStore.maxStepLength + 1,
          ).length >
          HanassikStore.maxStepLength,
    );

    if (!formValid || isTitleInvalid || hasOverlongStep) {
      if (isTitleInvalid &&
          _scrollController.hasClients &&
          _scrollController.offset > 0) {
        _scrollController.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _formKey.currentState?.validate();
          }
        });
      } else if (formValid && hasOverlongStep) {
        setState(() {
          _stepsError = '체크 항목은 ${HanassikStore.maxStepLength}자까지 입력할 수 있습니다.';
        });
      }
      return;
    }

    final title = HanassikStore.sanitizeSingleLineText(
      _titleController.text,
      maxLength: HanassikStore.maxTitleLength,
    );
    final steps = _stepControllers
        .map(
          (controller) => HanassikStore.sanitizeSingleLineText(
            controller.text,
            maxLength: HanassikStore.maxStepLength,
          ),
        )
        .where((text) => text.isNotEmpty)
        .toList();
    if (steps.isEmpty) {
      setState(() {
        _stepsError = '최소 1개 항목이 필요합니다.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _stepsError = null;
    });

    var didPop = false;
    try {
      final saved = _isEditing
          ? await widget.store.updateTemplate(
              widget.template!.id,
              title,
              steps,
            )
          : await widget.store.addTemplate(title, steps);
      if (!saved) {
        throw StateError(
          _isEditing ? '템플릿 수정에 실패했습니다.' : '템플릿 저장에 실패했습니다.',
        );
      }

      if (mounted) {
        final route = ModalRoute.of(context);
        if (route != null && route.isCurrent) {
          didPop = true;
          Navigator.of(context).pop();
        }
      }
    } on Object {
      if (mounted) {
        _showError(context, '템플릿을 저장하지 못했습니다.');
      }
    } finally {
      if (mounted && !didPop) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  String get _saveButtonLabel {
    if (_isSaving) {
      return _isEditing ? '수정 중...' : '저장 중...';
    }
    return _isEditing ? '수정' : '저장';
  }

  void _addStep() {
    if (_isSaving ||
        _stepControllers.length >= HanassikStore.maxStepsPerTemplate) {
      return;
    }

    setState(() {
      _stepControllers.add(TextEditingController());
      _stepsError = null;
    });
  }

  void _removeStep(int index) {
    if (_isSaving ||
        _stepControllers.length == 1 ||
        index < 0 ||
        index >= _stepControllers.length) {
      return;
    }

    final controller = _stepControllers[index];
    setState(() {
      _stepControllers.removeAt(index);
      _stepsError = null;
    });
    _pendingDisposeControllers.add(controller);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingDisposeControllers.remove(controller)) {
        controller.dispose();
      }
    });
  }

  void _clearStepsErrorIfNeeded() {
    if (_stepsError == null) {
      return;
    }

    final hasStep = _stepControllers.any(
      (controller) => HanassikStore.sanitizeSingleLineText(
        controller.text,
        maxLength: HanassikStore.maxStepLength,
      ).isNotEmpty,
    );
    if (!hasStep) {
      return;
    }

    setState(() {
      _stepsError = null;
    });
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.hasFab = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool hasFab;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          (hasFab ? 96 : 24) + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onAction ??
                    () => DefaultTabController.of(context).animateTo(1),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('삭제'),
        ),
      ],
    ),
  );

  return confirmed ?? false;
}

void _showError(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(content: Text(message)),
    );
}

String _formatRunTimes(WorkRun run) {
  final startedAt = _formatDateTime(run.startedAt);
  final endedAt = run.endedAt;
  if (endedAt == null) {
    return '$startedAt 시작';
  }

  return '$startedAt 시작 · ${_formatDateTime(endedAt)} 종료';
}

String _formatDateTime(DateTime value) {
  String twoDigits(int number) => number.toString().padLeft(2, '0');

  return '${value.year}.${twoDigits(value.month)}.${twoDigits(value.day)} '
      '${twoDigits(value.hour)}:${twoDigits(value.minute)}';
}

Future<void> _clearPickerTemporaryFiles() async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return;
  }
  try {
    await FilePicker.clearTemporaryFiles();
  } on Object {
    // The operating system can still evict the temporary cache.
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await PickerCacheBridge.clearPickerCache();
    } on Object {
      // The operating system can still evict the temporary cache.
    }
  }
}
