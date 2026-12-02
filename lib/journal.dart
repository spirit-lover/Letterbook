import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'device.dart'
    if (dart.library.js_interop) 'browser_model_settings.dart'
    as platform_store;
import 'domain.dart';
import 'memory_rules.dart';

part 'journal_migration.dart';

const globalScope = '';
const builtinPersonas = [
  {'id': 'direct', 'name': '自然直接', 'instruction': '自然简短，像日常说话，少用客套词。'},
  {'id': 'warm', 'name': '温柔体贴', 'instruction': '先接住她的情绪和感受，语气温和坚定，不讲大道理。'},
  {'id': 'playful', 'name': '轻松幽默', 'instruction': '轻松俏皮有推拉感，不挖苦对方，遇到严肃话题认真回应。'},
];

/// 一条事务修改按档案、类型、稳定 ID 寻址。
typedef Change = ({String scope, String kind, Doc doc});

/// 构造标准变更记录（保留回复草稿字段以防切页或切后台丢失输入）。
Change change(String scope, String kind, Doc doc) =>
    (scope: scope, kind: kind, doc: doc);

/// SQLite 是 iOS 真机持久层；本地 Web 使用 localStorage 快照；单元测试可使用纯内存实例。
class Journal extends ChangeNotifier {
  Journal._(this.db, {required this.webPersist});
  final Database? db;
  final bool webPersist;
  Map<String, Map<String, Map<String, Doc>>> _state = {};
  final Map<String, List<Doc>> _orderedMessages = {};
  final Map<String, Map<(String, String), List<Doc>>> _chatTimelines = {};
  Future<void> _queue = Future.value();

