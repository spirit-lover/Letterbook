import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';

/// 虚构字段依据 WeFlow JsonFormatter 与 DouyinDataReview ChatMessage；不含真实账号内容。
Doc wechat() => {
  'weflow': {},
  'session': {'accountId': 'friend', 'displayName': '禾', 'type': '私聊'},
  'messages': [
    {
      'localId': 1,
      'platformMessageId': '9223372036854775806',
      'createTime': 1732000000,
      'content': '露营',
      'appMsgKind': 'link',
      'linkTitle': '山间营地',
      'linkUrl': 'https://example.org/camp',
      'isSend': 0,
      'senderUsername': 'friend',
      'senderDisplayName': '禾',
    },
    {
      'localId': 2,
      'replyToMessageId': '9223372036854775806',
      'createTime': 1732000001,
      'content': '周五我订。',
      'isSend': 1,
      'senderUsername': 'self',
      'senderDisplayName': '本人',
    },
  ],
};

/// 抖音快照可以同时包含多个私聊及群统计。
Doc douyin() => {
  'schemaVersion': 2,
  'chatConversations': [
    {'id': 'c1', 'kind': 'friend', 'name': '禾'},
    {'id': 'c2', 'kind': 'friend', 'name': '棠'},
    {'id': 'g', 'kind': 'group', 'name': '群'},
  ],
  'chatMessages': [
    {
      'id': '90071992547409931',
      'senderId': '01',
      'senderName': '禾',
      'conversationId': 'c1',
      'sentAt': '2026-10-01T08:00:00Z',
      'text': '山间营地',
      'type': 'share',
      'share': {
        'title': '山间营地',
        'url': 'https://example.org/c',
        'coverUrl': 'https://example.org/cover.jpg',
      },
    },
    {
      'id': 'm2',
      'senderId': '02',
      'senderName': '本人',
      'conversationId': 'c1',
      'text': '下周去看看',
      'type': 'text',
    },
    {
      'id': 'm3',
      'senderId': '03',
      'senderName': '棠',
      'conversationId': 'c2',
      'text': '你好',
      'type': 'text',
    },
    {
      'id': 'm4',
      'senderId': '03',
      'conversationId': 'g',
      'text': '不导入',
      'type': 'text',
    },
  ],
};

/// 构建带逐字证据的模型候选。
Doc proposal(
  Doc m,
  String summary, {
  bool clear = true,
  String subject = 'speaker',
}) => {
  'source': m['id'],
  'quote': m['text'],
  'summary': summary,
  'topic': topics[1],
  'slot': '奶茶甜度',
  'subject': subject,
  'clear': clear,
};

