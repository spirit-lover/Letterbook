import { createHash } from 'crypto';
import {
  buildSceneWindows,
  createManualMessage,
  isNoiseForExtraction,
  parseExportFile,
  resolveConversationMessages,
} from '@/domain/importers';
import { sha256Hex } from '@/domain/utils';
import { JournalEngine } from '@/data/journalStore';
import { createMemoryStorageBackend } from '@/data/storageBackend';

describe('多平台历史聊天导入与 90 分钟时间窗分幕引擎', () => {
  test('同步纯 TypeScript sha256Hex 与 Node crypto 标准输出完全一致', () => {
    for (const sample of ['', 'letterbook', '我喜欢喝桂花乌龙三分糖！🌸', 'a'.repeat(300)]) {
      const expected = createHash('sha256').update(sample, 'utf8').digest('hex');
      expect(sha256Hex(sample)).toBe(expected);
    }
  });

  test('微信 Moect JSON 与 JSONL：识别 is_sender、分离引用正文、展开合并转发并拒绝群聊', () => {
    const moectObj = {
      metadata: {
        application: 'Moect',
        version: '1.3.3',
        session: 'wxid_nanbao',
        name: '楠宝',
      },
      messages: [
        {
          local_id: 1,
          server_id: '80001',
          create_time: 1762000000,
          time_str: '2025-11-01 20:26:40',
          sender: '楠宝',
          sender_wxid: 'wxid_nanbao',
          is_sender: false,
          text: '我喜欢满天星和郁金香，不能吃乳制品哦',
          kind: 'text',
        },
        {
          local_id: 2,
          server_id: '80002',
          create_time: 1762000060,
          sender: '我',
          sender_wxid: 'wxid_me',
          is_sender: true,
          text: '记下来啦',
          kind: 'text',
          quote: {
            server_id: '80001',
            sender: '楠宝',
            text: '我喜欢满天星和郁金香，不能吃乳制品哦',
          },
        },
        {
          local_id: 3,
          server_id: '80003',
          create_time: 1762000120,
          sender: '楠宝',
          sender_wxid: 'wxid_nanbao',
          is_sender: false,
          text: '周末火锅店推荐',
          kind: 'link',
          extra: {
            url: 'https://example.com/hotpot',
            description: '麻酱碟超香的老北京铜锅',
          },
        },
        {
          local_id: 4,
          server_id: '80004',
          create_time: 1762000180,
          sender: '楠宝',
          sender_wxid: 'wxid_nanbao',
          is_sender: false,
          text: '[聊天记录]',
          kind: 'forward',
          forward: {
            title: '闺蜜的聊天记录',
            messages: [{ sender: '钱佳怡', text: '下次一起买盲盒' }],
          },
        },
      ],
    };

    const conv = parseExportFile(JSON.stringify(moectObj))[0];
    expect(conv.platform).toBe('微信');
    expect(conv.sourceFormat).toBe('Moect');
    expect(conv.suggestedMe).toBe('wxid_me');

    const resolved = resolveConversationMessages(conv, conv.suggestedMe!);
    expect(resolved).toHaveLength(4);
    expect(resolved[0].speaker).toBe('她');
    expect(resolved[1].speaker).toBe('我');
    expect(resolved[1].replyToId).toBe(resolved[0].id);
    expect(resolved[1].text).toContain('[引用 楠宝:');
    expect(resolved[1].authored).toBe('记下来啦');
    expect(resolved[2].isShare).toBe(true);
    expect(resolved[2].url).toBe('https://example.com/hotpot');
    expect(resolved[3].text).toContain('【闺蜜的聊天记录】');
    expect(resolved[3].authored).toBe('');

    const jsonl = [
      JSON.stringify({ metadata: moectObj.metadata }),
      ...moectObj.messages.map((m) => JSON.stringify(m)),
    ].join('\n');
    const fromJsonl = resolveConversationMessages(
      parseExportFile(jsonl)[0],
      'wxid_me',
    );
    expect(fromJsonl.map((m) => m.id)).toEqual(resolved.map((m) => m.id));

    const groupJson = {
      ...moectObj,
      metadata: { application: 'Moect', session: '12345@chatroom' },
    };
    expect(() => parseExportFile(JSON.stringify(groupJson))).toThrow(
      /群聊/,
    );
  });

  test('微信 WeFlow 64 位超长整型数字消息 ID 保持字符串精确无损，抖音 DouyinDataReview 过滤群聊', () => {
    // 注意：raw JSON 中的 9223372036854775806 为裸数字（未加引号），普通 JSON.parse 会因双精度精度丢失变成 ...808！
    const weflowRaw = `{
      "session": {"accountId": "friend", "displayName": "禾", "type": "私聊"},
      "messages": [
        {
          "localId": 1,
          "platformMessageId": 9223372036854775806,
          "createTime": 1732000000,
          "content": "露营",
          "appMsgKind": "link",
          "linkTitle": "山间营地",
          "linkUrl": "https://example.org/camp",
          "isSend": 0,
          "senderUsername": "friend",
          "senderDisplayName": "禾"
        },
        {
          "localId": 2,
          "replyToMessageId": 9223372036854775806,
          "createTime": 1732000001,
          "content": "周五我订。",
          "isSend": 1,
          "senderUsername": "self",
          "senderDisplayName": "本人"
        }
      ]
    }`;

    const c = parseExportFile(weflowRaw)[0];
    const msgs = resolveConversationMessages(c, c.suggestedMe!);
    expect(msgs[0].id).toContain('9223372036854775806');
    expect(msgs[1].replyToId).toBe(msgs[0].id);

    const douyinReview = {
      chatConversations: [
        { id: 'c1', kind: 'friend', name: '禾' },
        { id: 'g1', kind: 'group', name: '粉丝群' },
      ],
      chatMessages: [
        {
          id: '90071992547409931',
          senderId: '01',
          senderName: '禾',
          conversationId: 'c1',
          sentAt: '2026-10-01T08:00:00Z',
          text: '山间营地',
          type: 'share',
          share: { title: '山间营地', url: 'https://example.org/c' },
        },
        {
          id: 'm_group',
          senderId: '03',
          conversationId: 'g1',
          text: '群消息不导入',
          type: 'text',
        },
      ],
    };
    const parsedDy = parseExportFile(JSON.stringify(douyinReview));
    expect(parsedDy).toHaveLength(1);
    expect(parsedDy[0].name).toBe('禾');
  });

  test('抖音 ChatLab v0.0.2 JSONL：剥离超长 Base64 图片、识别 ownerId 与 srv_ 引用映射', () => {
    const hugeBase64 = 'A'.repeat(5000);
    const lines = [
      JSON.stringify({
        _type: 'header',
        chatlab: { version: '0.0.2', generator: 'douyin-chat-export' },
        meta: {
          name: '与楠宝的对话',
          platform: 'douyin',
          type: 'private',
          ownerId: 'uid_me',
        },
      }),
      JSON.stringify({
        _type: 'member',
        platformId: 'uid_her',
        accountName: '楠宝',
      }),
      JSON.stringify({
        _type: 'message',
        sender: 'uid_her',
        timestamp: 1762100000,
        type: 1,
        content: `data:image/webp;base64,${hugeBase64}`,
        platformMessageId: 'dy_1',
      }),
      JSON.stringify({
        _type: 'message',
        sender: 'uid_her',
        timestamp: 1762100060,
        type: 24,
        content:
          '[分享视频] 南通周末探店 | @美食家 | https://www.douyin.com/video/739001\n楠宝: 这家清蒸茄子看起来好好吃',
        platformMessageId: 'dy_2',
      }),
      JSON.stringify({
        _type: 'message',
        sender: 'uid_me',
        timestamp: 1762100120,
        type: 0,
        content: '周六带你去吃！',
        platformMessageId: 'dy_3',
        replyToMessageId: 'srv_dy_2',
      }),
    ].join('\n');

    const conv = parseExportFile(lines)[0];
    expect(conv.platform).toBe('抖音');
    expect(conv.name).toBe('楠宝');
    const msgs = resolveConversationMessages(conv, 'uid_me');
    expect(msgs).toHaveLength(3);
    expect(msgs[0].text).toBe('[图片]');
    expect(msgs[1].isShare).toBe(true);
    expect(msgs[1].authored).toBe('这家清蒸茄子看起来好好吃');
    expect(msgs[2].replyToId).toBe(msgs[1].id);
  });

  test('小红书 JSON 数组与标准时间戳 TXT 文本解析', () => {
    const xhsJson = JSON.stringify([
      {
        id: 'x1',
        nickname: '楠宝',
        isMe: false,
        timestamp: '2026-10-05 14:20:00',
        content: '我超喜欢哈利波特和柯南的盲盒谷子',
      },
      {
        id: 'x2',
        nickname: '我',
        isMe: true,
        timestamp: '2026-10-05 14:21:00',
        content: '下次逛街一起去抽盲盒',
      },
    ]);
    const c1 = parseExportFile(xhsJson, { fileName: '小红书_楠宝.json' })[0];
    expect(c1.platform).toBe('小红书');
    expect(resolveConversationMessages(c1, '我')[0].speaker).toBe('她');

    const xhsTxt = [
      '小红书私信记录',
      '[2026-10-06 21:00:00] 楠宝',
      '我有 3D 眩晕打不了电脑游戏',
      '平时只玩和平精英手游',
      '',
      '[2026-10-06 21:01:30] 我: 收到，那我们手游双排',
    ].join('\n');
    const c2 = parseExportFile(xhsTxt, { fileName: 'xhs_chat.txt' })[0];
    const rows = resolveConversationMessages(c2, '我');
    expect(rows).toHaveLength(2);
    expect(rows[0].text).toContain('和平精英手游');
    expect(rows[1].speaker).toBe('我');
  });

  test('本地噪音预筛与 90 分钟时间窗分幕：跳过纯表情寒暄幕，且不包含睡了/没睡定制拦截', () => {
    const raw = [
      createManualMessage('微信', '她', '[表情]', { time: '2026-11-01T08:00:00Z' }),
      createManualMessage('微信', '我', '[图片]', { time: '2026-11-01T08:01:00Z' }),
      createManualMessage('微信', '她', '哈哈哈', { time: '2026-11-01T08:02:00Z' }),
      createManualMessage('微信', '她', '[语音 6秒] 我乳糖不耐受，不能喝牛奶', {
        time: '2026-11-01T12:00:00Z',
      }),
      createManualMessage('微信', '我', '好的', { time: '2026-11-01T12:01:00Z' }),
      createManualMessage('微信', '她', '我睡了', { time: '2026-12-01T15:00:00Z' }),
      createManualMessage('微信', '她', '我没睡', { time: '2026-12-02T15:00:00Z' }),
    ];

    expect(isNoiseForExtraction(raw[0])).toBe(true);
    expect(isNoiseForExtraction(raw[2])).toBe(true);
    expect(isNoiseForExtraction(raw[3])).toBe(false);
    // 验证已移除“睡了/没睡”瞬时动态拦截逻辑
    expect(isNoiseForExtraction(raw[5])).toBe(false);
    expect(isNoiseForExtraction(raw[6])).toBe(false);

    const scenes = buildSceneWindows(raw);
    expect(scenes).toHaveLength(3);
    expect(scenes[0].map((m) => m.text)).toEqual([
      '[语音 6秒] 我乳糖不耐受，不能喝牛奶',
      '好的',
    ]);
  });

  test('4000 条大批量聊天导入、幂等去重与 90 分钟分幕在秒级内完成', async () => {
    const total = 4000;
    const raw = {
      metadata: {
        application: 'Moect',
        session: 'wx-friend-4k',
        name: '楠宝',
      },
      messages: Array.from({ length: total }, (_, i) => ({
        server_id: `90000${String(i).padStart(5, '0')}`,
        sender_wxid: i % 2 === 0 ? 'wx-friend-4k' : 'wx-self',
        sender: i % 2 === 0 ? '楠宝' : '我',
        is_sender: i % 2 === 1,
        text: i === 1999 ? '我喜欢喝桂花乌龙三分糖' : `日常对话记录第 ${i} 条`,
        create_time: 1760000000 + i * 60,
        kind: 'text',
      })),
    };

    const t0 = Date.now();
    const conv = parseExportFile(JSON.stringify(raw))[0];
    const resolved = resolveConversationMessages(conv, 'wx-self');
    const engine = await JournalEngine.open(createMemoryStorageBackend());
    const person = await engine.addPerson('楠宝');

    expect(await engine.importMessages(person.id, resolved)).toBe(total);
    expect(await engine.importMessages(person.id, resolved)).toBe(0);

    const scenes = buildSceneWindows(engine.getUnorganizedMessages(person.id));
    expect(scenes.length).toBeLessThanOrEqual(85);
    expect(Date.now() - t0).toBeLessThan(3500);
  });
});