  /// 打开并恢复手帐，自动执行旧版数据结构平滑升级，首次运行创建三个默认人设。
  static Future<Journal> open({
    DatabaseFactory? factory,
    bool memory = false,
  }) async {
    Database? db;
    final useWebStore = !memory && kIsWeb && factory == null;
    if (!memory && !useWebStore) {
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
    final j = Journal._(db, webPersist: useWebStore);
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
    } else if (useWebStore) {
      final raw = await platform_store.readWebJournalSnapshot();
      if (raw != null && raw.isNotEmpty) {
        try {
          final rows = jsonDecode(raw);
          if (rows is List) {
            for (final item in rows) {
              if (item is Map && item['data'] is Map) {
                j._apply(
                  change(
                    str(item['scope']),
                    str(item['kind']),
                    Map<String, dynamic>.from(item['data'] as Map),
                  ),
                );
              }
            }
          }
        } on FormatException {
          // 本地快照损坏时以空白库安全启动，避免白屏卡死。
        }
      }
    }
    if (!memory && j.get('', 'setting', _upgradeMarker) == null) {
      final upgrade = _legacyUpgrade(j);
      await j._commit(upgrade.writes, remove: upgrade.removals);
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

  /// 导出内存状态供 Web 本地持久化保存。
  String _encodeWebSnapshot() {
    final rows = <Doc>[];
    for (final sEntry in _state.entries) {
      for (final kEntry in sEntry.value.entries) {
        for (final doc in kEntry.value.values) {
          rows.add({'scope': sEntry.key, 'kind': kEntry.key, 'data': doc});
        }
      }
    }
    return jsonEncode(rows);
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

  /// 读取当前人物已经被 AI 分幕整理过的原话 ID 集合。
  Set<String> organizedMessageIds(String who) {
    final list = get(who, 'meta', 'organized')?['ids'];
    return list is List ? list.map(str).toSet() : <String>{};
  }

  /// 返回当前人物尚未整理、且非单纯分享链接的原话列表（按时间正序）。
  List<Doc> unorganizedMessages(String who) {
    final done = organizedMessageIds(who);
    return [
      for (final m in orderedMessages(who))
        if (!done.contains(m['id']) && m['share'] != true) m,
    ];
  }

  /// 串行提交写入和清理操作，失败后允许后续操作继续。
  Future<void> _serial(Future<void> Function() work) {
    final task = _queue.then((_) => work());
    _queue = task.then((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  /// 单次保存全部变更，数据库完成后才通知页面。
  Future<void> save(List<Change> changes) => _serial(() => _commit(changes));

  /// 写数据库、Web 快照与内存索引；支持同一事务内批量写入与删除。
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
    if (webPersist) {
      await platform_store.saveWebJournalSnapshot(_encodeWebSnapshot());
    }
    notifyListeners();
  }

  /// 创建人物并在同一事务中切换到新档案。
  Future<void> addPerson(String name, {String motto = ''}) {
    final id = uid();
    return save([
      change('', 'person', {
        'id': id,
        'name': name.trim(),
        if (motto.trim().isNotEmpty) 'motto': motto.trim(),
      }),
      change('', 'setting', {'id': 'current', 'value': id}),
    ]);
  }

  /// 更新人物称呼或顶部的核心守护备忘引言。
  Future<void> updatePerson(String who, {String? name, String? motto}) =>
      _serial(() async {
        final existing = get('', 'person', who);
        if (existing == null) return;
        await _commit([
          change('', 'person', {
            ...existing,
            if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
            if (motto != null) 'motto': motto.trim(),
          }),
        ]);
      });

  /// 选择已有档案，重启后回到同一人物。
  Future<void> select(String id) => save([
    change('', 'setting', {'id': 'current', 'value': id}),
  ]);

  /// 按人物保存回复助手的人设、场景、自动画像开关、输入草稿及当前候选回复。
  Future<void> saveDraft(String who, Doc fields) => _serial(() async {
    if (get('', 'person', who) == null) return;
    final draft = {
      'id': 'reply',
      'persona': 'direct',
      'scene': 'auto',
      'autoProfile': true,
      'autoRecent': true,
      'context': <String>[],
      'memories': <String>[],
      'input': '',
      'notes': '',
      'options': <Doc>[],
      ...?get(who, 'draft', 'reply'),
      ...fields,
    };
    await _commit([change(who, 'draft', draft)]);
  });

  /// 手工新建或编辑活文档中的一条档案记录，自动标记人工锁定以防止被模型覆盖。
  Future<Doc> upsertMemory(
    String who, {
    String? id,
    required ProfileSection section,
    required String slot,
    required String summary,
    String speaker = her,
    bool? done,
    String? startedOn,
    List<String>? sources,
  }) async {
    late Doc savedDoc;
    await _serial(() async {
      if (get('', 'person', who) == null) {
        throw const FormatException('当前人物已不存在。');
      }
      final existing = id == null ? null : get(who, 'memory', id);
      final cleanSlot = slot.trim().isEmpty
          ? (section.suggestedSlots.firstOrNull ?? '记录')
          : slot.trim();
      final cleanSummary = summary.trim();
      if (cleanSummary.isEmpty) {
        throw const FormatException('请填写具体内容。');
      }
      final kind = section == ProfileSection.health
          ? (healthWords[cleanSlot] ?? existing?['kind'] ?? 'symptom')
          : 'fact';
      savedDoc = {
        ...?existing,
        'id': existing?['id'] ?? uid(),
        'speaker': existing?['speaker'] ?? speaker,
        'section': section.name,
        'topic': legacyTopicForSection(section),
        'slot': cleanSlot,
        'item': section.layout == SectionLayout.checklist ||
                section.layout == SectionLayout.guide
            ? cleanSummary
            : cleanSlot,
        'meaning': cleanSummary,
        'summary': cleanSummary,
        'kind': kind,
        'sources': sources ?? (existing?['sources'] as List? ?? <String>[]),
        'status': 'saved',
        'direct': true,
        'locked': true,
        'manual': existing == null ? true : (existing['manual'] == true),
        if (section.layout == SectionLayout.checklist)
          'done': done ?? (existing?['done'] == true),
        if (startedOn != null && startedOn.isNotEmpty) 'startedOn': startedOn,
      };
      await _commit([change(who, 'memory', savedDoc)]);
    });
    return savedDoc;
  }

  /// 直接切换「需要改进的点」或「心愿单」中某一条目的完成勾选状态。
  Future<void> toggleChecklist(String who, String memoryId) =>
      _serial(() async {
        final existing = get(who, 'memory', memoryId);
        if (existing == null) return;
        await _commit([
          change(who, 'memory', {
            ...existing,
            'done': !(existing['done'] == true),
            'locked': true,
          }),
        ]);
      });

  /// 删除单条档案条目：有关联原话的转为 ignored 防止再次提取复活，纯手写条目直接移除。
  Future<void> deleteMemory(String who, String memoryId) => _serial(() async {
    final existing = get(who, 'memory', memoryId);
    if (existing == null) return;
    final srcs = existing['sources'] as List? ?? const [];
    if (srcs.isEmpty || existing['manual'] == true) {
      await _commit(
        [..._remapDrafts(this, who, {memoryId: null})],
        remove: [change(who, 'memory', existing)],
      );
    } else {
      await _commit([
        change(who, 'memory', {
          ...existing,
          'status': 'ignored',
          'locked': true,
          'reviewedSources': {...?existing['reviewedSources'] as List?, ...srcs}
              .toList(),
        }),
        ..._remapDrafts(this, who, {memoryId: null}),
      ]);
    }
  });

  /// 消息按稳定来源 ID 去重，保存后立即出现分享索引；手工分类支持新版板块或旧分类名。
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
        if (manualTopic != null && manualTopic.trim().isNotEmpty) {
          final sec = resolveSection(
            section: manualTopic,
            legacyTopic: manualTopic,
            summary: str(m['text']),
            speaker: str(m['speaker'] ?? her),
          );
          changes.add(
            change(who, 'memory', {
              'id': 'manual:$id',
              'speaker': m['speaker'],
              'section': sec.name,
              'topic': legacyTopicForSection(sec),
              'slot': '手记',
              'item': sec.layout == SectionLayout.checklist
                  ? str(m['text'])
                  : '手记',
              'meaning': str(m['text']),
              'summary': m['text'],
              'kind': 'fact',
              'sources': [id],
              'status': 'saved',
              'direct': true,
              'locked': true,
              'manual': true,
              if (sec.layout == SectionLayout.checklist) 'done': false,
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
              'section': ProfileSection.shares.name,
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

  /// 分幕整理任务检查点，保存在全局本机设置中。
  Doc? get organizeTask {
    final job = get('', 'setting', 'organize');
    return job?['attempt'] == null ? null : job;
  }

  /// 读取分幕整理任务对应的各幕原话 ID 列表。
  List<List<String>> get organizeSources {
    final data =
        get('', 'setting', 'organizeSources')?['groups'] as List? ?? [];
    return [for (final group in data) (group as List).cast<String>()];
  }

  /// 在同一事务中保存分幕进度与原话组映射。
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

  /// 防止已被取消或替换的旧任务迟到覆盖新档案状态。
  void _checkTask(Doc? expected) {
    if (!identical(organizeTask, expected)) {
      throw const FormatException('整理任务状态已更新，请重新查看。');
    }
  }

  /// 将模型提取出的结构化候选归并入档，并原子记录本批原话的已整理水位。
  Future<({int saved, int pending})> archive(
    String who,
    List<Doc> selected,
    List<Doc> proposals, {
    Doc? task,
    Doc? nextTask,
    bool markOrganized = true,
  }) async {
    var savedDelta = 0, pendingDelta = 0;
    await _serial(() async {
      if (task != null) _checkTask(task);
      final allowed = {for (final m in selected) m['id']: m};
      final memories = {for (final f in rows(who, 'memory')) f['id']: f};
      final changes = <Change>[];

      // 按发言时间正序入账，保证同一批内前后说法演进与健康事件续述顺序准确。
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
        final validCategory =
            extractableSections.any((s) => s.name == p['section']) ||
            topics.take(5).contains(p['topic']);
        if (m == null ||
            summary.isEmpty ||
            slot.isEmpty ||
            !validCategory ||
            (p.containsKey('quote') &&
                (quote.trim().isEmpty ||
                    !str(m['authored'] ?? m['text']).contains(quote)))) {
          continue;
        }
        if (get(who, 'message', m['id']) == null) continue;
        if (m['share'] == true) continue;

        final fields = memoryFields(p, m);
        if (fields['kind'] == 'feeling') continue;
        final sec = sectionOf(fields);
        final ownership = resolveMemoryOwnership(sec, p, m);
        // 硬门禁：拦截男方自述个人背景/喜恶及无关外人信息，防止混入她的专属档案板块。
        if (ownership == null) continue;
        final candidate = <String, dynamic>{
          ...fields,
          'speaker': ownership.speaker,
          'about': ownership.about,
          'section': sec.name,
          'topic': isHealthMemory(fields)
              ? topics[4]
              : (str(p['topic']).isNotEmpty
                    ? p['topic']
                    : legacyTopicForSection(sec)),
          'slot': slot,
          'sources': [m['id']],
          'direct': ownership.direct,
          'locked': false,
        };

        // 人工锁定或忽略过的源句不因重新整理而复活。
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

        final existedIds = memories.keys.toSet();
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
        if (!existedIds.contains(f['id'])) {
          if (f['status'] == 'saved') savedDelta++;
          if (f['status'] == 'pending') pendingDelta++;
        }
        memories[f['id']] = f;
        changes.add(change(who, 'memory', f));
      }

      if (markOrganized && selected.isNotEmpty) {
        final doneSet = organizedMessageIds(who)
          ..addAll(selected.map((m) => str(m['id'])));
        changes.add(
          change(who, 'meta', {'id': 'organized', 'ids': doneSet.toList()}),
        );
      }
      if (nextTask != null) {
        changes.add(change('', 'setting', {...nextTask, 'id': 'organize'}));
      }
      if (changes.isNotEmpty) {
        await _commit(changes);
      }
    });
    return (saved: savedDelta, pending: pendingDelta);
  }

  /// 返回某条记忆关联的最新一条有效原话；手工无源条目回退空对象。
  Doc _latest(String who, Doc f) {
    final valid = (f['sources'] as List? ?? const [])
        .map((id) => get(who, 'message', str(id)))
        .whereType<Doc>()
        .toList();
    if (valid.isEmpty) return const {'id': '', 'time': ''};
    return valid.reduce((a, b) => compareEvidence(a, b) >= 0 ? a : b);
  }

  /// 合并多条原话证据 ID，最新证据排在首位，最多保留最近 8 条以备回溯。
  List<String> _mergeSources(String who, Iterable<Object?> rawIds) {
    final docs = <String, Doc>{};
    for (final raw in rawIds) {
      final id = str(raw);
      if (id.isEmpty) continue;
      final m = get(who, 'message', id);
      if (m != null) docs[id] = m;
    }
    final sorted = docs.values.toList()
      ..sort((a, b) => compareEvidence(b, a));
    return [for (final m in sorted.take(8)) str(m['id'])];
  }

  /// 归并普通事实：同义事实更新最新依据；同槽位并列偏好支持自动或建议追加；互斥冲突进入待确认。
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
      final prior = _latest(who, match);
      if (str(prior['id']).isNotEmpty && compareEvidence(m, prior) <= 0) {
        return null;
      }
      if (match['locked'] == true) {
        return {
          ...match,
          'reviewedSources': match['reviewedSources'] ?? match['sources'],
          'sources': [m['id']],
        };
      }
      return {...match, ...candidate, 'id': match['id']};
    }

    // 检查同一可聚合板块（如喜好-花、喜好-食物）下是否为并列补充而非矛盾冲突。
    final sec = sectionOf(candidate);
    final savedSameSection = same
        .where((f) => f['status'] == 'saved' && sectionOf(f) == sec)
        .toList();
    if (savedSameSection.length == 1 &&
        isAggregatableSection(sec) &&
        candidate['mergeMode'] == 'append') {
      final target = savedSameSection.single;
      if (direct && target['locked'] != true) {
        final combined = mergeSlotValues(
          str(target['summary']),
          str(candidate['summary']),
        );
        return {
          ...target,
          'summary': combined,
          'meaning': combined,
          'sources': _mergeSources(who, [...target['sources'], m['id']]),
        };
      }
      return {
        ...candidate,
        'id': uid(),
        'status': 'pending',
        'suggestedAction': 'append',
        'targetId': target['id'],
      };
    }

    final conflict = same.any((f) => f['status'] == 'saved');
    if (equal.any((f) => f['status'] == 'past') &&
        same.any(
          (f) =>
              f['status'] == 'saved' &&
              str(_latest(who, f)['id']).isNotEmpty &&
              compareEvidence(m, _latest(who, f)) <= 0,
        )) {
      return null;
    }
    final conflictTarget = same.where((f) => f['status'] == 'saved').firstOrNull;
    return {
      ...candidate,
      'id': uid(),
      'status': direct && !conflict ? 'saved' : 'pending',
      if (conflictTarget != null) ...{
        'targetId': conflictTarget['id'],
        if (isAggregatableSection(sec) && sectionOf(conflictTarget) == sec)
          'suggestedAction': 'append',
      },
    };
  }

  /// 起始日、直接回复或紧邻上下文关联同一次健康事件；无锚点时交由待确认判断。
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
        if (earlier.length == 1) match = earlier.single;
      }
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

  /// 按会话分组并按证据顺序懒加载时间线索引。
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

  /// 二分定位同一会话中紧邻的前一条消息，用于解析“这次还没好”等上下文续述。
  Doc? _priorMessage(String who, Doc next) {
    if (str(next['time']).isEmpty) return null;
    final timeline =
        _timelinesFor(who)[(str(next['platform']), str(next['chat']))];
    if (timeline == null || timeline.isEmpty) return null;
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

  /// 查找与某条待确认记录同事项且当前生效的已有档案记录（用于在待确认工作台并排对照）。
  Doc? conflictingSavedFor(String who, Doc pending) {
    final targetId = str(pending['targetId']);
    if (targetId.isNotEmpty) {
      final explicit = get(who, 'memory', targetId);
      if (explicit != null && explicit['status'] == 'saved') return explicit;
    }
    return rows(who, 'memory')
        .where(
          (o) =>
              o['id'] != pending['id'] &&
              o['status'] == 'saved' &&
              !isHealthMemory(pending) &&
              sameMemoryMatter(pending, o),
        )
        .firstOrNull;
  }

  /// 单条采用、合并追加、忽略或改分类修订。
  Future<void> review(
    String who,
    Doc f,
    String status,
    String summary, {
    ProfileSection? section,
    String? slot,
  }) => _review(
    who,
    [f['id']],
    status,
    edit: summary,
    editSection: section,
    editSlot: slot,
    expected: f,
  );

  /// 批量处理当前档案的待确认 ID（status 支持 'saved'、'append' 或 'ignored'）。
  Future<void> reviewPending(String who, Iterable<String> ids, String status) =>
      _review(who, ids.toSet().toList(), status);

  /// 一键采用当前全部无互斥冲突的待确认新增项，返回实际采用条数。
  Future<int> acceptNonConflictingPending(String who) async {
    var count = 0;
    final pendingList = rows(
      who,
      'memory',
    ).where((f) => f['status'] == 'pending').toList();
    final safeIds = <String>[];
    final seenMatters = <(String, String, String)>{};
    for (final f in pendingList) {
      if (conflictingSavedFor(who, f) != null) continue;
      if (!isHealthMemory(f)) {
        final key = (
          str(f['speaker']),
          sectionOf(f).name,
          str(f['item'] ?? f['slot']),
        );
        if (!seenMatters.add(key)) continue;
      }
      safeIds.add(str(f['id']));
    }
    if (safeIds.isEmpty) return 0;
    await reviewPending(who, safeIds, 'saved');
    count = safeIds.length;
    return count;
  }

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

  /// 批量采用前检查所选项之间是否存在同一事项的互斥说法。
  String? reviewConflict(Iterable<Doc> items) {
    final seen = <(String, String, String), Doc>{};
    for (final f in items.where((f) => !isHealthMemory(f))) {
      final sec = sectionOf(f);
      final groupKey =
          sec == ProfileSection.likes || sec == ProfileSection.dislikes
          ? 'taste'
          : sec.name;
      final key = (
        str(f['speaker']),
        groupKey,
        str(f['item'] ?? f['slot']),
      );
      final previous = seen[key];
      if (previous != null &&
          (previous['meaning'] ?? previous['summary']) !=
              (f['meaning'] ?? f['summary'])) {
        return '${sec.title} · ${key.$3}：“${previous['summary']}”和“${f['summary']}”。请只选其中一条采用，或逐条合并。';
      }
      seen[key] = f;
    }
    return null;
  }

  /// 统一执行采用、合并追加或忽略；普通事实覆盖采用时将旧值转为历史 `past`。
  Future<void> _review(
    String who,
    List<String> ids,
    String status, {
    String? edit,
    ProfileSection? editSection,
    String? editSlot,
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
    if (!['saved', 'append', 'ignored'].contains(status) || ids.isEmpty) {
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
      final nextSection = editSection ?? sectionOf(f);
      final nextSlot = editSlot != null && editSlot.trim().isNotEmpty
          ? editSlot.trim()
          : str(f['slot']);
      final nextSummary = edit != null && edit.trim().isNotEmpty
          ? edit.trim()
          : str(f['summary']);

      if (status == 'append') {
        final target =
            saved[f['targetId']] ??
            saved.values.where((o) => sameMemoryMatter(f, o)).firstOrNull;
        if (target != null) {
          final mergedText = mergeSlotValues(
            str(target['summary']),
            nextSummary,
          );
          final mergedDoc = {
            ...target,
            'summary': mergedText,
            'meaning': mergedText,
            'locked': true,
            'direct': true,
            'sources': _mergeSources(who, [
              ...target['sources'] as List? ?? const [],
              ...f['sources'] as List? ?? const [],
            ]),
            'reviewedSources': {
              ...?target['reviewedSources'] as List?,
              ...target['sources'] as List? ?? const [],
              ...f['sources'] as List? ?? const [],
            }.toList(),
          };
          writes.add(change(who, 'memory', mergedDoc));
          saved[target['id']] = mergedDoc;
          redirect[str(f['id'])] = str(target['id']);
          removed.add(change(who, 'memory', f));
          continue;
        }
      }

      final effectiveStatus = status == 'append' ? 'saved' : status;
      final updatedProbe = {
        ...f,
        'section': nextSection.name,
        'topic': legacyTopicForSection(nextSection),
        'slot': nextSlot,
        'item': nextSection.layout == SectionLayout.checklist ||
                nextSection.layout == SectionLayout.guide
            ? nextSummary
            : (editSlot != null ? nextSlot : (f['item'] ?? nextSlot)),
      };

      if (f['status'] == 'pending' &&
          effectiveStatus == 'saved' &&
          !isHealthMemory(f)) {
        final same = saved.values
            .where((o) => sameMemoryMatter(updatedProbe, o))
            .toList();
        final meaning = nextSummary != f['summary']
            ? nextSummary
            : (f['meaning'] ?? nextSummary);
        final equal = same
            .where((o) => (o['meaning'] ?? o['summary']) == meaning)
            .firstOrNull;
        if (equal != null && sectionOf(equal) == nextSection) {
          final latest = _latest(who, f), prior = _latest(who, equal);
          final merged = {
            ...equal,
            'locked': true,
            'direct': true,
            'sources': [
              if (str(latest['id']).isNotEmpty &&
                  compareEvidence(latest, prior) > 0)
                latest['id']
              else if (str(prior['id']).isNotEmpty)
                prior['id'],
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
          ...updatedProbe,
          'status': effectiveStatus,
          'locked': true,
          'reviewedSources': {
            ...?f['reviewedSources'] as List?,
            ...f['sources'],
          }.toList(),
          if (effectiveStatus == 'saved') 'direct': true,
          if (nextSection.layout == SectionLayout.checklist)
            'done': f['done'] == true,
          'summary': nextSummary,
          'meaning': nextSummary,
        }..remove('suggestedAction')..remove('targetId')),
      );
      if (effectiveStatus == 'saved') saved[f['id']] = writes.last.doc;
    }

    await _commit([
      ...writes,
      ..._remapDrafts(this, who, redirect),
    ], remove: removed);
  });

  // ---------------------------------------------------------------------------
  // 设置中心：4 级安全数据清理接口
  // ---------------------------------------------------------------------------

  /// 清理第 1 级：仅清空当前人物尚未裁决的待确认队列，保留已保存档案与全部原话。
  Future<int> clearPendingMemories(String who) async {
    var removedCount = 0;
    await _serial(() async {
      final targets = rows(
        who,
        'memory',
      ).where((f) => f['status'] == 'pending').toList();
      removedCount = targets.length;
      if (targets.isEmpty) return;
      await _commit(
        const [],
        remove: [for (final f in targets) change(who, 'memory', f)],
      );
    });
    return removedCount;
  }

  /// 清理第 2 级：清除自动提取的档案记忆并重置原话的「已整理」标记，保留手工记录与原话以便换模型重整。
  Future<int> clearExtractedMemories(String who, {bool keepManual = true}) async {
    var removedCount = 0;
    await _serial(() async {
      final removals = <Change>[];
      final redirect = <String, String?>{};
      for (final f in rows(who, 'memory')) {
        if (sectionOf(f) == ProfileSection.shares) continue;
        final isManual = f['manual'] == true || f['slot'] == '手记';
        if (keepManual && isManual) continue;
        removals.add(change(who, 'memory', f));
        redirect[str(f['id'])] = null;
      }
      removedCount = removals.length;
      final writes = <Change>[
        change(who, 'meta', {'id': 'organized', 'ids': <String>[]}),
        ..._remapDrafts(this, who, redirect),
      ];
      if (organizeTask?['who'] == who) {
        writes.add(change('', 'setting', {'id': 'organize'}));
        writes.add(
          change('', 'setting', {'id': 'organizeSources', 'groups': []}),
        );
      }
      await _commit(writes, remove: removals);
    });
    return removedCount;
  }

  /// 清理第 3 级：清空当前人物导入的全部聊天原话与会话映射，保留已整理出的个人档案文字。
  Future<int> clearChatHistory(String who) async {
    var removedCount = 0;
    await _serial(() async {
      final msgs = rows(who, 'message');
      removedCount = msgs.length;
      final removals = <Change>[
        for (final m in msgs) change(who, 'message', m),
        for (final mp in rows('', 'mapping'))
          if (mp['person'] == who) change('', 'mapping', mp),
      ];
      final writes = <Change>[
        change(who, 'meta', {'id': 'organized', 'ids': <String>[]}),
      ];
      final redirect = <String, String?>{};
      for (final f in rows(who, 'memory')) {
        if (sectionOf(f) == ProfileSection.shares || f['status'] != 'saved') {
          removals.add(change(who, 'memory', f));
          redirect[str(f['id'])] = null;
        } else if ((f['sources'] as List? ?? const []).isNotEmpty) {
          writes.add(
            change(who, 'memory', {
              ...f,
              'sources': <String>[],
              'reviewedSources': <String>[],
              'eventSources': <String>[],
            }),
          );
        }
      }
      if (organizeTask?['who'] == who) {
        writes.add(change('', 'setting', {'id': 'organize'}));
        writes.add(
          change('', 'setting', {'id': 'organizeSources', 'groups': []}),
        );
      }
      final draft = get(who, 'draft', 'reply');
      if (draft != null) {
        writes.add(
          change(who, 'draft', {
            ...draft,
            'context': <String>[],
          }),
        );
      }
      writes.addAll(_remapDrafts(this, who, redirect));
      await _commit(writes, remove: removals);
    });
    return removedCount;
  }

  /// 清理第 4A 级：彻底删除指定人物档案及其名下全部记录，自动切换到剩余人物或空态。
  Future<void> deletePersonArchive(String who) => _serial(() async {
    final removals = <Change>[];
    final person = get('', 'person', who);
    if (person != null) removals.add(change('', 'person', person));
    for (final kind in (_state[who]?.keys.toList() ?? const <String>[])) {
      for (final doc in rows(who, kind)) {
        removals.add(change(who, kind, doc));
      }
    }
    for (final mp in rows('', 'mapping')) {
      if (mp['person'] == who) removals.add(change('', 'mapping', mp));
    }
    final remaining = rows('', 'person')
        .where((p) => p['id'] != who)
        .map((p) => str(p['id']))
        .toList();
    final writes = <Change>[
      change('', 'setting', {
        'id': 'current',
        'value': remaining.firstOrNull ?? '',
      }),
      if (organizeTask?['who'] == who) ...[
        change('', 'setting', {'id': 'organize'}),
        change('', 'setting', {'id': 'organizeSources', 'groups': []}),
      ],
    ];
    await _commit(writes, remove: removals);
  });

  /// 清理第 4B 级：清空本机全部人物、原话、档案与草稿，重置为首次安装的干净状态。
  Future<void> clearAllLocalData() => _serial(() async {
    await _commit([
      change('', 'setting', {'id': _upgradeMarker}),
      for (final p in builtinPersonas) change('', 'persona', Map.of(p)),
    ], replace: true);
  });
}
