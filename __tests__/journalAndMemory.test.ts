import { JournalEngine } from '@/data/journalStore';
import { createMemoryStorageBackend } from '@/data/storageBackend';
import { createManualMessage } from '@/domain/importers';
import { renderProfileMarkdown } from '@/domain/markdown';

describe('手帐活文档 CRUD、主体归属门禁、待确认冲突裁决与 4 级安全清理', () => {
  let engine: JournalEngine;
  let who: string;

  beforeEach(async () => {
    engine = await JournalEngine.open(createMemoryStorageBackend());
    const p = await engine.addPerson('小禾', '多给她笃定的安全感，先接住情绪再沟通。');
    who = p.id;
  });

  test('活文档 CRUD、Checklist 勾选切换与《女朋友.md》标准 Markdown 导出', async () => {
    await engine.upsertMemory(who, {
      section: 'profile',
      slot: '姓名',
      summary: '林小禾',
    });
    await engine.upsertMemory(who, {
      section: 'likes',
      slot: '花',
      summary: '满天星和玫瑰，郁金香',
    });
    await engine.upsertMemory(who, {
      section: 'dislikes',
      slot: '食物',
      summary: '鱼、香菜、姜、羊肉、苦瓜',
    });
    await engine.upsertMemory(who, {
      section: 'taboos',
      slot: '骗人',
      summary: '无论任何事都不能骗她',
    });
    const todo1 = await engine.upsertMemory(who, {
      section: 'todos',
      slot: '表情习惯',
      summary: '发文字时最后不要加emoji表情，显的老气',
      done: true,
    });
    const todo2 = await engine.upsertMemory(who, {
      section: 'todos',
      slot: '沟通思考',
      summary: '说话多思考思考，不要主观臆断',
      done: false,
    });
    await engine.upsertMemory(who, {
      section: 'guide',
      slot: '哄女朋友流程',
      summary: '先去承认错误，回顾错误原因，保证后续不再犯',
    });

    await engine.toggleChecklist(who, todo2.id);
    expect(engine.getMemory(who, todo2.id)?.done).toBe(true);
    await engine.toggleChecklist(who, todo2.id);
    expect(engine.getMemory(who, todo2.id)?.done).toBe(false);
    expect(engine.getMemory(who, todo1.id)?.done).toBe(true);

    const md = renderProfileMarkdown(
      engine.getPerson(who)!,
      engine.getMemories(who),
    );
    expect(md).toContain('# 小禾');
    expect(md).toContain('## 个人简介：\n姓名：林小禾');
    expect(md).toContain('| 花 | 满天星和玫瑰，郁金香 |');
    expect(md).toContain('| 骗人 | 无论任何事都不能骗她 |');
    expect(md).toContain('- [x] 发文字时最后不要加emoji表情，显的老气');
    expect(md).toContain('- [ ] 说话多思考思考，不要主观臆断');
    expect(md).toContain('# 多给她笃定的安全感，先接住情绪再沟通。');
  });

  test('一般身体感受（累/困）只留在原话中，明确症状与经期独立入档', async () => {
    for (const [idx, text] of ['好累', '今天也很累', '好困'].entries()) {
      const m = createManualMessage('微信', '她', text, {
        time: `2026-11-0${idx + 1}T08:00:00Z`,
      });
      await engine.importMessages(who, [m]);
      await engine.archiveExtractedBatch(who, [m], [
        {
          source: m.id,
          quote: text,
          section: 'profile',
          slot: '状态',
          summary: text,
          kind: 'feeling',
          clear: true,
        },
      ]);
    }
    expect(engine.getOrderedMessages(who)).toHaveLength(3);
    expect(engine.getMemories(who)).toHaveLength(0);

    const mixed = createManualMessage('微信', '她', '今天很累，还发烧了', {
      time: '2026-11-04T08:00:00Z',
    });
    await engine.importMessages(who, [mixed]);
    await engine.archiveExtractedBatch(who, [mixed], [
      {
        source: mixed.id,
        quote: '很累',
        section: 'profile',
        slot: '精力',
        summary: '很累',
        kind: 'feeling',
        clear: true,
      },
      {
        source: mixed.id,
        quote: '发烧',
        section: 'health',
        slot: '发烧',
        summary: '发烧',
        kind: 'symptom',
        clear: true,
      },
    ]);
    const saved = engine.getMemories(who);
    expect(saved).toHaveLength(1);
    expect(saved[0].summary).toBe('发烧');
    expect(saved[0].section).toBe('health');
  });

  test('跨喜好与忌口同事项前后矛盾准确进入待确认，采用后旧记录转为 past，且同槽位并列喜好支持 append 合并', async () => {
    const a = createManualMessage('微信', '她', '我不吃香菜', {
      time: '2026-11-01T08:00:00Z',
    });
    const b = createManualMessage('微信', '她', '香菜我也不吃', {
      time: '2026-11-03T08:00:00Z',
    });
    await engine.importMessages(who, [b, a]);
    for (const m of [b, a]) {
      await engine.archiveExtractedBatch(who, [m], [
        {
          source: m.id,
          quote: m.text,
          section: 'dislikes',
          slot: '香菜',
          summary: '不吃香菜',
          meaning: m.text,
          clear: true,
        },
      ]);
    }
    const first = engine.getMemories(who)[0];
    expect(first.section).toBe('dislikes');
    expect(first.sources).toEqual([b.id]);

    const changed = createManualMessage('微信', '她', '我现在吃香菜了', {
      time: '2026-11-08T08:00:00Z',
    });
    await engine.importMessages(who, [changed]);
    await engine.archiveExtractedBatch(who, [changed], [
      {
        source: changed.id,
        quote: changed.text,
        section: 'likes',
        slot: '香菜',
        summary: '吃香菜',
        clear: true,
      },
    ]);

    const pending = engine
      .getMemories(who)
      .find((f) => f.status === 'pending')!;
    expect(pending).toBeDefined();
    expect(engine.findConflictingSavedMemory(who, pending)?.id).toBe(first.id);

    await engine.reviewMemories(who, [pending.id], 'saved');
    expect(engine.getMemories(who).map((f) => f.status)).toEqual([
      'past',
      'saved',
    ]);

    // 测试并列喜好合并追加 append
    const f1 = createManualMessage('微信', '她', '我喜欢满天星和玫瑰', {
      time: '2026-11-10T08:00:00Z',
    });
    const f2 = createManualMessage('微信', '她', '郁金香我也超喜欢', {
      time: '2026-11-12T08:00:00Z',
    });
    await engine.importMessages(who, [f1, f2]);
    await engine.upsertMemory(who, {
      section: 'likes',
      slot: '花',
      summary: '满天星和玫瑰',
      sources: [f1.id],
    });
    await engine.archiveExtractedBatch(who, [f2], [
      {
        source: f2.id,
        quote: '郁金香',
        section: 'likes',
        slot: '花',
        summary: '郁金香',
        mergeMode: 'append',
        clear: true,
      },
    ]);
    const flowerPending = engine
      .getMemories(who)
      .find((x) => x.status === 'pending' && x.slot === '花')!;
    await engine.reviewMemories(who, [flowerPending.id], 'append');

    const activeFlower = engine
      .getMemories(who)
      .find((x) => x.status === 'saved' && x.slot === '花')!;
    expect(activeFlower.summary).toBe('满天星和玫瑰，郁金香');
    expect(activeFlower.sources).toEqual(expect.arrayContaining([f1.id, f2.id]));
  });

  test('主体归属硬门禁：男方自述 100% 拦截，复述她的事进待确认，男方改进承诺正常入 todos', async () => {
    const mySelfTalk = createManualMessage(
      '微信',
      '我',
      '我是江苏人，大学读软件工程，平时不吃香菜',
      { time: '2026-11-10T08:00:00Z' },
    );
    const myNoteAboutHer = createManualMessage(
      '微信',
      '我',
      '记下来啦，你穿37码的鞋',
      { time: '2026-11-10T08:05:00Z' },
    );
    const myPromise = createManualMessage(
      '微信',
      '我',
      '以后发文字最后不加老气emoji了',
      { time: '2026-11-10T08:10:00Z' },
    );
    const herSelfTalk = createManualMessage('微信', '她', '我是苏州人，天秤座', {
      time: '2026-11-10T08:15:00Z',
    });

    await engine.importMessages(who, [
      mySelfTalk,
      myNoteAboutHer,
      myPromise,
      herSelfTalk,
    ]);

    const rejected = await engine.archiveExtractedBatch(who, [mySelfTalk], [
      {
        source: mySelfTalk.id,
        section: 'profile',
        slot: '老家',
        summary: '江苏人',
        about: 'me',
        clear: true,
      },
      {
        source: mySelfTalk.id,
        section: 'dislikes',
        slot: '食物',
        summary: '不吃香菜',
        clear: true,
      },
    ]);
    expect(rejected).toEqual({ saved: 0, pending: 0 });

    const noteRes = await engine.archiveExtractedBatch(who, [myNoteAboutHer], [
      {
        source: myNoteAboutHer.id,
        section: 'profile',
        slot: '穿戴尺码',
        summary: '穿37码的鞋',
        about: 'her',
        clear: true,
      },
    ]);
    expect(noteRes).toEqual({ saved: 0, pending: 1 });

    const validRes = await engine.archiveExtractedBatch(
      who,
      [myPromise, herSelfTalk],
      [
        {
          source: myPromise.id,
          section: 'todos',
          slot: '沟通习惯',
          summary: '发文字最后不加老气emoji',
          about: 'us',
          clear: true,
        },
        {
          source: herSelfTalk.id,
          section: 'profile',
          slot: '老家与星座',
          summary: '苏州人，天秤座',
          about: 'her',
          clear: true,
        },
      ],
    );
    expect(validRes.saved).toBe(2);
  });

  test('单人唯一约束与设置中心 4 级安全数据清理完整闭环', async () => {
    // 验证单人唯一硬门禁：再次调用 addPerson 绝不新增第二个人物，而是原地更新唯一档案称呼
    const updatedSole = await engine.addPerson('晚晚');
    expect(engine.getPeople()).toHaveLength(1);
    expect(updatedSole.id).toBe(who);
    expect(engine.getPerson(who)?.name).toBe('晚晚');

    const m1 = createManualMessage('微信', '她', '我喝三分糖', {
      time: '2026-11-01T08:00:00Z',
    });
    const m2 = createManualMessage('微信', '她', '最近改喝无糖了', {
      time: '2026-11-02T08:00:00Z',
    });
    await engine.importMessages(who, [m1, m2]);
    await engine.upsertMemory(who, {
      section: 'taboos',
      slot: '手写红线',
      summary: '绝不冷暴力',
    });
    await engine.archiveExtractedBatch(who, [m1], [
      {
        source: m1.id,
        section: 'likes',
        slot: '奶茶甜度',
        summary: '三分糖',
        clear: true,
      },
    ]);
    await engine.archiveExtractedBatch(who, [m2], [
      {
        source: m2.id,
        section: 'likes',
        slot: '奶茶甜度',
        summary: '无糖',
        clear: true,
      },
    ]);

    expect(await engine.clearPendingMemories(who)).toBe(1);
    expect(engine.getMemories(who).filter((f) => f.status === 'pending')).toHaveLength(0);

    expect(await engine.clearExtractedMemories(who, true)).toBe(1);
    expect(engine.getMemories(who)[0].summary).toBe('绝不冷暴力');
    expect(engine.getUnorganizedMessages(who)).toHaveLength(2);

    await engine.archiveExtractedBatch(who, [m1], [
      {
        source: m1.id,
        section: 'likes',
        slot: '奶茶甜度',
        summary: '三分糖',
        clear: true,
      },
    ]);
    expect(await engine.clearChatHistory(who)).toBe(2);
    expect(engine.getOrderedMessages(who)).toHaveLength(0);
    expect(engine.getMemories(who).map((f) => f.summary)).toEqual(
      expect.arrayContaining(['绝不冷暴力', '三分糖']),
    );

    await engine.clearAllLocalData();
    expect(engine.getPeople()).toHaveLength(0);
    expect(engine.currentPersonId).toBe('');
    expect(engine.getPersonas()).toHaveLength(3);
  });
});