/// 验证真实 SQLite、导入契约和模型接口边界。
void main() {
  test('微信长ID及引用精确，导出行号变动不会复制原话', () {
    final raw = wechat(),
        c = parseExport(jsonEncode(raw)).single,
        msgs = c.resolve(c.suggestedMe!);
    expect(msgs.map((m) => m['speaker']), [her, me]);
    expect(msgs[1]['reply'], msgs[0]['id']);
    expect(msgs[0]['id'], contains('9223372036854775806'));
    expect(msgs[0]['url'], 'https://example.org/camp');
    raw['messages'][1]['localId'] = 999;
    expect(
      parseExport(jsonEncode(raw)).single.messages[1]['id'],
      msgs[1]['id'],
    );
  });
  test('抖音会话隔离，卡片原样保留，时间相邻不生成引用', () {
    final all = parseExport(jsonEncode(douyin()));
    expect(all.map((c) => c.name), ['禾', '棠']);
    final rows = all.first.resolve('02');
    expect(rows.first['title'], '山间营地');
    expect(rows.first['cover'], endsWith('cover.jpg'));
    expect(rows.last['reply'], '');
    expect(rows.last['time'], '');
    expect(rows.last['speaker'], me);
  });
  test('拒绝群聊、非导出文件与危险链接', () {
    final w = wechat();
    w['session']['type'] = '群聊';
    expect(() => parseExport(jsonEncode(w)), throwsFormatException);
    expect(() => parseExport('{}'), throwsFormatException);
    expect(webUrl('javascript:alert(1)'), '');
    expect(() => modelUri('http://bad.example/v1'), throwsFormatException);
    expect(
      () => modelUri('https://user:secret@host/v1'),
      throwsFormatException,
    );
  });
  test('并发重复导入、陌生映射和单独分享', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final who = j.current, c = parseExport(jsonEncode(douyin())).first;
    final m = c.resolve('02');
    final mapping = {'id': c.key, 'person': who, 'self': '02'};
    final result = await Future.wait([
      j.importMessages(who, m, mapping: mapping),
      j.importMessages(who, m, mapping: mapping),
    ]);
    expect(result, [2, 0]);
    expect(j.rows(who, 'memory').single['topic'], topics.last);
    await j.addPerson('棠');
    await expectLater(
      j.importMessages(
        j.current,
        m,
        mapping: {...mapping, 'person': j.current},
      ),
      throwsFormatException,
    );
    expect(j.rows(j.current, 'message'), isEmpty);
  });
  test('明确事实入册、矛盾待确认、拒绝错误证据、锁定手改和忽略', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final who = j.current;
    final a = manualMessage('微信', her, '我喝全糖'),
        b = manualMessage('抖音', her, '最近喝无糖'),
        c = manualMessage('微信', me, '她也许喜欢珍珠');
    await j.importMessages(who, [a, b, c]);
    await j.archive(
      who,
      [a],
      [
        proposal(a, '全糖'),
        {...proposal(a, '虚构'), 'quote': '不存在'},
      ],
    );
    await j.archive(who, [a], [proposal(a, '全糖')]);
    expect(j.rows(who, 'memory').single['sources'], [a['id']]);
    await j.archive(
      who,
      [b, c],
      [proposal(b, '无糖'), proposal(c, '她可能喜欢珍珠', subject: 'other')],
    );
    final facts = j.rows(who, 'memory');
    expect(facts.map((f) => f['status']), ['saved', 'pending', 'pending']);
    expect(facts.last['speaker'], me);
    await j.review(who, facts[1], 'saved', '近期无糖');
    await j.review(who, facts[2], 'ignored', '她可能喜欢珍珠');
    await j.archive(who, [b, c], [proposal(b, '模型改写'), proposal(c, '再次推荐')]);
    expect(j.rows(who, 'memory').map((f) => f['status']), [
      'past',
      'saved',
      'ignored',
    ]);
    expect(j.rows(who, 'memory')[1]['summary'], '近期无糖');
  });
  test('备份还原及损坏备份回滚，密钥不进入备份', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final who = j.current;
    final m = manualMessage('小红书', her, '分享', url: 'https://example.org');
    await j.importMessages(who, [m]);
    final file = j.backup();
    await j.addPerson('棠');
    await j.restore(file);
    expect(j.current, who);
    expect(j.backup(), file);
    final broken = jsonDecode(file);
    (broken['records'] as List).removeWhere((r) => r['kind'] == 'message');
    await expectLater(j.restore(jsonEncode(broken)), throwsFormatException);
    expect(j.backup(), file);
  });
  test('SQLite 关闭重开仍有原话，备份还原持久化', () async {
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('letterbook-test-');
    await factory.setDatabasesPath(dir.path);
    try {
      final a = await Journal.open(factory: factory);
      await a.addPerson('禾');
      final p = a.current;
      await a.importMessages(p, [manualMessage('微信', me, '我订位')]);
      final backup = a.backup();
      await a.db!.close();
      final b = await Journal.open(factory: factory);
      expect(b.current, p);
      expect(b.rows(p, 'message').single['text'], '我订位');
      await b.addPerson('另一个人');
      await b.restore(backup);
      expect(b.rows('', 'person').length, 1);
      await b.db!.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('模型请求只含勾选材料，内部消息ID不离开手机', () async {
    final m = manualMessage('微信', her, '我喜欢喝茶');
    final client = MockClient((req) async {
      expect(req.url.toString(), 'https://fixture.invalid/v1/chat/completions');
      expect(req.headers['Authorization'], 'Bearer test-only');
      expect(req.body, isNot(contains(m['id'])));
      expect(req.body, contains('m1'));
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'facts': [
                      {'source': 'm1', 'quote': '喝茶'},
                    ],
                  }),
                },
              },
            ],
          }),
        ),
        200,
      );
    });
    final service = ModelService({
      'base': 'https://fixture.invalid/v1',
      'key': 'test-only',
      'model': 'fixture',
    }, client: client);
    expect((await service.extract([m])).single['source'], m['id']);
  });
  test('批量整理同时限制条数和字节，超长单条仍原样尝试', () async {
    final selected = [
      for (var i = 0; i < 20; i++) manualMessage('微信', her, '原话 $i'),
      for (var i = 0; i < 3; i++) manualMessage('微信', her, '茶' * 920),
      manualMessage('微信', her, '茶' * 3000),
    ];
    final requests = <List<dynamic>>[];
    final client = MockClient((req) async {
      final body = jsonDecode(utf8.decode(req.bodyBytes));
      final content = jsonDecode(body['messages'].last['content']);
      requests.add(content['messages']);
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '{"facts":[]}'},
            },
          ],
        }),
        200,
      );
    });
    final service = ModelService({
      'base': 'https://fixture.invalid/v1',
      'key': 'test-only',
      'model': 'fixture',
    }, client: client);

    final batches = await service.extractBatches(selected).toList();
    expect(requests.map((batch) => batch.length), [10, 10, 2, 1, 1]);
    expect(
      requests.expand((batch) => batch.map((m) => m['text'])),
      selected.map((m) => m['text']),
    );
    expect(batches.expand((batch) => batch.messages), selected);
  });
  test('裸分享的标题不会成为偏好，重新导入可补充人工关联', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final who = j.current;
    final rows = parseExport(jsonEncode(douyin())).first.resolve('02');
    await j.importMessages(who, rows);
    final card = rows.first, comment = rows.last;
    await j.archive(who, [card], [proposal(card, '喜欢露营')]);
    expect(j.rows(who, 'memory').single['topic'], topics.last);
    expect(
      await j.importMessages(
        who,
        rows,
        manualLinks: {comment['id']: card['id']},
      ),
      0,
    );
    expect(j.get(who, 'message', comment['id'])?['reply'], card['id']);
  });
  test('按人物保留输入和备注，旧备份中的候选不会再次导出', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('甲');
    final a = j.current;
    await j.saveDraft(a, {'input': '第一句话'});
    await j.addPerson('乙');
    await j.saveDraft(a, {'input': '我后来改过的输入'});
    await j.saveDraft(a, {'notes': '希望轻松一点'});
    expect(j.get(a, 'draft', 'reply')?['input'], '我后来改过的输入');
    expect(j.get(j.current, 'draft', 'reply'), isNull);
    expect(j.rows(a, 'message'), isEmpty);
    final backup = j.backup();
    final legacy = jsonDecode(backup);
    final draft = legacy['records'].singleWhere(
      (r) => r['kind'] == 'draft',
    )['doc'];
    draft['options'] = [
      {'label': '接话', 'text': '收到'},
    ];
    draft['generatedFor'] = '第一句话';
    await j.restore(jsonEncode(legacy));
    expect(j.backup(), backup);
    draft.remove('notes');
    await j.restore(jsonEncode(legacy));
    expect(j.get(a, 'draft', 'reply')?['options'], isEmpty);
    expect(j.get(a, 'draft', 'reply')?['input'], '我后来改过的输入');
  });
  test('同一事实合并两个来源，手动录入可直接入册', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final p = j.current;
    final a = manualMessage('微信', her, '我习惯少糖'),
        b = manualMessage('抖音', her, '我习惯少糖');
    await j.importMessages(p, [a, b]);
    await j.archive(p, [a, b], [proposal(a, '少糖'), proposal(b, '少糖')]);
    expect(j.rows(p, 'memory').single['sources'], [a['id'], b['id']]);
    await j.importMessages(p, [
      manualMessage('小红书', me, '星期天见'),
    ], manualTopic: topics[3]);
    expect(j.rows(p, 'memory').last['locked'], true);
  });
  test('微信回复保留引文用来阅读，却不会把别人的引文归给发言人', () async {
    final file = wechat(), raw = file['messages'][1];
    raw['content'] = '好[引用 禾：我喜欢桂花]';
    raw['appMsgKind'] = 'quote';
    raw['quotedContent'] = '我喜欢桂花';
    final m = parseExport(jsonEncode(file)).single.resolve('self').last;
    expect(m['text'], contains('我喜欢桂花'));
    expect(modelExcerpts([m]).single['text'], '好');
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    await j.importMessages(j.current, [m]);
    await j.archive(
      j.current,
      [m],
      [
        {...proposal(m, '喜欢桂花'), 'quote': '我喜欢桂花'},
      ],
    );
    expect(j.rows(j.current, 'memory'), isEmpty);
  });
  test('官方模型使用受限分类和来源编号，入册依据取自本机原话', () async {
    final m = manualMessage('微信', her, '我喝桂花乌龙。');
    final client = MockClient((req) async {
      final body = jsonDecode(req.body);
      final fields =
          body['response_format']['json_schema']['schema']['properties']['facts']['items']['properties'];
      expect(fields['source']['enum'], ['m1']);
      expect(fields['topic']['enum'], topics.take(5).toList());
      final result = {
        'facts': [
          {
            'source': 'm1',
            'topic': topics[1],
            'subject': 'speaker',
            'clear': true,
            'slot': '饮品',
            'summary': '喜欢桂花乌龙',
          },
        ],
      };
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'choices': [
              {
                'message': {'content': jsonEncode(result)},
              },
            ],
          }),
        ),
        200,
      );
    });
    final service = ModelService({
      'base': 'https://api.openai.com/v1',
      'model': 'gpt-4.1-mini',
      'key': 'fake',
    }, client: client);
    final facts = await service.extract([m]);
    expect(facts.single['quote'], m['text']);
    expect(facts.single['source'], m['id']);
  });
  test('模型失败或候选不足会明确报错', () async {
    final conf = {
      'base': 'https://test.invalid/v1',
      'key': 'fake',
      'model': 'fixture',
    };
    for (final code in [401, 503, 200]) {
      final service = ModelService(
        conf,
        client: MockClient(
          (req) async =>
              http.Response('{"choices":[{"message":{"content":"{}"}}]}', code),
        ),
      );
      await expectLater(
        service.replies(builtinPersonas.first, '你好', [], []),
        throwsFormatException,
      );
    }
  });
}
