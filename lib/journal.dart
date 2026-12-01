import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';
import 'memory_rules.dart';

part 'journal_migration.dart';

const globalScope = '';
const builtinPersonas = [
  {'id': 'direct', 'name': '自然直接', 'instruction': '自然简短，像日常说话，不用昵称。'},
  {'id': 'warm', 'name': '温柔体贴', 'instruction': '先接住感受，语气温和，不替对方下结论。'},
  {'id': 'playful', 'name': '轻松幽默', 'instruction': '轻松俏皮，不挖苦对方，严肃话题认真回应。'},
];

/// 一条事务修改按档案、类型、稳定 ID 寻址。
typedef Change = ({String scope, String kind, Doc doc});

/// 统一入账和读库的记录格式；回复页输入框与候选均不持久化，离开即清空。
Change change(String scope, String kind, Doc doc) => (
  scope: scope,
  kind: kind,
  doc: kind == 'draft'
      ? ({...doc, 'input': '', 'notes': '', 'options': <Doc>[]}
          ..remove('generatedFor'))
      : doc,
);

/// SQLite 是真机持久层；交互演示和纯业务测试使用同一套事务逻辑的内存实例。
class Journal extends ChangeNotifier {
  Journal._(this.db);
  final Database? db;
  Map<String, Map<String, Map<String, Doc>>> _state = {};
  final Map<String, List<Doc>> _orderedMessages = {};
  final Map<String, Map<(String, String), List<Doc>>> _chatTimelines = {};
  Future<void> _queue = Future.value();

