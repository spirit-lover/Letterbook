import {
  composeDateSummary,
  getZodiacSign,
  parseSelectableDate,
  splitDateAndNote,
} from '@/domain/dateSelection';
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

  test('AI 显式操作指令执行：空结果直接标记已整理，save/update/append/pending 严格按指令落盘', async () => {
    const feelingMsg = createManualMessage('微信', '她', '今天好累好困', {
      time: '2026-11-01T08:00:00Z',
    });
    const feverMsg = createManualMessage('微信', '她', '今天很累，还发烧了', {
      time: '2026-11-04T08:00:00Z',
    });
    await engine.importMessages(who, [feelingMsg, feverMsg]);

    // AI 判断日常疲惫不值得入档，返回空列表，但消息水位仍正常推进。
    await engine.archiveExtractedBatch(who, [feelingMsg], []);
    expect(engine.getMemories(who)).toHaveLength(0);
    expect(engine.getUnorganizedMessages(who).map((m) => m.id)).toEqual([
      feverMsg.id,
    ]);

    await engine.archiveExtractedBatch(who, [feverMsg], [
      {
        source: feverMsg.id,
        action: 'save',
        section: 'health',
        slot: '发烧',
        summary: '发烧',
        about: 'her',
        kind: 'symptom',
      },
    ]);
    const saved = engine.getMemories(who);
    expect(saved).toHaveLength(1);
    expect(saved[0].summary).toBe('发烧');
    expect(saved[0].section).toBe('health');
  });

  test('AI 冲突待确认与锁定条目的并列追加保护闭环', async () => {
    const a = createManualMessage('微信', '她', '我不吃香菜', {
      time: '2026-11-01T08:00:00Z',
    });
    const changed = createManualMessage('微信', '她', '我现在吃香菜了', {
      time: '2026-11-08T08:00:00Z',
    });
    await engine.importMessages(who, [a, changed]);
    await engine.archiveExtractedBatch(who, [a], [
      {
        source: a.id,
        action: 'save',
        section: 'dislikes',
        slot: '香菜',
        summary: '不吃香菜',
        about: 'her',
      },
    ]);
    const first = engine.getMemories(who)[0];
    expect(first.section).toBe('dislikes');

    // AI 识别与已有记录冲突，直接输出 pending + targetId + suggestedAction='replace'。
    await engine.archiveExtractedBatch(who, [changed], [
      {
        source: changed.id,
        action: 'pending',
        targetId: first.id,
        suggestedAction: 'replace',
        section: 'likes',
        slot: '香菜',
        summary: '吃香菜',
        about: 'her',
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

    // 测试人工锁定条目不被 AI append 静默覆写，自动转 pending 后由人工点合并追加。
    const f1 = createManualMessage('微信', '她', '我喜欢满天星和玫瑰', {
      time: '2026-11-10T08:00:00Z',
    });
    const f2 = createManualMessage('微信', '她', '郁金香我也超喜欢', {
      time: '2026-11-12T08:00:00Z',
    });
    await engine.importMessages(who, [f1, f2]);
    const lockedFlower = await engine.upsertMemory(who, {
      section: 'likes',
      slot: '花',
      summary: '满天星和玫瑰',
      sources: [f1.id],
    });
    await engine.archiveExtractedBatch(who, [f2], [
      {
        source: f2.id,
        action: 'append',
        targetId: lockedFlower.id,
        suggestedAction: 'append',
        section: 'likes',
        slot: '花',
        summary: '郁金香',
        about: 'her',
      },
    ]);
    const flowerPending = engine
      .getMemories(who)
      .find((x) => x.status === 'pending' && x.slot === '花')!;
    expect(flowerPending.targetId).toBe(lockedFlower.id);
    await engine.reviewMemories(who, [flowerPending.id], 'append');

    const activeFlower = engine
      .getMemories(who)
      .find((x) => x.status === 'saved' && x.slot === '花')!;
    expect(activeFlower.summary).toBe('满天星和玫瑰，郁金香');
    expect(activeFlower.sources).toEqual(expect.arrayContaining([f1.id, f2.id]));
  });

  test('AI 决策待确认与直接入档：男方复述进 pending，承诺与她自述直接入档', async () => {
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

    await engine.importMessages(who, [myNoteAboutHer, myPromise, herSelfTalk]);

    const noteRes = await engine.archiveExtractedBatch(who, [myNoteAboutHer], [
      {
        source: myNoteAboutHer.id,
        action: 'pending',
        section: 'profile',
        slot: '穿戴尺码',
        summary: '穿37码的鞋',
        about: 'her',
      },
    ]);
    expect(noteRes).toEqual({ saved: 0, pending: 1 });

    const validRes = await engine.archiveExtractedBatch(
      who,
      [myPromise, herSelfTalk],
      [
        {
          source: myPromise.id,
          action: 'save',
          section: 'todos',
          slot: '沟通习惯',
          summary: '发文字最后不加老气emoji',
          about: 'us',
        },
        {
          source: herSelfTalk.id,
          action: 'save',
          section: 'profile',
          slot: '老家与星座',
          summary: '苏州人，天秤座',
          about: 'her',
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
        action: 'save',
        section: 'likes',
        slot: '奶茶甜度',
        summary: '三分糖',
      },
    ]);
    const savedTea = engine
      .getMemories(who)
      .find((f) => f.slot === '奶茶甜度')!;
    await engine.archiveExtractedBatch(who, [m2], [
      {
        source: m2.id,
        action: 'pending',
        targetId: savedTea.id,
        suggestedAction: 'replace',
        section: 'likes',
        slot: '奶茶甜度',
        summary: '无糖',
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
        action: 'save',
        section: 'likes',
        slot: '奶茶甜度',
        summary: '三分糖',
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

  test('更新档案内容后原话溯源同步指向最新记录，手动改写解绑旧原话且防止复活', async () => {
    const oldMsg = createManualMessage('微信', '她', '我今天来姨妈了有点不舒服', {
      time: '2026-11-01T08:00:00Z',
    });
    const newMsg = createManualMessage('微信', '她', '姨妈第三天好很多了', {
      time: '2026-11-03T08:00:00Z',
    });
    await engine.importMessages(who, [oldMsg, newMsg]);

    // 1. 健康事件由 AI 指定 update + targetId 后，sources 应指向最新原话并保留 eventSources 全历程
    await engine.archiveExtractedBatch(who, [oldMsg], [
      {
        source: oldMsg.id,
        action: 'save',
        section: 'health',
        slot: '经期',
        summary: '第一天有点不舒服',
        kind: 'period',
        startedOn: '2026-11-01',
      },
    ]);
    const initialHealth = engine
      .getMemories(who)
      .find((m) => m.section === 'health')!;
    await engine.archiveExtractedBatch(who, [newMsg], [
      {
        source: newMsg.id,
        action: 'update',
        targetId: initialHealth.id,
        section: 'health',
        slot: '经期',
        summary: '第三天好很多了',
        kind: 'period',
        startedOn: '2026-11-01',
      },
    ]);
    const healthMem = engine.getMemories(who).find((m) => m.section === 'health')!;
    expect(healthMem.summary).toBe('第三天好很多了');
    expect(healthMem.sources).toEqual([newMsg.id]);
    expect(healthMem.eventSources).toEqual(
      expect.arrayContaining([oldMsg.id, newMsg.id]),
    );

    // 2. 手动编辑修改条目内容后，旧原话解绑并记入 reviewedSources 防止重新提炼复活
    const teaMsg = createManualMessage('微信', '她', '我喜欢喝三分糖桂花乌龙', {
      time: '2026-11-05T08:00:00Z',
    });
    await engine.importMessages(who, [teaMsg]);
    await engine.archiveExtractedBatch(who, [teaMsg], [
      {
        source: teaMsg.id,
        action: 'save',
        section: 'likes',
        slot: '奶茶',
        summary: '三分糖桂花乌龙',
      },
    ]);
    const teaMem = engine.getMemories(who).find((m) => m.slot === '奶茶')!;
    expect(teaMem.sources).toEqual([teaMsg.id]);

    const edited = await engine.upsertMemory(who, {
      id: teaMem.id,
      section: 'likes',
      slot: '奶茶',
      summary: '改喝无糖生椰拿铁',
    });
    expect(edited.sources).toEqual([]);
    expect(edited.reviewedSources).toContain(teaMsg.id);
    expect(edited.manual).toBe(true);

    // 重新用旧消息提炼时不会复活旧记录
    const replay = await engine.archiveExtractedBatch(who, [teaMsg], [
      {
        source: teaMsg.id,
        action: 'save',
        section: 'likes',
        slot: '奶茶',
        summary: '三分糖桂花乌龙',
      },
    ]);
    expect(replay).toEqual({ saved: 0, pending: 0 });
  });

  test('日期选择器解析、组合与星座推算准确无误', () => {
    expect(parseSelectableDate('2026-11-28')).toMatchObject({
      year: 2026,
      month: 11,
      day: 28,
      mode: 'full',
      matched: true,
    });
    expect(parseSelectableDate('8月16日')).toMatchObject({
      month: 8,
      day: 16,
      mode: 'month-day',
      matched: true,
    });
    expect(splitDateAndNote('2026-08-16 · 一起去海边')).toEqual({
      dateValue: '2026-08-16',
      note: '一起去海边',
    });
    expect(splitDateAndNote('8月16日 · 狮子座')).toEqual({
      dateValue: '8月16日',
      note: '狮子座',
    });
    expect(composeDateSummary('2026-08-16', '纪念日')).toBe('2026-08-16 · 纪念日');
    expect(composeDateSummary('2026-08-16', '')).toBe('2026-08-16');
    expect(getZodiacSign(8, 16)).toBe('狮子座');
    expect(getZodiacSign(1, 10)).toBe('摩羯座');
  });
});
