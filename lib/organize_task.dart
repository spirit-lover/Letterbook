import 'dart:convert';
import 'domain.dart';
import 'journal.dart';
import 'services.dart';

/// 远端任务按本机 SQLite 的阶段推进。每次重新打开使用原来的模型、批次和提交标识。
class OrganizeTask {
  OrganizeTask(this.journal, this.api);
  final Journal journal;
  final BatchApi api;

  /// 先持久化用户确认的范围，任何上传都发生在事务成功之后。
  static Future<void> start(
    Journal journal,
    String who,
    List<List<Doc>> groups,
    String model,
  ) => journal.checkpoint(
    null,
    {
      'who': who,
      'model': model,
      'attempt': uid(),
      'phase': 'upload',
      'done': <int>[],
      'saved': 0,
      'total': groups.fold<int>(0, (sum, g) => sum + g.length),
      'count': groups.length,
    },
    sources: [
      for (final g in groups) [for (final m in g) m['id'] as String],
    ],
  );

  /// 重试只包含尚未原子入库的输入，保留模型及原有来源编号。
  Future<void> retry(Doc job) async {
    if (job['phase'] != 'partial') return;
    final next = {
      ...job,
      'attempt': uid(),
      'phase': 'upload',
      'processed': 0,
      'prior': (job['done'] as List).length,
    };
    for (final field in ['file', 'remote', 'reason', 'cleanup', 'receipt']) {
      next.remove(field);
    }
    await journal.checkpoint(job, next);
  }

  /// 映射里的每个位置与模型的 m1、m2 等编号严格对应，缺项时保护来源关系。
  List<Doc> _messages(String who, List<String> ids) => [
    for (final id in ids)
      journal.get(who, 'message', id) ??
          (throw const FormatException('当前档案缺少本批原话，无法关联整理结果。')),
  ];

  /// 一次推进到下一次需要等待的位置；查询阶段每次仅轮询一次。
  Future<void> advance() async {
    final groups = journal.organizeSources;
    var job = journal.organizeTask;
    if (job == null) return;
    // 读取 Keychain 中的当前凭据，但与模型相关的请求始终使用任务创建时的 ID。
    if (api.model.config['model'] != job['model']) {
      throw const FormatException('任务模型与提交记录不一致。');
    }
    while (job != null) {
      final current = job, phase = current['phase'];
      final attempt = current['attempt'] as String;
      switch (phase) {
        case 'upload':
          final lines = StringBuffer();
          final done = (current['done'] as List).toSet();
          for (var i = 0; i < groups.length; i++) {
            if (done.contains(i)) continue;
            lines.writeln(
              jsonEncode({
                'custom_id': 'g$i',
                'method': 'POST',
                'url': '/v1/chat/completions',
                'body': api.model.extractionBody(
                  _messages(current['who'], groups[i]),
                ),
              }),
            );
          }
          final file = await api.upload(attempt, lines.toString());
          await journal.checkpoint(current, {
            ...current,
            'file': file,
            'phase': 'ready',
          });
        case 'ready':
          // 先记下即将创建。即使回执丢失或被杀进程，也先查远端再允许重发。
          await journal.checkpoint(current, {...current, 'phase': 'creating'});
          final creating = journal.organizeTask!;
          try {
            final id = await api.create(creating['file'], attempt);
            await journal.checkpoint(creating, {
              ...creating,
              'phase': 'remote',
              'remote': id,
            });
          } on BatchHttpError catch (e) {
            if (e.status >= 400 &&
                e.status < 500 &&
                e.status != 408 &&
                e.status != 409) {
              await journal.checkpoint(creating, {
                ...creating,
                'phase': 'ready',
              });
            }
            rethrow;
          }
        case 'creating':
          final id = await api.find(current['file'], attempt);
          if (id == null) {
            throw const FormatException(
              '创建回执尚未确认，OpenAI 任务列表暂未找到此次提交。请稍后核对；若已确认未受理，可重新提交。',
            );
          }
          await journal.checkpoint(current, {
            ...current,
            'phase': 'remote',
            'remote': id,
          });
        case 'remote':
          final status = await api.status(current['remote']);
          final state = status['status'];
          final counts = status['request_counts'];
          final processed = counts is Map
              ? (counts['completed'] as int? ?? 0) +
                    (counts['failed'] as int? ?? 0)
              : 0;
          if ([
            'validating',
            'in_progress',
            'finalizing',
            'cancelling',
          ].contains(state)) {
            if (current['processed'] != processed) {
              await journal.checkpoint(current, {
                ...current,
                'processed': processed,
              });
            }
            return;
          }
          if (![
            'completed',
            'expired',
            'failed',
            'cancelled',
          ].contains(state)) {
            throw const FormatException('OpenAI 返回了无法识别的任务状态。');
          }
          // 只持久化取回结果所需的字段，避免保存可能含原文的服务端错误说明。
          final errors = status['errors'];
          final details = errors is Map ? errors['data'] : null;
          final first = details is List ? details.firstOrNull : null;
          await journal.checkpoint(current, {
            ...current,
            'phase': 'import',
            'processed': processed,
            'receipt': {
              'status': state,
              'output_file_id': status['output_file_id'],
              'error_file_id': status['error_file_id'],
              'code': first is Map ? first['code'] : null,
            },
          });
        case 'import':
          await _import(current, groups, current['receipt']);
        case 'cleanup':
          final files = (current['cleanup'] as List).cast<String>();
          if (files.isNotEmpty) {
            await api.deleteFile(files.first);
            await journal.checkpoint(current, {
              ...current,
              'cleanup': files.sublist(1),
            });
          } else {
            final complete = current['saved'] == current['total'];
            await journal.checkpoint(current, {
              ...current,
              'phase': complete ? 'complete' : 'partial',
            });
          }
        case 'complete':
        case 'partial':
          return;
        default:
          throw const FormatException('本机整理任务状态异常。');
      }
      job = journal.organizeTask;
    }
  }

