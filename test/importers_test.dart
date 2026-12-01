import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/domain.dart';

void main() {
  test('微信 Moect JSON 与 JSONL：识别 is_sender、分离引用正文、展开合并转发并拒绝群聊', () {
    final moectJson = {
      'metadata': {
        'application': 'Moect',
        'version': '1.3.3',
        'session': 'wxid_nanbao',
        'name': '楠宝',
      },
      'messages': [
        {
          'local_id': 1,
          'server_id': '80001',
          'create_time': 1762000000,
          'time_str': '2025-11-01 20:26:40',
          'sender': '楠宝',
          'sender_wxid': 'wxid_nanbao',
          'is_sender': false,
          'text': '我喜欢满天星和郁金香，不能吃乳制品哦',
          'kind': 'text',
        },
        {
          'local_id': 2,
          'server_id': '80002',
          'create_time': 1762000060,
          'sender': '我',
          'sender_wxid': 'wxid_me',
          'is_sender': true,
          'text': '记下来啦',
          'kind': 'text',
          'quote': {
            'server_id': '80001',
            'sender': '楠宝',
            'text': '我喜欢满天星和郁金香，不能吃乳制品哦',
          },
        },
        {
          'local_id': 3,
          'server_id': '80003',
          'create_time': 1762000120,
          'sender': '楠宝',
          'sender_wxid': 'wxid_nanbao',
          'is_sender': false,
          'text': '周末火锅店推荐',
          'kind': 'link',
          'extra': {
            'url': 'https://example.com/hotpot',
            'description': '麻酱碟超香的老北京铜锅',
          },
        },
        {
          'local_id': 4,
          'server_id': '80004',
          'create_time': 1762000180,
          'sender': '楠宝',
          'sender_wxid': 'wxid_nanbao',
          'is_sender': false,
          'text': '[聊天记录]',
          'kind': 'forward',
          'forward': {
            'title': '闺蜜的聊天记录',
            'messages': [
              {'sender': '钱佳怡', 'text': '下次一起买盲盒'},
            ],
          },
        },
      ],
      'count': 4,
    };

    final conv = parseExport(jsonEncode(moectJson)).single;
    expect(conv.platform, '微信');
    expect(conv.sourceFormat, 'Moect');
    expect(conv.suggestedMe, 'wxid_me');

    final resolved = conv.resolve(conv.suggestedMe!);
    expect(resolved, hasLength(4));
    expect(resolved[0]['speaker'], her);
    expect(resolved[1]['speaker'], me);
    expect(resolved[1]['reply'], resolved[0]['id']);
    // 引用块用于上下文展示，但发送给 AI 提炼的 authored 仅保留本人正文。
    expect(resolved[1]['text'], contains('[引用 楠宝:'));
    expect(resolved[1]['authored'], '记下来啦');
    expect(resolved[2]['share'], isTrue);
    expect(resolved[2]['url'], 'https://example.com/hotpot');
    expect(resolved[3]['text'], contains('【闺蜜的聊天记录】'));
    expect(resolved[3]['authored'], '');

    // 验证相同内容按 Moect JSONL 逐行导出解析结果完全一致（支持增量去重）。
    final jsonl = [
      jsonEncode({'metadata': moectJson['metadata']}),
      for (final m in moectJson['messages'] as List) jsonEncode(m),
    ].join('\n');
    final fromJsonl = parseExport(jsonl).single.resolve('wxid_me');
    expect(fromJsonl.map((m) => m['id']), resolved.map((m) => m['id']));

    // 拒绝 @chatroom 群聊导出。
    final groupJson = {
      ...moectJson,
      'metadata': {'application': 'Moect', 'session': '12345@chatroom'},
    };
    expect(() => parseExport(jsonEncode(groupJson)), throwsFormatException);
  });

  test('抖音 douyin-chat-export ChatLab v0.0.2 JSONL：剥离大图 Base64、识别 ownerId、关联分享与引用', () {
    final hugeBase64 = 'A' * 5000;
    final lines = [
      jsonEncode({
        '_type': 'header',
        'chatlab': {'version': '0.0.2', 'generator': 'douyin-chat-export'},
        'meta': {
          'name': '与楠宝的对话',
          'platform': 'douyin',
          'type': 'private',
          'ownerId': 'uid_me',
        },
      }),
      jsonEncode({
        '_type': 'member',
        'platformId': 'uid_me',
        'accountName': '林',
      }),
      jsonEncode({
        '_type': 'member',
        'platformId': 'uid_her',
        'accountName': '楠宝',
      }),
      jsonEncode({
        '_type': 'message',
        'sender': 'uid_her',
        'accountName': '楠宝',
        'timestamp': 1762100000,
        'type': 1,
        'content': 'data:image/webp;base64,$hugeBase64',
        'platformMessageId': 'dy_1',
      }),
      jsonEncode({
        '_type': 'message',
        'sender': 'uid_her',
        'accountName': '楠宝',
        'timestamp': 1762100060,
        'type': 24,
        'content': '[分享视频] 南通周末探店 | @美食家 | https://www.douyin.com/video/739001\n楠宝: 这家清蒸茄子看起来好好吃',
        'platformMessageId': 'dy_2',
      }),
      jsonEncode({
        '_type': 'message',
        'sender': 'uid_me',
        'accountName': '林',
        'timestamp': 1762100120,
        'type': 0,
        'content': '周六带你去吃！',
        'platformMessageId': 'dy_3',
        'replyTo': {'replyTo': 'srv_dy_2', 'replyToAuthor': '楠宝'},
        'replyToMessageId': 'srv_dy_2',
      }),
    ].join('\n');

    final conv = parseExport(lines).single;
    expect(conv.platform, '抖音');
    expect(conv.name, '楠宝');
    expect(conv.suggestedMe, 'uid_me');

    final msgs = conv.resolve('uid_me');
    expect(msgs, hasLength(3));
    expect(msgs[0]['text'], '[图片]');
    expect(msgs[1]['share'], isTrue);
    expect(msgs[1]['url'], 'https://www.douyin.com/video/739001');
    expect(msgs[1]['authored'], '这家清蒸茄子看起来好好吃');
    expect(msgs[2]['reply'], msgs[1]['id']);
  });

  test('小红书私信 JSON 数组与标准时间戳 TXT 文本均可准确解析', () {
    final xhsJson = jsonEncode([
      {
        'id': 'x1',
        'nickname': '楠宝',
        'isMe': false,
        'timestamp': '2026-10-05 14:20:00',
        'content': '我超喜欢哈利波特和柯南的盲盒谷子',
      },
      {
        'id': 'x2',
        'nickname': '我',
        'isMe': true,
        'timestamp': '2026-10-05 14:21:00',
        'content': '下次逛街一起去抽盲盒',
      },
    ]);
    final c1 = parseExport(xhsJson, fileName: '小红书_楠宝.json').single;
    expect(c1.platform, '小红书');
    expect(c1.suggestedMe, '我');
    expect(c1.resolve('我').first['speaker'], her);

    const xhsTxt = '''
小红书私信记录
[2026-10-06 21:00:00] 楠宝
我有 3D 眩晕打不了电脑游戏
平时只玩和平精英手游

[2026-10-06 21:01:30] 我: 收到，那我们手游双排
''';
    final c2 = parseExport(xhsTxt, fileName: 'xhs_chat.txt').single;
    expect(c2.platform, '小红书');
    final rows = c2.resolve('我');
    expect(rows, hasLength(2));
    expect(rows.first['text'], contains('和平精英手游'));
    expect(rows.last['speaker'], me);
  });

  test('本地噪音预筛与 90 分钟时间窗分幕：跳过纯寒暄幕，保留带语音转写与连贯对话', () {
    final raw = <Doc>[
      // 第 1 幕：纯表情与图片噪音（应整幕跳过不消耗 Token）。
      manualMessage('微信', her, '[表情]', time: '2026-11-01T08:00:00Z'),
      manualMessage('微信', me, '[图片]', time: '2026-11-01T08:01:00Z'),
      manualMessage('微信', her, '哈哈哈', time: '2026-11-01T08:02:00Z'),
      // 间隔 3 小时后第 2 幕：包含实质信息与短回应。
      manualMessage('微信', her, '[语音 6秒] 我乳糖不耐受，不能喝牛奶', time: '2026-11-01T12:00:00Z'),
      manualMessage('微信', me, '好的', time: '2026-11-01T12:01:00Z'),
      manualMessage('微信', her, '奶茶我一般点果茶', time: '2026-11-01T12:03:00Z'),
      // 间隔 2 小时后第 3 幕：另一段独立对话。
      manualMessage('微信', her, '千万别拿开玩笑当借口糊弄我', time: '2026-11-01T15:00:00Z'),
    ];
    expect(isNoiseForExtraction(raw[0]), isTrue);
    expect(isNoiseForExtraction(raw[2]), isTrue);
    expect(isNoiseForExtraction(raw[3]), isFalse);

    final scenes = buildSceneWindows(raw);
    expect(scenes, hasLength(2));
    expect(scenes[0].map((m) => m['text']), [
      '[语音 6秒] 我乳糖不耐受，不能喝牛奶',
      '好的',
      '奶茶我一般点果茶',
    ]);
    expect(scenes[1].single['text'], '千万别拿开玩笑当借口糊弄我');
  });
}
