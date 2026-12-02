import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';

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

Doc proposal(
  Doc m,
  String summary, {
  bool clear = true,
  String subject = 'speaker',
  String section = 'likes',
  String slot = '奶茶甜度',
}) => {
  'source': m['id'],
  'quote': m['text'],
  'summary': summary,
  'section': section,
  'slot': slot,
  'subject': subject,
  'clear': clear,
};

void main() {
  test('微信 WeFlow 与抖音 DouyinDataReview 兼容，长整型 ID 保持字符串精确映射', () {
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

    final all = parseExport(jsonEncode(douyin()));
    expect(all.map((x) => x.name), ['禾', '棠']);
    final rows = all.first.resolve('02');
    expect(rows.first['title'], '山间营地');
    expect(rows.last['speaker'], me);
  });

  test('活文档 CRUD、Checklist 勾选切换与《女朋友.md》同款 Markdown 全文生成', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('女朋友', motto: '你要带楠宝走出自我怀疑泥潭。');
    final who = j.current;

    await j.upsertMemory(
      who,
      section: ProfileSection.profile,
      slot: '姓名',
      summary: '洪亚楠',
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.likes,
      slot: '花',
      summary: '满天星和玫瑰，多头玫瑰，郁金香',
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.dislikes,
      slot: '食物',
      summary: '鱼、香菜、姜、腥味、羊肉、苦瓜',
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.taboos,
      slot: '骗人',
      summary: '无论任何事都不能骗她',
    );
    final todo1 = await j.upsertMemory(
      who,
      section: ProfileSection.todos,
      slot: '表情习惯',
      summary: '发文字时最后不要加emoji表情，显的老气',
      done: true,
    );
    final todo2 = await j.upsertMemory(
      who,
      section: ProfileSection.todos,
      slot: '沟通思考',
      summary: '说话多思考思考，不要主观臆断',
      done: false,
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.guide,
      slot: '哄女朋友流程',
      summary: '先去承认错误，回顾错误原因，保证后续不再犯，提出补偿方案',
    );

    // 切换 Checklist 完成态。
    await j.toggleChecklist(who, str(todo2['id']));
    expect(j.get(who, 'memory', str(todo2['id']))!['done'], isTrue);
    await j.toggleChecklist(who, str(todo2['id']));
    expect(j.get(who, 'memory', str(todo2['id']))!['done'], isFalse);
    expect(j.get(who, 'memory', str(todo1['id']))!['done'], isTrue);

    final md = renderProfileMarkdown(
      j.get('', 'person', who)!,
      j.rows(who, 'memory'),
    );
    expect(md, contains('# 女朋友'));
    expect(md, contains('## 个人简介：\n姓名：洪亚楠'));
    expect(md, contains('## 喜好：\n\n| 项目 | 内容 |\n| --- | --- |\n| 花 | 满天星和玫瑰，多头玫瑰，郁金香 |'));
    expect(md, contains('## 不喜欢：'));
    expect(md, contains('| 食物 | 鱼、香菜、姜、腥味、羊肉、苦瓜 |'));
    expect(md, contains('## 雷点：'));
    expect(md, contains('| 骗人 | 无论任何事都不能骗她 |'));
    expect(md, contains('- [x] 发文字时最后不要加emoji表情，显的老气'));
    expect(md, contains('- [ ] 说话多思考思考，不要主观臆断'));
    expect(md, contains('# 你要带楠宝走出自我怀疑泥潭。'));
    expect(md, contains('哄女朋友流程：先去承认错误'));
  });

  test('设置中心 4 级数据清理：清待确认、重置自动提取保留原话与手写、清空原话保留档案、删单人与清全库', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('楠宝');
    final who = j.current;

    final m1 = manualMessage('微信', her, '我喝三分糖');
    final m2 = manualMessage('微信', her, '最近改喝无糖了');
    await j.importMessages(who, [m1, m2]);
    await j.upsertMemory(
      who,
      section: ProfileSection.taboos,
      slot: '手写红线',
      summary: '绝不冷暴力',
    );
    await j.archive(who, [m1], [proposal(m1, '三分糖')]);
    await j.archive(who, [m2], [proposal(m2, '无糖')]);

    expect(j.unorganizedMessages(who), isEmpty);
    expect(
      j.rows(who, 'memory').where((f) => f['status'] == 'pending'),
      hasLength(1),
    );

    // 第 1 级：仅清理待确认。
    expect(await j.clearPendingMemories(who), 1);
    expect(
      j.rows(who, 'memory').where((f) => f['status'] == 'pending'),
      isEmpty,
    );
    expect(j.rows(who, 'memory').where((f) => f['status'] == 'saved'), hasLength(2));

    // 第 2 级：重置自动提取档案（保留手写红线，且原话恢复为未整理状态）。
    expect(await j.clearExtractedMemories(who, keepManual: true), 1);
    expect(j.rows(who, 'memory').single['summary'], '绝不冷暴力');
    expect(j.unorganizedMessages(who), hasLength(2));

    // 重新入档一条后测试第 3 级：清理原话历史但保留已保存的个人档案文字。
    await j.archive(who, [m1], [proposal(m1, '三分糖')]);
    expect(await j.clearChatHistory(who), 2);
    expect(j.rows(who, 'message'), isEmpty);
    final keptMemories = j.rows(who, 'memory');
    expect(keptMemories.map((f) => f['summary']), containsAll(['绝不冷暴力', '三分糖']));
    expect(keptMemories.every((f) => (f['sources'] as List).isEmpty), isTrue);

    // 第 4A 级：删除单个人物后自动切到另一人物。
    await j.addPerson('备用档案');
    final secondWho = j.current;
    await j.deletePersonArchive(who);
    expect(j.get('', 'person', who), isNull);
    expect(j.current, secondWho);

    // 第 4B 级：清空全部本机数据，保留内置人设但清空所有人物。
    await j.clearAllLocalData();
    expect(j.rows('', 'person'), isEmpty);
    expect(j.current, isEmpty);
    expect(j.rows('', 'persona'), hasLength(3));
  });

  test('官方与兼容模型提取请求不泄露本地消息内部 ID，且正确还原证据映射', () async {
    final m = manualMessage('微信', her, '我喜欢喝桂花乌龙。');
    final client = MockClient((req) async {
      expect(req.body, isNot(contains(m['id'])));
      expect(req.body, contains('m1'));
      final body = jsonDecode(req.body);
      final fields =
          body['response_format']['json_schema']['schema']['properties']['facts']['items']['properties'];
      expect(fields['source']['enum'], ['m1']);
      expect(fields['about']['enum'], ['her', 'us', 'me', 'other']);
      expect(fields.containsKey('subject'), isFalse);
      expect(fields['section']['enum'], containsAll(['profile', 'likes', 'taboos', 'todos']));
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'facts': [
                      {
                        'source': 'm1',
                        'section': 'likes',
                        'slot': '奶茶',
                        'summary': '桂花乌龙',
                        'about': 'her',
                        'clear': true,
                      },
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
      'base': 'https://api.openai.com/v1',
      'model': 'gpt-4.1-mini',
      'key': 'fake',
    }, client: client);
    final facts = await service.extract([m]);
    expect(facts.single['source'], m['id']);
    expect(facts.single['section'], 'likes');
    expect(facts.single['about'], 'her');
  });

  test('主体归属硬门禁：我说关于我自己的背景喜恶 100% 拦截，复述她的事进待确认，我的改进承诺正常入清单', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('楠宝');
    final who = j.current;

    final mySelfTalk = manualMessage(
      '微信',
      me,
      '我是江苏人，大学读软件工程，平时不吃香菜',
      time: '2026-11-10T08:00:00Z',
    );
    final myNoteAboutHer = manualMessage(
      '微信',
      me,
      '记下来啦，你穿37码的鞋',
      time: '2026-11-10T08:05:00Z',
    );
    final myPromise = manualMessage(
      '微信',
      me,
      '以后发文字最后不加老气emoji了，还欠你一对戒指',
      time: '2026-11-10T08:10:00Z',
    );
    final herSelfTalk = manualMessage(
      '微信',
      her,
      '我是安徽阜阳人，天秤座',
      time: '2026-11-10T08:15:00Z',
    );
    await j.importMessages(who, [
      mySelfTalk,
      myNoteAboutHer,
      myPromise,
      herSelfTalk,
    ]);

    // 1. 即使模型误将“我”的自述提取为 profile / dislikes（无论标 about=me 还是旧版 subject=speaker），入库层均 100% 丢弃。
    final rejected = await j.archive(who, [mySelfTalk], [
      {
        'source': mySelfTalk['id'],
        'quote': mySelfTalk['text'],
        'section': 'profile',
        'slot': '老家与专业',
        'summary': '江苏人，大学读软件工程',
        'about': 'me',
        'clear': true,
      },
      {
        'source': mySelfTalk['id'],
        'quote': mySelfTalk['text'],
        'section': 'dislikes',
        'slot': '食物',
        'summary': '不吃香菜',
        'subject': 'speaker',
        'clear': true,
      },
    ]);
    expect(rejected.saved, 0);
    expect(rejected.pending, 0);
    expect(j.rows(who, 'memory'), isEmpty);

    // 2. “我”在对话中备忘“她”的尺码（about=her）：只允许进 pending 待核实，不直接覆盖她的档案。
    final noteRes = await j.archive(who, [myNoteAboutHer], [
      {
        'source': myNoteAboutHer['id'],
        'quote': myNoteAboutHer['text'],
        'section': 'profile',
        'slot': '穿戴尺码',
        'summary': '穿37码的鞋',
        'about': 'her',
        'clear': true,
      },
    ]);
    expect(noteRes.saved, 0);
    expect(noteRes.pending, 1);

    // 3. “我”说的自我改进项与承诺（todos）以及“她”亲口说的个人简介（profile）正常直接入档。
    final validRes = await j.archive(who, [myPromise, herSelfTalk], [
      {
        'source': myPromise['id'],
        'quote': myPromise['text'],
        'section': 'todos',
        'slot': '沟通习惯',
        'summary': '发文字最后不加老气emoji，补送一对戒指',
        'about': 'us',
        'clear': true,
      },
      {
        'source': herSelfTalk['id'],
        'quote': herSelfTalk['text'],
        'section': 'profile',
        'slot': '老家与星座',
        'summary': '安徽阜阳人，天秤座',
        'about': 'her',
        'clear': true,
      },
    ]);
    expect(validRes.saved, 2);

    final md = renderProfileMarkdown(
      j.get('', 'person', who)!,
      j.rows(who, 'memory'),
    );
    expect(md, contains('安徽阜阳人，天秤座'));
    expect(md, contains('发文字最后不加老气emoji'));
    expect(md, isNot(contains('江苏人')));
    expect(md, isNot(contains('软件工程')));
  });

  test('4000 条大批量聊天导入、幂等去重、有序缓存与时间窗分幕在秒级内完成', () async {
    const total = 4000;
    final raw = {
      'metadata': {
        'application': 'Moect',
        'session': 'wx-friend-4k',
        'name': '楠宝',
      },
      'messages': [
        for (var i = 0; i < total; i++)
          {
            'server_id': '90000${i.toString().padLeft(5, '0')}',
            'sender_wxid': i.isEven ? 'wx-friend-4k' : 'wx-self',
            'sender': i.isEven ? '楠宝' : '我',
            'is_sender': i.isOdd,
            'text': i == 1999 ? '我喜欢喝桂花乌龙三分糖' : '日常聊天记录第 $i 条',
            'create_time': 1760000000 + i * 60,
            'kind': 'text',
          },
      ],
    };
    final watch = Stopwatch()..start();
    final chats = parseExport(jsonEncode(raw));
    final resolved = chats.single.resolve('wx-self');
    final j = await Journal.open(memory: true);
    await j.addPerson('楠宝');
    final who = j.current;
    expect(await j.importMessages(who, resolved), total);
    expect(await j.importMessages(who, resolved), 0);

    final scenes = buildSceneWindows(j.unorganizedMessages(who));
    expect(scenes.length, lessThanOrEqualTo(85));
    watch.stop();
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });
}