  /// 用户明确重发时再次核对，找到已有任务就接回，避免创建第二份。
  Future<void> resubmitUnconfirmed(Doc job) async {
    final id = await api.find(job['file'], job['attempt']);
    await journal.checkpoint(job, {
      ...job,
      'phase': id == null ? 'ready' : 'remote',
      'remote': ?id,
    });
  }

  /// 先收全收据，再按输入顺序入账；失败批次保留给用户选择重试。
  Future<void> _import(
    Doc initial,
    List<List<String>> groups,
    Doc status,
  ) async {
    final byGroup = <String, Doc>{};
    final files = <String>{initial['file']};
    String? fileIssue;
    for (final key in ['output_file_id', 'error_file_id']) {
      final file = status[key];
      if (file is! String || file.isEmpty) continue;
      files.add(file);
      try {
        final result = await api.results(file);
        if (result.malformed) fileIssue = '结果文件中有无法解析的批次。';
        for (final row in result.rows) {
          if (row['custom_id'] is String) {
            byGroup.putIfAbsent(row['custom_id'], () => row);
          }
        }
      } on BatchHttpError catch (e) {
        if (e.status != 404) rethrow;
        // 同一项目仍可读取任务时，过期的文件才按缺失结果处理。换错 Key 时保留检查点。
        await api.status(initial['remote']);
        fileIssue = '远端结果文件已不可取回。';
      }
    }
    Doc job = initial;
    final done = (job['done'] as List).cast<int>().toSet();
    String reason = status['code'] != null
        ? batchErrorMessage(0, status['code'])
        : switch (status['status']) {
            'expired' => '24 小时处理窗口已到期。',
            'cancelled' => '远端任务已取消。',
            _ => '部分批次没有返回有效结果。',
          };
    reason = fileIssue ?? reason;
    for (var i = 0; i < groups.length; i++) {
      if (done.contains(i)) continue;
      final row = byGroup['g$i'];
      if (row == null) continue;
      final response = row['response'], error = row['error'];
      if (response is! Map || response['status_code'] != 200) {
        final body = response is Map ? response['body'] : null;
        final detail = error is Map
            ? error
            : (body is Map ? body['error'] : null);
        reason = batchErrorMessage(
          response is Map ? response['status_code'] as int? ?? 0 : 0,
          detail is Map ? detail['code'] : null,
        );
        continue;
      }
      final messages = _messages(job['who'], groups[i]);
      late List<Doc> facts;
      try {
        final body = response['body'];
        if (body is! Doc) throw const FormatException('模型响应缺少正文。');
        facts = api.model.extractionFacts(messages, decodeChatAnswer(body));
      } on FormatException catch (e) {
        reason = e.message;
        continue;
      }
      done.add(i);
      await journal.archive(
        job['who'],
        messages,
        facts,
        task: job,
        nextTask: {
          ...job,
          'done': done.toList(),
          'saved': (job['saved'] as int) + messages.length,
        },
      );
      job = journal.organizeTask!;
    }
    await journal.checkpoint(job, {
      ...job,
      'phase': 'cleanup',
      'cleanup': files.toList(),
      'reason': reason,
    });
  }
}
