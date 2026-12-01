import 'dart:async';
import 'domain.dart';
import 'journal.dart';
import 'services.dart';

/// 本机 SQLite 检查点驱动的通用分幕提取器，支持任意兼容模型、并发提炼、暂停恢复与失败幕单独重试。
class OrganizeTask {
  OrganizeTask(this.journal, this.model);
  final Journal journal;
  final ModelService model;

  /// 持久化本次分幕整理的对话幕列表与初始检查点，不依赖任何专有云端队列。
  static Future<void> start(
    Journal journal,
    String who,
    List<List<Doc>> scenes,
    Doc modelConfig,
  ) => journal.checkpoint(
    null,
    {
      'who': who,
      'model': str(modelConfig['model']),
      'base': str(modelConfig['base']),
      'attempt': uid(),
      'phase': 'running',
      'done': <int>[],
      'failed': <int>[],
      'saved': 0,
      'factsAdded': 0,
      'pendingAdded': 0,
      'total': scenes.fold<int>(0, (sum, g) => sum + g.length),
      'count': scenes.length,
    },
    sources: [
      for (final g in scenes) [for (final m in g) m['id'] as String],
    ],
  );

  /// 将任务标记为暂停，当前在途的单幕完成后即安全停在检查点。
  Future<void> pause(Doc job) async {
    if (job['phase'] != 'running') return;
    await journal.checkpoint(job, {...job, 'phase': 'paused'});
  }

  /// 从暂停或部分失败状态恢复继续处理剩余未完成的对话幕。
  Future<void> resume(Doc job) async {
    if (!['paused', 'partial'].contains(job['phase'])) return;
    final next = {
      ...job,
      'phase': 'running',
      'failed': <int>[],
    }..remove('reason');
    await journal.checkpoint(job, next);
  }

  /// 读取单幕原话实体，若原话在整理中途被用户手动清空则跳过空项。
  List<Doc> _resolveSceneMessages(String who, List<String> ids) => [
    for (final id in ids) ?journal.get(who, 'message', id),
  ];

  /// 提取当前已保存的可聚合槽位摘要简表，辅助模型准确判断追加（append）或覆盖（replace）。
  List<Doc> _existingSlotDigest(String who) => [
    for (final f in journal.rows(who, 'memory'))
      if (f['status'] == 'saved' && sectionOf(f) != ProfileSection.shares)
        {
          'section': sectionOf(f).name,
          'slot': f['slot'],
          'summary': f['summary'],
        },
  ];

  /// 推进当前分幕任务直至全部完成、被用户暂停或遇到不可继续的网络/鉴权异常。
  Future<void> advance({
    int concurrency = 2,
    bool Function()? isCancelled,
  }) async {
    final groups = journal.organizeSources;
    var job = journal.organizeTask;
    if (job == null || job['phase'] != 'running') return;

    final who = str(job['who']);
    final done = (job['done'] as List? ?? const []).cast<int>().toSet();
    final failed = <int>{};
    String? lastError;

    final pendingIndices = <int>[
      for (var i = 0; i < groups.length; i++)
        if (!done.contains(i)) i,
    ];

    // 按小并发窗口分批推进：既比单线程串行快一倍，又能每完成一轮立即写入检查点并响应暂停。
    final step = concurrency < 1 ? 1 : concurrency;
    for (var offset = 0; offset < pendingIndices.length; offset += step) {
      final latestJob = journal.organizeTask;
      if (latestJob == null ||
          latestJob['attempt'] != job!['attempt'] ||
          latestJob['phase'] != 'running' ||
          (isCancelled?.call() ?? false)) {
        return;
      }
      job = latestJob;

      final sliceIndices = pendingIndices.sublist(
        offset,
        (offset + step) > pendingIndices.length
            ? pendingIndices.length
            : (offset + step),
      );
      final digest = _existingSlotDigest(who);

      final outcomes = await Future.wait(
        sliceIndices.map((sceneIndex) async {
          final messages = _resolveSceneMessages(who, groups[sceneIndex]);
          if (messages.isEmpty) {
            return (
              index: sceneIndex,
              messages: const <Doc>[],
              facts: const <Doc>[],
              error: null as String?,
            );
          }
          try {
            final collected = <Doc>[];
            await for (final sub in model.extractBatches(
              messages,
              existingDigest: digest,
            )) {
              collected.addAll(sub.facts);
            }
            return (
              index: sceneIndex,
              messages: messages,
              facts: collected,
              error: null as String?,
            );
          } catch (e) {
            final msg = e is FormatException
                ? e.message
                : '网络或模型请求异常，未完成的对话幕已保留。';
            return (
              index: sceneIndex,
              messages: messages,
              facts: const <Doc>[],
              error: msg,
            );
          }
        }),
      );

      for (final item in outcomes) {
        final currentJob = journal.organizeTask;
        if (currentJob == null || currentJob['attempt'] != job!['attempt']) {
          return;
        }
        job = currentJob;
        if (item.error != null) {
          failed.add(item.index);
          lastError = item.error;
          continue;
        }
        done.add(item.index);
        final nextMeta = {
          ...job,
          'done': done.toList()..sort(),
          'failed': failed.toList()..sort(),
          'saved': (job['saved'] as int? ?? 0) + item.messages.length,
        };
        final delta = await journal.archive(
          who,
          item.messages,
          item.facts,
          task: job,
          nextTask: nextMeta,
        );
        job = journal.organizeTask;
        if (job != null && (delta.saved > 0 || delta.pending > 0)) {
          await journal.checkpoint(job, {
            ...job,
            'factsAdded': (job['factsAdded'] as int? ?? 0) + delta.saved,
            'pendingAdded': (job['pendingAdded'] as int? ?? 0) + delta.pending,
          });
          job = journal.organizeTask;
        }
      }

      // 若连续全部失败（例如 API Key 无效或断网），提前中止剩余批次避免无效刷错。
      if (outcomes.every((o) => o.error != null)) {
        break;
      }
    }

    final finalJob = journal.organizeTask;
    if (finalJob == null ||
        finalJob['attempt'] != job?['attempt'] ||
        finalJob['phase'] == 'paused') {
      return;
    }
    final allDone = done.length >= groups.length;
    await journal.checkpoint(finalJob, {
      ...finalJob,
      'done': done.toList()..sort(),
      'failed': failed.toList()..sort(),
      'phase': allDone ? 'complete' : 'partial',
      if (!allDone && lastError != null) 'reason': lastError,
    });
  }
}
