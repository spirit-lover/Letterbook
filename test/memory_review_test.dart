import 'dart:convert';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Doc msg(String text, String day, {String speaker = her}) => manualMessage(
  '微信',
  speaker,
  text,
  time: day.isEmpty ? '' : '${day}T08:00:00Z',
);

Doc fact(
  Doc m,
  String summary, {
  String slot = '香菜',
  String kind = 'fact',
  String? topic,
  String? section,
  String? meaning,
  String episode = 'unspecified',
  String start = '',
  bool direct = true,
}) => {
  'source': m['id'],
  'quote': m['text'],
  'section': ?section,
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

Future<void> organize(Journal j, String who, Doc m, List<Doc> proposals) async {
  await j.importMessages(who, [m]);
  await j.archive(who, [m], proposals);
}

void main() {
  late Journal j;
  late String who;
  setUp(() async {
    j = await Journal.open(memory: true);
    await j.addPerson('禾');
    who = j.current;
  });

  test('一般身体感受只保留在原话中，明确症状与经期独立入档', () async {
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
    expect(j.rows(who, 'memory').single['summary'], '发烧');
    expect(sectionOf(j.rows(who, 'memory').single), ProfileSection.health);
  });

  test('跨喜好与忌口同事项前后矛盾（从不吃香菜变为吃香菜）准确进入待确认', () async {
    final a = msg('我不吃香菜', '2026-11-01'), b = msg('香菜我也不吃', '2026-11-03');
    for (final m in [b, a]) {
      await organize(j, who, m, [fact(m, '不吃香菜', meaning: m['text'])]);
    }
    final first = j.rows(who, 'memory').single;
    expect(sectionOf(first), ProfileSection.dislikes);
    expect(first['sources'], [b['id']]);

    final changed = msg('我现在吃香菜了', '2026-11-08');
    await organize(j, who, changed, [fact(changed, '吃香菜')]);
    final pending = j.rows(who, 'memory').last;
    expect(pending['status'], 'pending');
    expect(j.conflictingSavedFor(who, pending)?['id'], first['id']);

    await j.reviewPending(who, [pending['id']], 'saved');
    expect(j.rows(who, 'memory').map((f) => f['status']), ['past', 'saved']);
  });

  test('同槽位并列喜好支持在待确认中执行合并追加（append）并保留全部原话证据', () async {
    final m1 = msg('我喜欢满天星和玫瑰', '2026-11-01');
    final m2 = msg('郁金香我也超喜欢', '2026-11-05');
    await j.importMessages(who, [m1, m2]);

    // 先保存人工锁定的初始条目，后续补充项进入待确认供一键合并。
    await j.upsertMemory(
      who,
      section: ProfileSection.likes,
      slot: '花',
      summary: '满天星和玫瑰',
      sources: [str(m1['id'])],
    );
    await j.archive(who, [m2], [
      {
        ...fact(m2, '郁金香', section: 'likes', slot: '花'),
        'mergeMode': 'append',
      },
    ]);
    final pending = j
        .rows(who, 'memory')
        .singleWhere((f) => f['status'] == 'pending');
    await j.review(who, pending, 'append', str(pending['summary']));

    final active = j
        .rows(who, 'memory')
        .where((f) => f['status'] == 'saved')
        .single;
    expect(active['summary'], '满天星和玫瑰，郁金香');
    expect(active['sources'], containsAll([m1['id'], m2['id']]));
  });

  test('旧库首次打开平滑迁移至 v4 活文档板块，并自动清退误归入她简介的男方自述脏数据', () async {
    final a = msg('我不吃香菜', '2026-11-01'), b = msg('香菜我也不吃', '2026-11-03');
    final tired = msg('好困', '2026-11-04');
    final wrongSelf = msg('我是江苏人，178cm', '2026-11-05', speaker: me);
    await j.importMessages(who, [a, b, tired, wrongSelf]);

    Change old(
      String id,
      Doc m,
      String summary, {
      bool life = false,
      String status = 'saved',
    }) => change(who, 'memory', {
      'id': id,
      'speaker': her,
      'summary': summary,
      'sources': [m['id']],
      'topic': life ? topics[4] : topics[1],
      'slot': life ? '困倦状态' : '饮食',
      'status': status,
      'locked': false,
    });

    await j.save([
      old('a', a, '我不吃香菜'),
      old('b', b, '香菜我也不吃', status: 'pending'),
      old('t', tired, '2026年11月04日，好困', life: true, status: 'pending'),
      change(who, 'memory', {
        'id': 'wrong_me_profile',
        'speaker': me,
        'section': ProfileSection.profile.name,
        'topic': topics[4],
        'slot': '老家与身高',
        'item': '老家与身高',
        'meaning': '江苏人，178cm',
        'summary': '江苏人，178cm',
        'kind': 'fact',
        'sources': [wrongSelf['id']],
        'status': 'saved',
        'locked': false,
      }),
    ]);

    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('letterbook-v3-mig-');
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
    for (final scope in ['', who]) {
      for (final kind in ['person', 'persona', 'setting', 'message', 'memory']) {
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
    await db.close();

    final disk = await Journal.open(factory: factory);
    addTearDown(() async {
      await disk.db!.close();
      await dir.delete(recursive: true);
    });
    expect(disk.get(who, 'memory', 'b'), isNull);
    expect(disk.get(who, 'memory', 't'), isNull);
    expect(disk.get(who, 'memory', 'wrong_me_profile'), isNull);
    expect(disk.get(who, 'memory', 'a')!['section'], ProfileSection.dislikes.name);
    expect(disk.get(who, 'memory', 'a')!['sources'], [b['id']]);
  });

  testWidgets('待确认对比工作台：支持一键采用无冲突项、多选互斥拦截与卡片内联裁决', (t) async {
    // 在 FakeAsync 时钟内独立创建 Journal 队列，使组件点击触发的事务可由 pump 推进。
    final localJ = await Journal.open(memory: true);
    await localJ.addPerson('禾');
    final localWho = localJ.current;
    await t.binding.setSurfaceSize(const Size(430, 920));
    addTearDown(() => t.binding.setSurfaceSize(null));

    for (final (summary, sec, slot) in [
      ('吃香菜', 'likes', '香菜'),
      ('不吃香菜', 'dislikes', '香菜'),
      ('天秤座，ESTJ', 'profile', '星座或MBTI'),
    ]) {
      final m = msg(summary, '2026-11-01');
      await organize(localJ, localWho, m, [
        fact(m, summary, section: sec, slot: slot, direct: false),
      ]);
    }

    Future<void> tap(String text) async {
      final f = find.text(text).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await t.pumpWidget(LetterApp(localJ));
    await t.pumpAndSettle();
    await tap('3 条待确认记录');

    // 先测试多选同时勾选两条香菜互斥说法会被拦截。
    await tap('多选');
    await tap('本页全选');
    await tap('批量采用');
    expect(find.textContaining('请只选其中一条'), findsOneWidget);
    await tap('好');
    await tap('完成');

    // 第 1 次点击底部卡片（吃香菜）采用入档后，另一条香菜变为「替换旧值」，剩余天秤座仍可「采用入档」。
    await tap('采用入档');
    expect(find.text('待确认（2）'), findsOneWidget);
    await tap('替换旧值');
    await tap('采用入档');
    expect(find.text('待确认列表已全部处理完毕。'), findsOneWidget);
  });
}