  /// 打开并恢复手帐，首次运行创建三个可编辑人设。
  static Future<Journal> open({
    DatabaseFactory? factory,
    bool memory = false,
  }) async {
    Database? db;
    if (!memory) {
      final f = factory ?? databaseFactory;
      db = await f.openDatabase(
        '${await f.getDatabasesPath()}/letterbook.sqlite',
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE records(scope TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(scope,kind,id))',
          ),
        ),
      );
    }
    final j = Journal._(db);
    if (db != null) {
      for (final row in await db.query('records', orderBy: 'rowid')) {
        j._apply(
          change(
            row['scope'] as String,
            row['kind'] as String,
            jsonDecode(row['data'] as String) as Doc,
          ),
        );
      }
      if (j.get('', 'setting', _upgradeMarker) == null) {
        final upgrade = _legacyUpgrade(j);
        await j._commit(upgrade.writes, remove: upgrade.removals);
      }
    }
    if (j.rows('', 'persona').isEmpty) {
      await j.save([
        for (final p in builtinPersonas) change('', 'persona', Map.of(p)),
      ]);
    }
    return j;
  }

  /// 在内存索引中应用已经成功提交的记录，并在原话变更时失效对应人物的查询缓存。
  void _apply(Change c) {
    ((_state[c.scope] ??= {})[c.kind] ??= {})[c.doc['id'] as String] = c.doc;
    if (c.kind == 'message') _invalidateMessageCaches(c.scope);
  }

  /// 清理指定人物的有序原话和会话时间线缓存，避免原话增删改后读到陈旧索引。
  void _invalidateMessageCaches(String scope) {
    _orderedMessages.remove(scope);
    _chatTimelines.remove(scope);
  }

  /// 读取指定档案的同类记录。
  List<Doc> rows(String scope, String kind) =>
      _state[scope]?[kind]?.values.toList() ?? [];

  /// 返回按真实时间稳定排序的原话只读列表并按人物缓存，避免搜索和重绘时重复全量排序。
  List<Doc> orderedMessages(String who) => _orderedMessages.putIfAbsent(who, () {
    final messages = rows(who, 'message').indexed.toList();
    messages.sort((a, b) {
      final byTime = str(a.$2['time']).compareTo(str(b.$2['time']));
      return byTime == 0 ? a.$1.compareTo(b.$1) : byTime;
    });
    return List.unmodifiable([for (final (_, message) in messages) message]);
  });

  /// 在指定档案内解析引用，禁止意外跨人物匹配。
  Doc? get(String scope, String kind, String id) => _state[scope]?[kind]?[id];
  String get current => str(get('', 'setting', 'current')?['value']);

  /// 串行提交写入和恢复操作，失败后允许后续操作继续。
  Future<void> _serial(Future<void> Function() work) {
    final task = _queue.then((_) => work());
    _queue = task.then((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  /// 单次保存全部变更，数据库完成后才通知页面。
  Future<void> save(List<Change> changes) => _serial(() => _commit(changes));

  /// 写数据库和内存索引；恢复时在同一事务中替换。
  Future<void> _commit(
    List<Change> items, {
    bool replace = false,
    List<Change> remove = const [],
  }) async {
    if (db != null) {
      await db!.transaction((tx) async {
        if (replace) await tx.delete('records');
        final batch = tx.batch();
        for (final c in items) {
          // 更新摘要或旧库迁移时保留行序，使重开的列表与内存中一致。
          batch.rawInsert(
            'INSERT INTO records(scope,kind,id,data) VALUES(?,?,?,?) '
            'ON CONFLICT(scope,kind,id) DO UPDATE SET data=excluded.data',
            [c.scope, c.kind, c.doc['id'], jsonEncode(c.doc)],
          );
        }
        for (final c in remove) {
          batch.delete(
            'records',
            where: 'scope=? AND kind=? AND id=?',
            whereArgs: [c.scope, c.kind, c.doc['id']],
          );
        }
        await batch.commit(noResult: true);
      });
    }
    if (replace) {
      _state = {};
      _orderedMessages.clear();
      _chatTimelines.clear();
    }
    for (final c in items) {
      _apply(c);
    }
    for (final c in remove) {
      _state[c.scope]?[c.kind]?.remove(c.doc['id']);
      if (c.kind == 'message') _invalidateMessageCaches(c.scope);
    }
    notifyListeners();
  }

  /// 创建人物并在同一事务中切到新档案。
  Future<void> addPerson(String name) {
    final id = uid();
    return save([
      change('', 'person', {'id': id, 'name': name.trim()}),
      change('', 'setting', {'id': 'current', 'value': id}),
    ]);
  }

  /// 选择已有档案，重启后返回到同一人。
  Future<void> select(String id) => save([
    change('', 'setting', {'id': 'current', 'value': id}),
  ]);

  /// 分人物保存人设和参考资料，输入框内容、截图及候选回复均不持久化。
  Future<void> saveDraft(String who, Doc fields) => _serial(() async {
    if (get('', 'person', who) == null) return;
    final draft = {
      'id': 'reply',
      'persona': 'direct',
      'context': <String>[],
      'memories': <String>[],
      ...?get(who, 'draft', 'reply'),
      ...fields,
      'input': '',
      'notes': '',
    };
    await _commit([change(who, 'draft', draft)]);
  });

  /// 消息按稳定来源 ID 去重，保存后立即出现分享索引；不推断喜好。
  Future<int> importMessages(
    String who,
    List<Doc> messages, {
    Doc? mapping,
    String? manualTopic,
    Map<String, String> manualLinks = const {},
  }) async {
    var added = 0;
    await _serial(() async {
      final existing = mapping == null
          ? null
          : get('', 'mapping', mapping['id']);
      if (existing != null &&
          (existing['person'] != who || existing['self'] != mapping?['self'])) {
        throw const FormatException('这个会话已绑定其他档案或账号，请核对后再导入。');
      }
      final seen = <String>{}, changes = <Change>[];
      for (final m in messages) {
        final id = m['id'] as String;
        if (!seen.add(id)) continue;
        final old = get(who, 'message', id);
        if (old != null) {
          if (manualLinks.containsKey(id)) {
            changes.add(
              change(who, 'message', {...old, 'reply': manualLinks[id]}),
            );
          }
          continue;
        }
        if (manualTopic != null) {
          changes.add(
            change(who, 'memory', {
              'id': 'manual:$id',
              'speaker': m['speaker'],
              'topic': manualTopic,
              'slot': '手记',
              'summary': m['text'],
              'sources': [id],
              'status': 'saved',
              'locked': true,
            }),
          );
        }
        changes.add(change(who, 'message', m));
        added++;
        if (m['share'] == true) {
          changes.add(
            change(who, 'memory', {
              'id': 'share:$id',
              'speaker': m['speaker'],
              'topic': topics.last,
              'slot': '分享',
              'summary': str(m['title']).isNotEmpty ? m['title'] : m['text'],
              'sources': [id],
              'status': 'saved',
              'locked': false,
            }),
          );
        }
      }
      if (get('', 'person', who) == null) {
        throw const FormatException('当前人物已不存在。');
      }
      if (mapping != null) changes.add(change('', 'mapping', mapping));
      await _commit(changes);
    });
    return added;
  }

  /// 批任务使用本机设置记录，在备份白名单之外；清空后释放原话映射。
  Doc? get organizeTask {
    final job = get('', 'setting', 'organize');
    return job?['attempt'] == null ? null : job;
  }

  /// 原话映射只在提交时写一次，后续各批仅更新较小的进度记录。
  List<List<String>> get organizeSources {
    final data =
        get('', 'setting', 'organizeSources')?['groups'] as List? ?? [];
    return [for (final group in data) (group as List).cast<String>()];
  }

  /// 在同一事务中保存状态和必要的映射；拒绝用旧任务覆盖恢复后的档案。
  Future<void> checkpoint(
    Doc? previous,
    Doc? next, {
    List<List<String>>? sources,
  }) => _serial(() async {
    _checkTask(previous);
    await _commit([
      change('', 'setting', {'id': 'organize', ...?next}),
      if (sources != null || next == null)
        change('', 'setting', {
          'id': 'organizeSources',
          'groups': sources ?? [],
        }),
    ]);
  });

  /// 数据恢复或其他调用若已更换任务，这次迟到的结果就不能入账。
  void _checkTask(Doc? expected) {
    if (!identical(organizeTask, expected)) {
      throw const FormatException('整理任务已更新，请重新打开查看。');
    }
  }

  /// 校验摘录逐字来自本次选中的原文。冲突和非本人陈述需要人为取舍。
  Future<void> archive(
    String who,
    List<Doc> selected,
    List<Doc> proposals, {
    Doc? task,
    Doc? nextTask,
  }) => _serial(() async {
    if (task != null) _checkTask(task);
    final allowed = {for (final m in selected) m['id']: m};
    final memories = {for (final f in rows(who, 'memory')) f['id']: f};
    final changes = <Change>[];
    // 模型可能逆序返回；先处理较早原话，后续事件引用才能解析到本地记录。
    final ordered =
        proposals
            .where((p) => allowed.containsKey(p['source']))
            .indexed
            .toList()
          ..sort((a, b) {
            final byTime = timeValue(
              allowed[a.$2['source']]!['time'],
            ).compareTo(timeValue(allowed[b.$2['source']]!['time']));
            return byTime == 0 ? a.$1.compareTo(b.$1) : byTime;
          });
    for (final (_, p) in ordered) {
      final m = allowed[p['source']],
          quote = str(p['quote']),
          summary = str(p['summary']).trim(),
          slot = str(p['slot']).trim();
      if (m == null ||
          quote.trim().isEmpty ||
          !str(m['authored'] ?? m['text']).contains(quote) ||
          summary.isEmpty ||
          slot.isEmpty ||
          !topics.take(5).contains(p['topic'])) {
        continue;
      }
      if (get(who, 'message', m['id']) == null) continue;
      // 标题和卡片描述是分享内容；个人喜好需要独立发言作为依据。
      if (m['share'] == true) continue;
      final fields = memoryFields(p, m);
      if (fields['kind'] == 'feeling') continue;
      final candidate = <String, dynamic>{
        ...fields,
        'speaker': m['speaker'],
        'topic': isHealthMemory(fields) ? topics[4] : p['topic'],
        'slot': slot,
        'sources': [m['id']],
        'direct': p['clear'] == true && p['subject'] == 'speaker',
        'locked': false,
      };
      // 锁定的源句不因模型改写标题、槽位或摘要而复活。
      if (memories.values.any(
        (f) =>
            f['locked'] == true &&
            ((f['sources'] as List).contains(m['id']) ||
                (f['reviewedSources'] as List? ?? []).contains(m['id'])),
      )) {
        continue;
      }
      final same = memories.values
          .where((f) => sameMemoryMatter(f, candidate))
          .toList();
      if (same.any(
        (f) =>
            (f['sources'] as List).contains(m['id']) ||
            (f['eventSources'] as List? ?? []).contains(m['id']),
      )) {
        continue;
      }
      final f = isHealthMemory(candidate)
          ? _archiveEvent(
              who,
              candidate,
              m,
              str(p['episode'] ?? 'unspecified'),
              same,
              m['reply'] != '' && m['reply'] != null
                  ? m['reply']
                  : p['continuesSource'],
            )
          : _archiveFact(who, candidate, m, same);
      if (f == null) continue;
      memories[f['id']] = f;
      changes.add(change(who, 'memory', f));
    }
    // 成功标记与记忆原子提交；空结果同样推进进度。
    if (nextTask != null) {
      changes.add(change('', 'setting', {...nextTask, 'id': 'organize'}));
    }
    await _commit(changes);
  });

  /// 返回某条记忆最新的真实原话，兼容旧记录中的多个来源。
  Doc _latest(String who, Doc f) => (f['sources'] as List)
      .map((id) => get(who, 'message', id)!)
      .reduce((a, b) => compareEvidence(a, b) >= 0 ? a : b);

  /// 同义事实仅更新最新依据。推测或转述独立待确认，不能替换本人的陈述。
  Doc? _archiveFact(String who, Doc candidate, Doc m, List<Doc> same) {
    final direct = candidate['direct'] == true;
    final equal = same.where(
      (f) => (f['meaning'] ?? f['summary']) == candidate['meaning'],
    );
    if (equal.any(
      (f) =>
          f['status'] == 'ignored' &&
          (f['direct'] == null || f['direct'] == direct),
    )) {
      return null;
    }
    final match = direct
        ? equal
              .where(
                (f) =>
                    f['status'] != 'past' &&
                    (f['direct'] ?? (f['status'] == 'saved')) == direct,
              )
              .firstOrNull
        : null;
    if (match != null) {
      if (compareEvidence(m, _latest(who, match)) <= 0) return null;
      if (match['locked'] == true) {
        return {
          ...match,
          'reviewedSources': match['reviewedSources'] ?? match['sources'],
          'sources': [m['id']],
        };
      }
      return {...match, ...candidate, 'id': match['id']};
    }
    final conflict = same.any((f) => f['status'] == 'saved');
    // 晚到的旧原话不能把已经人工替换的历史说法重新送回确认队列。
    if (equal.any((f) => f['status'] == 'past') &&
        same.any(
          (f) =>
              f['status'] == 'saved' &&
              compareEvidence(m, _latest(who, f)) <= 0,
        )) {
      return null;
    }
    return {
      ...candidate,
      'id': uid(),
      'status': direct && !conflict ? 'saved' : 'pending',
    };
  }

  /// 起始日、直接回复或明确延续可以关联同一次事件；没有锚点时交给用户判断。
  Doc? _archiveEvent(
    String who,
    Doc candidate,
    Doc m,
    String relation,
    List<Doc> same,
    String? linkedSource,
  ) {
    final event = {...candidate, 'relation': relation};
    final direct = candidate['direct'] == true;
    final start = candidate['startedOn'];
    final known = same
        .where((f) => f['direct'] != false && f['status'] != 'past')
        .toList();
    final saved = known.where((f) => f['status'] == 'saved').toList();
    Doc? match;
    if (direct && relation != 'separate') {
      final linked = known.where(
        (f) =>
            linkedSource != null &&
            relation == 'continuing' &&
            ((f['eventSources'] as List? ?? []).contains(linkedSource) ||
                (f['sources'] as List).contains(linkedSource) ||
                (f['reviewedSources'] as List? ?? []).contains(linkedSource)) &&
            (start == null ||
                f['startedOn'] == null ||
                start == f['startedOn']),
      );
      final anchored = linked.isNotEmpty
          ? linked
          : known.where((f) => start != null && start == f['startedOn']);
      if (anchored.length == 1) match = anchored.single;
      if (match == null &&
          relation == 'continuing' &&
          linkedSource == null &&
          start == null &&
          str(m['time']).isNotEmpty) {
        final prior = _priorMessage(who, m)?['id'];
        final earlier = known.where(
          (f) =>
              (f['sources'] as List).contains(prior) ||
              (f['eventSources'] as List? ?? []).contains(prior),
        );
        if (earlier.length == 1) {
          match = earlier.single;
        }
      }
      // 先整理了“这次还没好”，随后才补导起始原话，也可以建立同一次关系。
      if (match == null &&
          relation == 'new' &&
          saved.length == 1 &&
          known.length == 1) {
        final later = saved.single;
        if (later['relation'] == 'continuing' &&
            later['startedOn'] == null &&
            _priorMessage(who, _latest(who, later))?['id'] == m['id']) {
          match = later;
        }
      }
    }
    if (match != null) {
      if (match['status'] == 'ignored') return null;
      final newer = compareEvidence(m, _latest(who, match)) > 0;
      return {
        ...match,
        // 详情只展示最新原话。事件成员 ID 用于重试去重和后续明确引用。
        'eventSources': {
          ...?match['eventSources'] as List?,
          ...match['sources'],
          m['id'],
        }.toList(),
        if (newer && match['locked'] != true) ...candidate,
        if (newer && match['locked'] == true) ...{
          'reviewedSources': match['reviewedSources'] ?? match['sources'],
          'sources': [m['id']],
        },
        'startedOn': ?start,
        if (relation == 'new' &&
            !['new', 'separate'].contains(match['relation'])) ...{
          'relation': relation,
        },
      };
    }
    final newDate =
        start != null && known.every((f) => f['startedOn'] != start);
    final independent =
        relation == 'separate' ||
        relation == 'new' && (start == null || newDate) ||
        newDate && known.every((f) => f['startedOn'] != null);
    return {
      ...event,
      'id': uid(),
      'status': direct && (known.isEmpty || independent) ? 'saved' : 'pending',
    };
  }

  /// 按会话分组并按证据顺序懒加载时间线索引，用于将前驱原话查找从 O(N) 降为 O(log K)。
  Map<(String, String), List<Doc>> _timelinesFor(String who) =>
      _chatTimelines.putIfAbsent(who, () {
        final grouped = <(String, String), List<Doc>>{};
        for (final m in rows(who, 'message')) {
          if (str(m['time']).isEmpty) continue;
          final key = (str(m['platform']), str(m['chat']));
          (grouped[key] ??= []).add(m);
        }
        for (final list in grouped.values) {
          list.sort(compareEvidence);
        }
        return grouped;
      });

  /// 仅用同会话中紧邻的上下文解析“这次还没好”，不按间隔天数划分事件。
  Doc? _priorMessage(String who, Doc next) {
    if (str(next['time']).isEmpty) return null;
    final timeline =
        _timelinesFor(who)[(str(next['platform']), str(next['chat']))];
    if (timeline == null || timeline.isEmpty) return null;
    // 在有序会话时间线中二分定位最后一个严格早于 next 的原话，与线性扫描语义完全一致。
    var lo = 0, hi = timeline.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (compareEvidence(timeline[mid], next) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo > 0 ? timeline[lo - 1] : null;
  }

  /// 单条采用、忽略和修订与批处理共享串行事务，防止用过期详情覆盖新决定。
  Future<void> review(String who, Doc f, String status, String summary) =>
      _review(who, [f['id']], status, edit: summary, expected: f);

  /// 批量处理当前档案的待确认 ID，所有校验和写入都在同一个队列操作中。
  Future<void> reviewPending(String who, Iterable<String> ids, String status) =>
      _review(who, ids.toSet().toList(), status);

  /// 用户明确关联两条健康记录后，保留目标 ID、已知开始日及最新原话。
  Future<void> mergePendingEvent(
    String who,
    Doc pending,
    Doc target,
  ) => _serial(() async {
    if (!identical(get(who, 'memory', pending['id']), pending) ||
        !identical(get(who, 'memory', target['id']), target) ||
        pending['status'] != 'pending' ||
        target['status'] != 'saved' ||
        !isHealthMemory(pending) ||
        !sameMemoryMatter(pending, target)) {
      throw const FormatException('事件已经更新，请重新选择。');
    }
    final latest = _latest(who, pending);
    final newer = compareEvidence(latest, _latest(who, target)) > 0;
    final start = target['startedOn'] ?? pending['startedOn'];
    await _commit(
      [
        change(who, 'memory', {
          ...target,
          if (newer && target['locked'] != true) 'summary': pending['summary'],
          'startedOn': ?start,
          'sources': [if (newer) latest['id'] else _latest(who, target)['id']],
          'reviewedSources': {
            ...?target['reviewedSources'] as List?,
            ...target['sources'],
            ...pending['sources'],
            ...?pending['eventSources'] as List?,
          }.toList(),
          'locked': true,
          'direct': true,
        }),
      ],
      remove: [change(who, 'memory', pending)],
    );
  });

  /// 批量采用前给出可定位的冲突项；健康事件可以逐次独立采用。
  String? reviewConflict(Iterable<Doc> items) {
    final seen = <(String, String, String), Doc>{};
    for (final f in items.where((f) => !isHealthMemory(f))) {
      final key = (
        str(f['speaker']),
        str(f['topic']),
        str(f['item'] ?? f['slot']),
      );
      final previous = seen[key];
      if (previous != null &&
          (previous['meaning'] ?? previous['summary']) !=
              (f['meaning'] ?? f['summary'])) {
        return '${f['speaker']} · ${f['topic']} · ${key.$3}：“${previous['summary']}”和“${f['summary']}”。请只选其中一条采用。';
      }
      seen[key] = f;
    }
    return null;
  }

  /// 读取最新状态后一次提交；只有采用普通事实的替代说法时才将原值转为历史。
  Future<void> _review(
    String who,
    List<String> ids,
    String status, {
    String? edit,
    Doc? expected,
  }) => _serial(() async {
    final selected = <Doc>[];
    for (final id in ids) {
      final f = get(who, 'memory', id);
      if (f == null ||
          (expected == null
              ? f['status'] != 'pending'
              : !identical(expected, f))) {
        throw const FormatException('所选记忆已经更新，请重新选择。');
      }
      selected.add(f);
    }
    if (!['saved', 'ignored'].contains(status) || ids.isEmpty) {
      throw const FormatException('请选择要处理的记忆。');
    }
    final conflict = status == 'saved' ? reviewConflict(selected) : null;
    if (conflict != null) throw FormatException(conflict);
    final writes = <Change>[];
    final removed = <Change>[], redirect = <String, String?>{};
    final saved = {
      for (final f in rows(who, 'memory').where((f) => f['status'] == 'saved'))
        f['id']: f,
    };
    for (final f in selected) {
      if (f['status'] == 'pending' && status == 'saved' && !isHealthMemory(f)) {
        final same = saved.values.where((o) => sameMemoryMatter(f, o)).toList();
        final meaning = edit != null && edit != f['summary']
            ? edit
            : f['meaning'] ?? f['summary'];
        final equal = same
            .where((o) => (o['meaning'] ?? o['summary']) == meaning)
            .firstOrNull;
        if (equal != null) {
          final latest = _latest(who, f), prior = _latest(who, equal);
          final merged = {
            ...equal,
            'locked': true,
            'direct': true,
            'sources': [
              compareEvidence(latest, prior) > 0 ? latest['id'] : prior['id'],
            ],
            'reviewedSources': {
              ...?equal['reviewedSources'] as List?,
              ...equal['sources'],
              ...f['sources'],
            }.toList(),
          };
          writes.add(change(who, 'memory', merged));
          saved[equal['id']] = merged;
          redirect[str(f['id'])] = str(equal['id']);
          removed.add(change(who, 'memory', f));
          continue;
        }
        for (final old in same) {
          saved.remove(old['id']);
          writes.add(
            change(who, 'memory', {...old, 'status': 'past', 'locked': true}),
          );
        }
      }
      writes.add(
        change(who, 'memory', {
          ...f,
          'status': status,
          'locked': true,
          'reviewedSources': {
            ...?f['reviewedSources'] as List?,
            ...f['sources'],
          }.toList(),
          if (status == 'saved') 'direct': true,
          if (edit != null && edit != f['summary']) ...{
            'summary': edit,
            'meaning': edit,
          },
        }),
      );
      if (status == 'saved') saved[f['id']] = writes.last.doc;
    }
    await _commit([
      ...writes,
      ..._remapDrafts(this, who, redirect),
    ], remove: removed);
  });
}
