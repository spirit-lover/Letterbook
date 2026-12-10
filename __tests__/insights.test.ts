import {
  computeCompanionSummary,
  computeCycleCare,
  computeLoveReport,
  pickMemoryEcho,
} from '@/domain/insights';
import { createManualMessage } from '@/domain/importers';
import { MemoryEntry } from '@/domain/types';

function makeMemory(
  overrides: Partial<MemoryEntry> &
    Pick<MemoryEntry, 'id' | 'section' | 'slot' | 'summary'>,
): MemoryEntry {
  return {
    speaker: '她',
    about: 'her',
    item: overrides.slot,
    meaning: overrides.summary,
    kind: 'fact',
    status: 'saved',
    sources: [],
    direct: true,
    locked: false,
    ...overrides,
  };
}

describe('手帐洞察计算（陪伴倒计时、经期关怀、那年今日拾句与恋爱小报）', () => {
  test('陪伴天数与生日/纪念日跨年倒计时准确计算', () => {
    const now = new Date(2026, 11, 10, 12, 0, 0); // 2026-12-10
    const memories: MemoryEntry[] = [
      makeMemory({
        id: 'd1',
        section: 'dates',
        slot: '在一起纪念日',
        summary: '2025-12-10 · 正式在一起',
      }),
      makeMemory({
        id: 'd2',
        section: 'dates',
        slot: '她的生日',
        summary: '12月15日',
      }),
      makeMemory({
        id: 'd3',
        section: 'profile',
        slot: '生日与星座',
        summary: '1999年1月10日 · 摩羯座',
      }),
    ];

    const summary = computeCompanionSummary(memories, now);
    expect(summary.together).not.toBeNull();
    expect(summary.together?.days).toBe(366); // 2025-12-10 至 2026-12-10 含首尾共 366 天
    expect(summary.upcomingDates[0]).toMatchObject({
      memoryId: 'd1',
      daysLeft: 0,
      isToday: true,
      isSoon: true,
    });
    expect(summary.upcomingDates[1]).toMatchObject({
      memoryId: 'd2',
      daysLeft: 5,
      isToday: false,
      isSoon: true,
    });
    expect(summary.upcomingDates[2]).toMatchObject({
      memoryId: 'd3',
      daysLeft: 31,
      isSoon: false,
    });
  });

  test('经期周期推算：同次经期自动归并、按历史均值预测临近窗口并联动喜恶提示', () => {
    const memories: MemoryEntry[] = [
      makeMemory({
        id: 'p1',
        section: 'health',
        slot: '经期',
        summary: '第一天有点痛经',
        kind: 'period',
        startedOn: '2026-10-14',
      }),
      makeMemory({
        id: 'p1b',
        section: 'health',
        slot: '经期',
        summary: '第三天好一点了',
        kind: 'period',
        startedOn: '2026-10-16',
      }),
      makeMemory({
        id: 'p2',
        section: 'health',
        slot: '经期',
        summary: '来姨妈了',
        kind: 'period',
        startedOn: '2026-11-13', // 间隔 30 天
      }),
      makeMemory({
        id: 'l1',
        section: 'likes',
        slot: '奶茶',
        summary: '热桂花乌龙三分糖',
      }),
      makeMemory({
        id: 'dl1',
        section: 'dislikes',
        slot: '食物',
        summary: '不吃香菜',
      }),
    ];

    // 2026-12-10 距离预计 2026-12-13 还有 3 天 -> upcoming 窗口期
    const upcoming = computeCycleCare(
      memories,
      () => undefined,
      new Date(2026, 11, 10, 10, 0, 0),
    );
    expect(upcoming).not.toBeNull();
    expect(upcoming?.estimatedCycleDays).toBe(30);
    expect(upcoming?.estimatedByHistory).toBe(true);
    expect(upcoming?.historyCount).toBe(2);
    expect(upcoming?.phase).toBe('upcoming');
    expect(upcoming?.daysUntilNext).toBe(3);
    expect(upcoming?.likesHint).toEqual(['奶茶：热桂花乌龙三分糖']);
    expect(upcoming?.dislikesHint).toEqual(['不吃香菜']);

    // 2026-11-15（距 11-13 两天）-> active 经期中第 3 天
    const active = computeCycleCare(
      memories,
      () => undefined,
      new Date(2026, 10, 15, 10, 0, 0),
    );
    expect(active?.phase).toBe('active');
    expect(active?.activeDayIndex).toBe(3);
  });

  test('那年今日优先命中历史同月同日原话，换一句后可切到其他回忆', () => {
    const now = new Date(2026, 11, 10, 12, 0, 0);
    const msgs = [
      createManualMessage('微信', '她', '去年今天我们一起看了第一场初雪呀', {
        time: new Date(2025, 11, 10, 20, 30, 0).toISOString(),
      }),
      createManualMessage('抖音', '她', '这家火锅店的虾滑真的超级好吃', {
        time: new Date(2026, 9, 5, 18, 0, 0).toISOString(),
      }),
      createManualMessage('微信', '我', '[图片]', {
        time: new Date(2025, 11, 10, 21, 0, 0).toISOString(),
      }),
    ];

    const first = pickMemoryEcho(msgs, { now, seedOffset: 0 });
    expect(first?.mode).toBe('onThisDay');
    expect(first?.message.text).toContain('第一场初雪');
    expect(first?.badgeLabel).toContain('那年今日');

    const next = pickMemoryEcho(msgs, { now, seedOffset: 1 });
    expect(next?.mode).toBe('random');
    expect(next?.totalPoolSize).toBe(2);
  });

  test('恋爱小报准确统计指定时间段内的双向占比、活跃时段、平台分布与心愿达成率', () => {
    const now = new Date(2026, 11, 10, 12, 0, 0);
    const msgs = [
      createManualMessage('微信', '她', '晚安啦今天好开心', {
        time: new Date(2026, 11, 2, 22, 30, 0).toISOString(),
      }),
      createManualMessage('微信', '我', '我也超开心，早点睡', {
        time: new Date(2026, 11, 2, 22, 35, 0).toISOString(),
      }),
      createManualMessage('抖音', '她', '这个视频太好玩了哈哈哈', {
        time: new Date(2026, 11, 5, 21, 15, 0).toISOString(),
      }),
      // 上月消息，不应计入本月统计
      createManualMessage('小红书', '她', '上个月收藏的咖啡店', {
        time: new Date(2026, 10, 18, 14, 0, 0).toISOString(),
      }),
    ];
    const memories: MemoryEntry[] = [
      makeMemory({
        id: 'w1',
        section: 'wishes',
        slot: '旅行',
        summary: '一起去海边看日出',
        done: true,
      }),
      makeMemory({
        id: 'w2',
        section: 'wishes',
        slot: '餐厅',
        summary: '打卡寿喜烧',
        done: false,
      }),
      makeMemory({
        id: 't1',
        section: 'todos',
        slot: '习惯',
        summary: '发消息别加老气表情',
        done: true,
      }),
    ];

    const thisMonth = computeLoveReport(msgs, memories, 'thisMonth', '小禾', now);
    expect(thisMonth.totalMessages).toBe(3);
    expect(thisMonth.herCount).toBe(2);
    expect(thisMonth.meCount).toBe(1);
    expect(thisMonth.herRatioPercent).toBe(67);
    expect(thisMonth.activeDays).toBe(2);
    expect(thisMonth.busiestDay?.count).toBe(2);
    expect(thisMonth.peakBucket.key).toBe('night');
    expect(thisMonth.wishesDone).toBe(1);
    expect(thisMonth.wishesTotal).toBe(2);
    expect(thisMonth.todosDone).toBe(1);
    expect(thisMonth.plainTextSummary).toContain('小禾的恋爱小报');

    const lastMonth = computeLoveReport(msgs, memories, 'lastMonth', '小禾', now);
    expect(lastMonth.totalMessages).toBe(1);
    expect(lastMonth.platforms[0].platform).toBe('小红书');
  });
});
