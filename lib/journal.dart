import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';

const globalScope = '';
const builtinPersonas = [
  {'id': 'direct', 'name': '自然直接', 'instruction': '自然简短，像日常说话，不用昵称。'},
  {'id': 'warm', 'name': '温柔体贴', 'instruction': '先接住感受，语气温和，不替对方下结论。'},
  {'id': 'playful', 'name': '轻松幽默', 'instruction': '轻松俏皮，不挖苦对方，严肃话题认真回应。'},
];

/// 一条事务修改按档案、类型、稳定 ID 寻址。
typedef Change = ({String scope, String kind, Doc doc});

/// 统一入账、读库和恢复的记录格式，旧草稿中的候选不再进入内存或新备份。
Change change(String scope, String kind, Doc doc) => (
  scope: scope,
  kind: kind,
  // 保留 v1 备份要求的空列表，使旧版也能读取新草稿。
  doc: kind == 'draft'
      ? ({...doc, 'options': <Doc>[]}..remove('generatedFor'))
      : doc,
);

/// SQLite 是真机持久层；交互演示和纯业务测试使用同一套事务逻辑的内存实例。
class Journal extends ChangeNotifier {
  Journal._(this.db);
  final Database? db;
  Map<String, Map<String, Map<String, Doc>>> _state = {};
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
      for (final row in await db.query('records')) {
        j._apply(
          change(
            row['scope'] as String,
            row['kind'] as String,
            jsonDecode(row['data'] as String) as Doc,
          ),
        );
      }
    }
    if (j.rows('', 'persona').isEmpty) {
      await j.save([
        for (final p in builtinPersonas) change('', 'persona', Map.of(p)),
      ]);
    }
    return j;
  }

  /// 在内存索引中应用已经成功提交的记录。
  void _apply(Change c) {
    ((_state[c.scope] ??= {})[c.kind] ??= {})[c.doc['id'] as String] = c.doc;
  }

  /// 读取指定档案的同类记录。
  List<Doc> rows(String scope, String kind) =>
      _state[scope]?[kind]?.values.toList() ?? [];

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
  Future<void> _commit(List<Change> items, {bool replace = false}) async {
    if (db != null) {
      await db!.transaction((tx) async {
        if (replace) await tx.delete('records');
        final batch = tx.batch();
        for (final c in items) {
          batch.insert('records', {
            'scope': c.scope,
            'kind': c.kind,
            'id': c.doc['id'],
            'data': jsonEncode(c.doc),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });
    }
    if (replace) _state = {};
    for (final c in items) {
      _apply(c);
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

  /// 分人物保存输入、人设和参考资料，候选回复仅由页面持有。
  Future<void> saveDraft(String who, Doc fields) => _serial(() async {
    if (get('', 'person', who) == null) return;
    final draft = {
      'id': 'reply',
      'input': '',
      'notes': '',
      'persona': 'direct',
      'context': <String>[],
      'memories': <String>[],
      ...?get(who, 'draft', 'reply'),
      ...fields,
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
    for (final p in proposals) {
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
      final same = memories.values
          .where(
            (f) =>
                f['speaker'] == m['speaker'] &&
                f['topic'] == p['topic'] &&
                f['slot'] == slot,
          )
          .toList();
      // 锁定的源句不因模型改写标题、槽位或摘要而复活。
      if (memories.values.any(
        (f) => f['locked'] == true && (f['sources'] as List).contains(m['id']),
      )) {
        continue;
      }
      // 同一条原话同一主题的措辞变化，不应制造新的矛盾或重复条目。
      if (same.any((f) => (f['sources'] as List).contains(m['id']))) {
        continue;
      }
      final matches = same.where((f) => f['summary'] == summary).toList();
      final previous = matches.firstOrNull;
      if (previous?['locked'] == true || previous?['status'] == 'ignored') {
        continue;
      }
      final conflict = same.any(
        (f) => f['summary'] != summary && f['status'] == 'saved',
      );
      final uncertain =
          p['clear'] != true || p['subject'] != 'speaker' || conflict;
      final f = <String, dynamic>{
        'id': previous?['id'] ?? uid(),
        'speaker': m['speaker'],
        'topic': p['topic'],
        'slot': slot,
        'summary': summary,
        'sources': {
          ...?((previous?['sources'] as List?)?.cast<String>()),
          m['id'] as String,
        }.toList(),
        'status': previous?['status'] ?? (uncertain ? 'pending' : 'saved'),
        'locked': false,
      };
      memories[f['id']] = f;
      changes.add(change(who, 'memory', f));
    }
    // 成功标记与记忆原子提交；空结果同样推进进度。
    if (nextTask != null) {
      changes.add(change('', 'setting', {...nextTask, 'id': 'organize'}));
    }
    await _commit(changes);
  });

  /// 明确选择某个值后，旧值仍能在详情里追溯。
  Future<void> review(String who, Doc f, String status, String summary) {
    final updates = <Change>[];
    if (f['status'] == 'pending' && status == 'saved') {
      for (final old in rows(who, 'memory').where(
        (v) =>
            v['id'] != f['id'] &&
            v['speaker'] == f['speaker'] &&
            v['topic'] == f['topic'] &&
            v['slot'] == f['slot'] &&
            v['status'] == 'saved',
      )) {
        updates.add(
          change(who, 'memory', {...old, 'status': 'past', 'locked': true}),
        );
      }
    }
    return save([
      ...updates,
      change(who, 'memory', {
        ...f,
        'status': status,
        'summary': summary,
        'locked': true,
      }),
    ]);
  }

  /// 只导出白名单数据类型，Keychain 和端点配置均不进入文件。
  String backup() => jsonEncode({
    'format': 'letterbook',
    'version': 1,
    'records': [
      for (final s in _state.entries)
        for (final k in s.value.entries)
          for (final d in k.value.values)
            if (k.key != 'setting' || d['id'] == 'current')
              {'scope': s.key, 'kind': k.key, 'doc': d},
    ],
  });

  /// 完整检查格式及引用，再一次性恢复；错误不会破坏已有档案。
  Future<void> restore(String input) async {
    final root = jsonDecode(input);
    if (root is! Map ||
        root['format'] != 'letterbook' ||
        root['version'] != 1 ||
        root['records'] is! List) {
      throw const FormatException('不是支持的手帐备份。');
    }
    final items = <Change>[], keys = <String>{};
    for (final r in root['records']) {
      if (r is! Map ||
          r['scope'] is! String ||
          r['kind'] is! String ||
          r['doc'] is! Doc) {
        throw const FormatException('备份记录损坏。');
      }
      final String s = r['scope'], k = r['kind'];
      final Doc d = r['doc'];
      if (d['id'] is! String ||
          str(d['id']).isEmpty ||
          !(s.isEmpty
                  ? ['person', 'persona', 'setting', 'mapping']
                  : ['message', 'memory', 'draft'])
              .contains(k) ||
          !keys.add(jsonEncode([s, k, d['id']]))) {
        throw const FormatException('备份含有未知或重复记录。');
      }
      items.add(change(s, k, d));
    }
    bool exists(String s, String k, Object? id) =>
        keys.contains(jsonEncode([s, k, id]));
    for (final c in items) {
      final d = c.doc;
      if (c.scope.isNotEmpty && !exists('', 'person', c.scope)) {
        throw const FormatException('人物档案缺失。');
      }
      final valid = switch (c.kind) {
        'person' => d['name'] is String,
        'persona' => d['name'] is String && d['instruction'] is String,
        'setting' => d['id'] == 'current' && exists('', 'person', d['value']),
        'mapping' => exists('', 'person', d['person']) && d['self'] is String,
        'message' =>
          [me, her].contains(d['speaker']) &&
              platforms.contains(d['platform']) &&
              d['text'] is String &&
              d['chat'] is String &&
              d['time'] is String,
        'memory' =>
          topics.contains(d['topic']) &&
              [me, her].contains(d['speaker']) &&
              d['summary'] is String &&
              d['slot'] is String &&
              ['saved', 'past', 'ignored', 'pending'].contains(d['status']) &&
              d['sources'] is List &&
              (d['sources'] as List).isNotEmpty &&
              (d['sources'] as List).every(
                (id) => exists(c.scope, 'message', id),
              ),
        'draft' =>
          d['input'] is String &&
              (!d.containsKey('notes') || d['notes'] is String) &&
              d['persona'] is String &&
              [
                d['context'],
                d['memories'],
              ].every((v) => v is List && v.every((id) => id is String)),
        _ => false,
      };
      if (!valid) throw const FormatException('备份字段或证据引用不完整。');
    }
    if (!items.any((c) => c.kind == 'persona') ||
        (items.any((c) => c.kind == 'person') &&
            !exists('', 'setting', 'current'))) {
      throw const FormatException('备份缺少必要设置。');
    }
    await _serial(() => _commit(items, replace: true));
  }
}
