import 'dart:convert';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 创建有明确发言时间的虚构原话；空日期用于测试历史导入。
Doc msg(String text, String day, {String speaker = her}) => manualMessage(
  '微信',
  speaker,
  text,
  time: day.isEmpty ? '' : '${day}T08:00:00Z',
);

/// 构造模型输出，使用与即时和 Batch 相同的元数据字段。
Doc fact(
  Doc m,
  String summary, {
  String slot = '香菜',
  String kind = 'fact',
  String? topic,
  String? meaning,
  String episode = 'unspecified',
  String start = '',
  bool direct = true,
}) => {
  'source': m['id'],
  'quote': m['text'],
  'topic': topic ?? (kind == 'fact' ? topics[1] : topics[4]),
  'slot': slot,
  'summary': summary,
  'meaning': meaning ?? summary,
  'kind': kind,
  'episode': episode,
  'startedOn': start,
  'subject': 'speaker',
  'clear': direct,
};

/// 从真实导入入口建立原话，再交给共用归档入口。
Future<void> organize(Journal j, String who, Doc m, List<Doc> proposals) async {
  await j.importMessages(who, [m]);
  await j.archive(who, [m], proposals);
}

/// 验证两条整理路径共用的规则、历史数据整理和用户可以操作的批量流程。
void main() {
  late Journal j;
  late String who;
  setUp(() async {
    j = await Journal.open(memory: true);
    await j.addPerson('禾');
    who = j.current;
  });

  test('三天一般感受只留原话，同一句的明确症状仍独立入册', () async {
    for (final (i, text) in ['好累', '今天也很累', '好困'].indexed) {
      final m = msg(text, '2026-11-0${i + 1}');
      await organize(j, who, m, [fact(m, text, slot: '困倦状态', kind: 'feeling')]);
    }
    expect(j.rows(who, 'message'), hasLength(3));
    expect(j.rows(who, 'memory'), isEmpty);
    final mixed = msg('今天很累，还发烧了', '2026-11-04');
    await organize(j, who, mixed, [
      fact(mixed, '很累', slot: '精力', kind: 'feeling'),
      fact(mixed, '发烧', slot: '发烧', kind: 'symptom'),
    ]);
    expect(j.rows(who, 'memory').single, containsPair('summary', '发烧'));
    expect(j.rows(who, 'memory').single['status'], 'saved');
  });

  test('同义改写、晚到批次、未知日期和重复整理保留最新原话；隔离人物和说话人', () async {
    final a = msg('我不吃香菜', '2026-11-01'), b = msg('香菜我也不吃', '2026-11-03');
    final unknown = msg('我不吃香菜', '');
    for (final m in [b, a, unknown, b]) {
      await organize(j, who, m, [fact(m, '不吃香菜', meaning: m['text'])]);
    }
    final first = j.rows(who, 'memory').single;
    expect(first['sources'], [b['id']]);
    expect(first['summary'], '不吃香菜');
    final changed = msg('我现在吃香菜了', '2026-11-08');
    await organize(j, who, changed, [fact(changed, '吃香菜')]);
    final pending = j.rows(who, 'memory').last;
    expect(pending['status'], 'pending');
    await j.reviewPending(who, [pending['id']], 'saved');
    await j.archive(who, [a], [fact(a, '不吃香菜')]);
    expect(j.rows(who, 'memory').map((f) => f['status']), ['past', 'saved']);
    final mine = msg('我不吃香菜', '2026-11-09', speaker: me);
    await organize(j, who, mine, [fact(mine, '不吃香菜')]);
    expect(j.rows(who, 'memory').last['status'], 'saved');
    await j.addPerson('另一个人');
    await organize(j, j.current, a, [fact(a, '不吃香菜')]);
    expect(j.rows(j.current, 'memory').single['sources'], [a['id']]);
  });

  for (final (kind, name) in [
    ('period', '经期'),
    ('illness', '感冒'),
    ('symptom', '头痛'),
  ]) {
    test('$name 同次更新依据，另一次保留，归属不清交由确认', () async {
      final a = msg('昨天开始$name', '2026-10-02'),
          b = msg('这次$name还没结束', '2026-10-03');
      final c = msg('今天又开始$name', '2026-11-01');
      final p = fact(
        a,
        name,
        kind: kind,
        slot: name,
        episode: 'new',
        start: '2026-10-01',
      );
      final more = fact(
        b,
        '$name仍在持续',
        kind: kind,
        slot: name,
        episode: 'continuing',
      );
      for (final (m, entry) in [(a, p), (b, more), (a, p), (b, more)]) {
        await organize(j, who, m, [entry]);
      }
      final previous = j.rows(who, 'memory').single;
      expect(previous['sources'], [b['id']]);
      expect(previous['startedOn'], '2026-10-01');
      await organize(j, who, c, [
        fact(
          c,
          name,
          kind: kind,
          slot: name,
          episode: 'new',
          start: '2026-11-01',
        ),
      ]);
      final unknown = msg('我有$name', '');
      await organize(j, who, unknown, [
        fact(unknown, name, kind: kind, slot: name),
      ]);
      final all = j.rows(who, 'memory');
      expect(all.map((f) => f['status']), ['saved', 'saved', 'pending']);
      await j.mergePendingEvent(who, all.last, all[1]);
      final saved = j.rows(who, 'memory');
      expect(saved, hasLength(2));
      expect(saved.last['sources'], [c['id']]);
      await j.archive(
        who,
        [unknown],
        [fact(unknown, name, kind: kind, slot: name)],
      );
      expect(j.rows(who, 'memory'), hasLength(2));
    });
  }

  test('发言日独立于约定日，程度变化和他人转述不能覆盖已有依据', () async {
    final a = msg('约好12月1日见', '2026-11-01'), b = msg('约好12月2日见', '2026-11-02');
    for (final m in [a, b]) {
      await organize(j, who, m, [
        fact(m, m['text'], topic: topics[3], slot: '见面日期'),
      ]);
    }
    expect(j.rows(who, 'memory').map((f) => f['status']), ['saved', 'pending']);
    final light = msg('我能吃微辣', '2026-11-01'), hot = msg('我能吃重辣', '2026-11-02');
    final third = msg('室友能吃微辣', '2026-11-03');
    for (final m in [light, hot, third]) {
      await organize(j, who, m, [
        {
          ...fact(m, m == hot ? '能吃重辣' : '能吃微辣', slot: '辣度'),
          if (m == third) 'subject': 'other',
        },
      ]);
    }
    final results = j.rows(who, 'memory').where((f) => f['item'] == '辣度');
    expect(results.map((f) => f['status']), ['saved', 'pending', 'pending']);
    expect(results.first['sources'], [light['id']]);
  });

  test('同天明确再次发作分别保留，来源不明时不依日期猜测', () async {
    await j.importMessages(who, [
      msg('中间聊了别的事', '2026-11-01')..['time'] = '2026-11-01T11:30:00Z',
    ]);
    for (final (i, relation) in ['new', 'separate', 'continuing'].indexed) {
      final m = msg(['今天头痛', '下午又头痛了一次', '这次头痛还没好'][i], '2026-11-01')
        ..['time'] = '2026-11-01T1$i:00:00Z';
      await organize(j, who, m, [
        fact(
          m,
          '头痛',
          kind: 'symptom',
          slot: '头痛',
          episode: relation,
          start: relation == 'continuing' ? '' : '2026-11-01',
        ),
      ]);
    }
    expect(j.rows(who, 'memory').map((f) => f['status']), [
      'saved',
      'saved',
      'pending',
    ]);
  });

  test('已变化的选择令整次批处理回滚，同义待确认可一起采用', () async {
    for (final i in [1, 2]) {
      final m = msg('可能喜欢乌龙', '2026-11-0$i');
      await organize(j, who, m, [fact(m, '喜欢乌龙', slot: '乌龙', direct: false)]);
    }
    final ids = j.rows(who, 'memory').map((f) => str(f['id'])).toList();
    final before = jsonEncode(j.rows(who, 'memory'));
    await expectLater(
      j.reviewPending(who, [...ids, '已经不存在'], 'ignored'),
      throwsFormatException,
    );
    expect(jsonEncode(j.rows(who, 'memory')), before);
    await j.reviewPending(who, ids, 'saved');
    final confirmed = j.rows(who, 'memory').single;
    expect(confirmed['status'], 'saved');
    expect(confirmed['reviewedSources'], hasLength(2));
    final latest = msg('我喜欢乌龙', '2026-11-03');
    await organize(j, who, latest, [
      fact(latest, '我喜欢乌龙', meaning: '喜欢乌龙', slot: '乌龙'),
    ]);
    expect(j.rows(who, 'memory').single['sources'], [latest['id']]);
    expect(j.rows(who, 'memory').single['summary'], '喜欢乌龙');
  });

  test('跨批回收只保留最新依据，指向早期原话的续述和中间结果重放仍归入原事件', () async {
    final service = ModelService({
      'base': ModelProvider.openai.base,
      'model': 'gpt-6.2-sol',
    });
    final a = msg('我从今天开始感冒', '2026-11-01'),
        b = msg('这次感冒还没好', '2026-11-02'),
        c = msg('说的还是前面那次感冒', '2026-11-09');
    await j.importMessages(who, [a, b, msg('中间换了话题', '2026-11-05'), c]);
    final first = fact(
      a,
      '感冒',
      slot: '感冒',
      kind: 'illness',
      episode: 'new',
      start: '2026-11-01',
    );
    final second = fact(
      b,
      '感冒未好',
      slot: '感冒',
      kind: 'illness',
      episode: 'continuing',
    );
    await j.archive(who, [a, b], [second, first]);
    final extracted = service.extractionFacts(
      [a, c],
      {
        'facts': [
          {
            ...fact(
              c,
              '仍在感冒',
              slot: '感冒',
              kind: 'illness',
              episode: 'continuing',
            ),
            'source': 'm2',
            'continuesSource': 'm1',
          },
        ],
      },
    );
    await j.archive(who, [a, c], extracted);
    await j.archive(who, [b], [second]);
    expect(j.rows(who, 'memory').single['sources'], [c['id']]);
    expect(j.rows(who, 'memory').single['startedOn'], '2026-11-01');
  });

  test('旧批结果继续接收，损坏的新事件元数据保留整批供重试', () {
    final m = msg('我感冒了', '2026-11-01');
    final service = ModelService({
      'base': ModelProvider.openai.base,
      'model': 'gpt-6.2-sol',
    });
    final old = {
      'source': 'm1',
      'slot': '感冒',
      'topic': topics[4],
      'summary': '感冒',
      'clear': true,
      'subject': 'speaker',
    };
    expect(
      service
          .extractionFacts(
            [m],
            {
              'facts': [old],
            },
          )
          .single['source'],
      m['id'],
    );
    final broken = {
      ...old,
      'kind': 'illness',
      'meaning': '感冒',
      'episode': 'new',
      'startedOn': '2026-02-30',
    };
    expect(
      () => service.extractionFacts(
        [m],
        {
          'facts': [broken],
        },
      ),
      throwsFormatException,
    );
  });

  test('旧库首次打开和备份恢复产生一致结果、重定向草稿、保留人工和不确定记录', () async {
    final a = msg('我不吃香菜', '2026-11-01'), b = msg('香菜我也不吃', '2026-11-03');
    final tired = msg('好困', '2026-11-04'), unsure = msg('她可能不吃香菜', '');
    await j.importMessages(who, [a, b, tired, unsure]);
    await j.importMessages(who, [msg('很累', '')], manualTopic: topics[4]);

    /// 模拟 v1 旧库和备份中没有语义字段的自动记录。
    Change old(
      String id,
      Doc m,
      String summary, {
      bool life = false,
      String status = 'saved',
      bool locked = false,
    }) => change(who, 'memory', {
      'id': id,
      'speaker': her,
      'summary': summary,
      'sources': [m['id']],
      'topic': life ? topics[4] : topics[1],
      'slot': life ? '困倦状态' : '饮食',
      'status': status,
      'locked': locked,
    });
    await j.save([
      old('a', a, '我不吃香菜'),
      old('b', b, '香菜我也不吃', status: 'pending'),
      old('t', tired, '2026年11月04日，好困', life: true, status: 'pending'),
      old('edited', tired, '用户改过的困倦记录', life: true, locked: true),
      old('ignored', a, '忽略决定', status: 'ignored', locked: true),
      old('maybe', unsure, '不吃香菜', status: 'pending'),
    ]);
    await j.saveDraft(who, {
      'persona': 'warm',
      'memories': ['b', 't', 'a'],
    });
    // 将旧库记录直接写入 SQLite，验证首次打开升级迁移与幂等重开。
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('letterbook-upgrade-');
    final factory = databaseFactoryFfi;
    await factory.setDatabasesPath(dir.path);
    final db = await factory.openDatabase(
      '${dir.path}/letterbook.sqlite',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE records(scope TEXT, kind TEXT, id TEXT, data TEXT, PRIMARY KEY(scope,kind,id))',
        ),
      ),
    );
    Future<void> seedScope(String scope, List<String> kinds) async {
      for (final kind in kinds) {
        for (final doc in j.rows(scope, kind)) {
          await db.insert('records', {
            'scope': scope,
            'kind': kind,
            'id': doc['id'],
            'data': jsonEncode(doc),
          });
        }
      }
    }
    await seedScope('', ['person', 'persona', 'setting', 'mapping']);
    await seedScope(who, ['message', 'memory', 'draft']);
    await db.close();
    var disk = await Journal.open(factory: factory);
    addTearDown(() async {
      await disk.db!.close();
      await dir.delete(recursive: true);
    });
    expect(disk.get(who, 'memory', 'b'), isNull);
    expect(disk.get(who, 'memory', 't'), isNull);
    expect(disk.get(who, 'memory', 'a')!['sources'], [b['id']]);
    expect(disk.get(who, 'draft', 'reply')!['memories'], ['a']);
    expect(disk.get(who, 'draft', 'reply')!['persona'], 'warm');
    expect(disk.get(who, 'memory', 'maybe')!['status'], 'pending');
    expect(disk.get(who, 'memory', 'edited')!['summary'], '用户改过的困倦记录');
    expect(disk.get(who, 'memory', 'ignored')!['status'], 'ignored');
    expect(disk.rows(who, 'message'), hasLength(5));
    expect(
      disk.rows(who, 'memory').where((f) => f['slot'] == '手记').single['summary'],
      '很累',
    );
    final snapshot = jsonEncode(disk.rows(who, 'memory'));
    await disk.db!.close();
    disk = await Journal.open(factory: factory);
    expect(jsonEncode(disk.rows(who, 'memory')), snapshot);
    // 在第二条写入时让 SQLite 报错，数据库和页面读到的状态都应回滚。
    final extra = msg('也许周末看电影', '2026-11-10');
    await organize(disk, who, extra, [
      fact(extra, '周末看电影', topic: topics[2], slot: '电影', direct: false),
    ]);
    final chosen = ['maybe', str(disk.rows(who, 'memory').last['id'])];
    await disk.db!.execute(
      "CREATE TRIGGER reject_review BEFORE INSERT ON records "
      "WHEN NEW.kind='memory' AND json_extract(NEW.data,'\$.slot')='电影' "
      "BEGIN SELECT RAISE(ABORT,'review failed'); END",
    );
    await expectLater(
      disk.reviewPending(who, chosen, 'ignored'),
      throwsA(isA<DatabaseException>()),
    );
    expect(
      chosen.map((id) => disk.get(who, 'memory', id)!['status']),
      everyElement('pending'),
    );
    await disk.db!.close();
    disk = await Journal.open(factory: factory);
    expect(
      chosen.map((id) => disk.get(who, 'memory', id)!['status']),
      everyElement('pending'),
    );
    await disk.db!.execute('DROP TRIGGER reject_review');
    await disk.reviewPending(who, chosen, 'ignored');
    expect(
      chosen.map((id) => disk.get(who, 'memory', id)!['status']),
      everyElement('ignored'),
    );
  });

  testWidgets('分类全选、互斥提示、取消和批量采用忽略会同步首页计数', (t) async {
    // 在组件测试的时钟中创建事务队列，页面交互和提交均由 pump 推进。
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final who = j.current;
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final (summary, topic, slot, speaker) in [
      ('吃香菜', topics[1], '香菜', her),
      ('不吃香菜', topics[1], '香菜', her),
      ('约好见面', topics[3], '见面', me),
    ]) {
      final m = msg(summary, '2026-11-01', speaker: speaker);
      await organize(j, who, m, [
        fact(m, summary, topic: topic, slot: slot, direct: false),
      ]);
    }

    /// 从当前可见页面点击文字并等待路由、弹框及列表刷新。
    Future<void> tap(String text) async {
      await t.tap(find.text(text).last);
      await t.pumpAndSettle();
    }

    await t.pumpWidget(LetterApp(j));
    await t.pumpAndSettle();
    await tap('3 条待确认');
    expect(find.text('喜好与忌口 · 2 条'), findsOneWidget);
    await tap('选择');
    await tap('喜好与忌口 · 2 条');
    expect(find.text('已选 2 条'), findsOneWidget);
    await tap('批量采用');
    expect(find.textContaining('请只选其中一条'), findsOneWidget);
    await tap('好');
    await tap('不吃香菜');
    await tap('约定与承诺 · 1 条');
    await tap('批量采用');
    expect(find.text('批量采用 2 条记忆？'), findsOneWidget);
    await tap('取消');
    expect(find.text('已选 2 条'), findsOneWidget);
    await tap('批量采用');
    await tap('批量采用');
    await t.pageBack();
    await t.pumpAndSettle();
    await tap('1 条待确认');
    await tap('选择');
    await tap('喜好与忌口 · 1 条');
    await tap('批量忽略');
    await tap('批量忽略');
    expect(find.text('这里已整理完。'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.textContaining('条待确认'), findsNothing);
    expect(j.rows(who, 'memory').map((f) => f['status']), [
      'saved',
      'ignored',
      'saved',
    ]);
  });
}
