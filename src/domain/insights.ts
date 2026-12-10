import {
  formatIsoCalendarDate,
  getDaysInMonth,
  parseSelectableDate,
  splitDateAndNote,
} from './dateSelection';
import { ChatMessage, MemoryEntry, PlatformName } from './types';
import { formatDateLabel, isValidCalendarDate } from './utils';

const MS_PER_DAY = 86_400_000;

/**
 * 将本地年月日转为 UTC 零点毫秒时间戳，消除夏令时与时区偏移对自然日相减的干扰。
 */
function toUtcDayMs(year: number, month: number, day: number): number {
  return Date.UTC(year, month - 1, day);
}

/**
 * 获取指定 Date 对象在设备本地时区下的零点 UTC 毫秒时间戳与年月日分量。
 */
function getLocalDayParts(now: Date): {
  year: number;
  month: number;
  day: number;
  utcMs: number;
} {
  const year = now.getFullYear();
  const month = now.getMonth() + 1;
  const day = now.getDate();
  return { year, month, day, utcMs: toUtcDayMs(year, month, day) };
}

/**
 * 将 `YYYY-MM-DD` 转为 UTC 零点毫秒时间戳。
 */
function parseIsoDayMs(isoDate: string): number {
  const [y, m, d] = isoDate.split('-').map(Number);
  return toUtcDayMs(y, m, d);
}

/**
 * 将 UTC 零点毫秒时间戳格式化回 `YYYY-MM-DD`。
 */
function utcMsToIsoDate(ms: number): string {
  const dt = new Date(ms);
  return formatIsoCalendarDate(
    dt.getUTCFullYear(),
    dt.getUTCMonth() + 1,
    dt.getUTCDate(),
  );
}

/**
 * 从档案日期摘要文本中提取首个可解析日期（优先前缀解析，回退正文内嵌公历日期提取）。
 */
function extractDatePartsFromSummary(summary: string): {
  year: number;
  month: number;
  day: number;
  hasYear: boolean;
  note: string;
} | null {
  const split = splitDateAndNote(summary);
  if (split.dateValue) {
    const parsed = parseSelectableDate(split.dateValue);
    if (parsed.matched) {
      return {
        year: parsed.year,
        month: parsed.month,
        day: parsed.day,
        hasYear: parsed.mode === 'full',
        note: split.note,
      };
    }
  }

  const fullInline = /(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?/.exec(summary);
  if (fullInline) {
    const year = Number(fullInline[1]);
    const month = Math.min(12, Math.max(1, Number(fullInline[2])));
    const day = Math.min(getDaysInMonth(year, month), Math.max(1, Number(fullInline[3])));
    return { year, month, day, hasYear: true, note: summary.trim() };
  }

  const mdInline = /(\d{1,2})月(\d{1,2})日?/.exec(summary);
  if (mdInline) {
    const nowYear = new Date().getFullYear();
    const month = Math.min(12, Math.max(1, Number(mdInline[1])));
    const day = Math.min(getDaysInMonth(nowYear, month), Math.max(1, Number(mdInline[2])));
    return { year: nowYear, month, day, hasYear: false, note: summary.trim() };
  }

  return null;
}

// =============================================================================
// 1. 顶部陪伴卡片与纪念日倒计时
// =============================================================================

export interface UpcomingDateCountdown {
  readonly memoryId: string;
  readonly label: string;
  readonly dateLabel: string;
  readonly daysLeft: number;
  readonly isToday: boolean;
  readonly isSoon: boolean;
}

export interface CompanionSummary {
  readonly together: {
    readonly memoryId: string;
    readonly days: number;
    readonly sinceDate: string;
    readonly label: string;
  } | null;
  readonly upcomingDates: ReadonlyArray<UpcomingDateCountdown>;
}

/**
 * 汇总顶部陪伴天数（在一起第 N 天）及最近的生日/纪念日倒计时列表。
 */
export function computeCompanionSummary(
  memories: ReadonlyArray<MemoryEntry>,
  now: Date = new Date(),
): CompanionSummary {
  const today = getLocalDayParts(now);
  const saved = memories.filter((m) => m.status === 'saved');

  let together: CompanionSummary['together'] = null;
  const countdowns: UpcomingDateCountdown[] = [];
  const seenKeys = new Set<string>();

  for (const entry of saved) {
    const isDateSec = entry.section === 'dates';
    const isProfileBirthday =
      entry.section === 'profile' && entry.slot.includes('生日');
    if (!isDateSec && !isProfileBirthday) continue;

    const extracted = extractDatePartsFromSummary(entry.summary);
    if (!extracted) continue;

    const combinedText = `${entry.slot} ${entry.summary}`;
    const isTogetherMark =
      isDateSec && /(在一起|恋爱|纪念日|官宣|确立关系)/.test(combinedText);
    const isAnnualRecurring =
      !extracted.hasYear ||
      isProfileBirthday ||
      /(生日|纪念日|在一起|周年|结婚|恋爱)/.test(combinedText);

    // 计算相恋总天数（起始日当天记为第 1 天，如有多条取最早日期）。
    if (isTogetherMark && extracted.hasYear) {
      const startMs = toUtcDayMs(extracted.year, extracted.month, extracted.day);
      if (startMs <= today.utcMs) {
        const days = Math.floor((today.utcMs - startMs) / MS_PER_DAY) + 1;
        if (!together || days > together.days) {
          together = {
            memoryId: entry.id,
            days,
            sinceDate: formatIsoCalendarDate(
              extracted.year,
              extracted.month,
              extracted.day,
            ),
            label: entry.slot || '在一起纪念日',
          };
        }
      }
    }

    // 计算下一次倒计时天数。
    let targetMs: number;
    if (isAnnualRecurring) {
      const thisYearDay = Math.min(
        getDaysInMonth(today.year, extracted.month),
        extracted.day,
      );
      let candidate = toUtcDayMs(today.year, extracted.month, thisYearDay);
      if (candidate < today.utcMs) {
        const nextYear = today.year + 1;
        const nextYearDay = Math.min(
          getDaysInMonth(nextYear, extracted.month),
          extracted.day,
        );
        candidate = toUtcDayMs(nextYear, extracted.month, nextYearDay);
      }
      targetMs = candidate;
    } else {
      targetMs = toUtcDayMs(extracted.year, extracted.month, extracted.day);
      if (targetMs < today.utcMs) continue;
    }

    const daysLeft = Math.round((targetMs - today.utcMs) / MS_PER_DAY);
    const displayLabel = isProfileBirthday
      ? '她的生日'
      : entry.slot && entry.slot !== '重要约定'
        ? entry.slot
        : extracted.note || '重要日子';
    const dedupKey = `${displayLabel}::${extracted.month}-${extracted.day}`;
    if (seenKeys.has(dedupKey)) continue;
    seenKeys.add(dedupKey);

    countdowns.push({
      memoryId: entry.id,
      label: displayLabel,
      dateLabel: `${extracted.month}月${extracted.day}日`,
      daysLeft,
      isToday: daysLeft === 0,
      isSoon: daysLeft <= 7,
    });
  }

  countdowns.sort((a, b) => a.daysLeft - b.daysLeft);

  return {
    together,
    upcomingDates: countdowns.slice(0, 3),
  };
}

// =============================================================================
// 2. 经期关怀预测与贴心小贴士
// =============================================================================

export type CycleCarePhase = 'active' | 'upcoming' | 'normal';

export interface CycleCareSummary {
  readonly phase: CycleCarePhase;
  readonly lastStartDate: string;
  readonly nextEstimatedDate: string;
  readonly estimatedCycleDays: number;
  readonly estimatedByHistory: boolean;
  readonly historyCount: number;
  readonly daysUntilNext: number;
  readonly activeDayIndex: number | null;
  readonly headline: string;
  readonly subtext: string;
  readonly likesHint: ReadonlyArray<string>;
  readonly dislikesHint: ReadonlyArray<string>;
}

/**
 * 基于历史 `health` 经期记录估算下次大致周期，并联动她的喜好与忌口生成贴心照料提示。
 */
export function computeCycleCare(
  memories: ReadonlyArray<MemoryEntry>,
  lookupMessage: (id: string) => ChatMessage | undefined,
  now: Date = new Date(),
): CycleCareSummary | null {
  const saved = memories.filter((m) => m.status === 'saved');
  const periodEntries = saved.filter(
    (m) => m.section === 'health' && (m.kind === 'period' || m.slot === '经期'),
  );
  if (periodEntries.length === 0) return null;

  const rawStartMs: number[] = [];
  for (const entry of periodEntries) {
    if (entry.startedOn && isValidCalendarDate(entry.startedOn)) {
      rawStartMs.push(parseIsoDayMs(entry.startedOn));
      continue;
    }
    const sourceDates = [...(entry.eventSources ?? []), ...entry.sources]
      .map((id) => lookupMessage(id))
      .filter((m): m is ChatMessage => Boolean(m && m.time))
      .map((m) => {
        const dt = new Date(m.time);
        return Number.isNaN(dt.getTime())
          ? null
          : getLocalDayParts(dt).utcMs;
      })
      .filter((ms): ms is number => ms !== null)
      .sort((a, b) => a - b);

    if (sourceDates.length > 0) {
      rawStartMs.push(sourceDates[0]);
    }
  }

  if (rawStartMs.length === 0) return null;
  rawStartMs.sort((a, b) => a - b);

  // 10 天内的多条记录视为同一次经期，取最早日期作为当次起点。
  const cycleStarts: number[] = [];
  for (const ms of rawStartMs) {
    const prev = cycleStarts[cycleStarts.length - 1];
    if (prev === undefined || (ms - prev) / MS_PER_DAY > 10) {
      cycleStarts.push(ms);
    }
  }

  const validIntervals: number[] = [];
  for (let i = 1; i < cycleStarts.length; i++) {
    const gap = Math.round((cycleStarts[i] - cycleStarts[i - 1]) / MS_PER_DAY);
    if (gap >= 21 && gap <= 45) {
      validIntervals.push(gap);
    }
  }

  const estimatedByHistory = validIntervals.length > 0;
  const estimatedCycleDays = estimatedByHistory
    ? Math.round(
        validIntervals.reduce((sum, v) => sum + v, 0) / validIntervals.length,
      )
    : 28;

  const today = getLocalDayParts(now);
  const lastStartMs = cycleStarts[cycleStarts.length - 1];
  const lastStartDate = utcMsToIsoDate(lastStartMs);

  let phase: CycleCarePhase = 'normal';
  let activeDayIndex: number | null = null;
  let nextStartMs = lastStartMs + estimatedCycleDays * MS_PER_DAY;

  const daysSinceLast = Math.round((today.utcMs - lastStartMs) / MS_PER_DAY);
  if (daysSinceLast >= 0 && daysSinceLast <= 5) {
    phase = 'active';
    activeDayIndex = daysSinceLast + 1;
  } else {
    // 若用户近期漏记周期导致预计日已过超过 5 天，按平均周期滚动到当前窗口。
    while (Math.round((nextStartMs - today.utcMs) / MS_PER_DAY) < -5) {
      nextStartMs += estimatedCycleDays * MS_PER_DAY;
    }
    const diff = Math.round((nextStartMs - today.utcMs) / MS_PER_DAY);
    if (diff <= 0 && diff >= -5) {
      phase = 'active';
      activeDayIndex = Math.abs(diff) + 1;
    } else if (diff >= 1 && diff <= 5) {
      phase = 'upcoming';
    } else {
      phase = 'normal';
    }
  }

  const daysUntilNext = Math.round((nextStartMs - today.utcMs) / MS_PER_DAY);
  const nextEstimatedDate = utcMsToIsoDate(nextStartMs);

  const likesHint = saved
    .filter((m) => m.section === 'likes')
    .slice(0, 3)
    .map((m) => (m.slot ? `${m.slot}：${m.summary}` : m.summary));
  const dislikesHint = saved
    .filter((m) => m.section === 'dislikes')
    .slice(0, 2)
    .map((m) => m.summary);

  let headline = `预计下次经期在 ${daysUntilNext} 天后`;
  let subtext = `按约 ${estimatedCycleDays} 天周期推算（仅供参考，上次记录 ${lastStartDate}）`;

  if (phase === 'active') {
    headline = `可能正值生理期第 ${activeDayIndex ?? 1} 天，多给她一点温柔照顾`;
    subtext = `记得备好温水、暖宝宝，情绪敏感时先抱抱安抚（参考周期约 ${estimatedCycleDays} 天）`;
  } else if (phase === 'upcoming') {
    headline = `预计 ${daysUntilNext} 天后进入生理期窗口`;
    subtext = `这几天可以提前少点冰饮、多留意她有没有小情绪或疲惫（预计 ${nextEstimatedDate}）`;
  }

  return {
    phase,
    lastStartDate,
    nextEstimatedDate,
    estimatedCycleDays,
    estimatedByHistory,
    historyCount: cycleStarts.length,
    daysUntilNext,
    activeDayIndex,
    headline,
    subtext,
    likesHint,
    dislikesHint,
  };
}

// =============================================================================
// 3. 「那年今日 / 随机拾句」回忆卡片
// =============================================================================

export interface MemoryEchoResult {
  readonly mode: 'onThisDay' | 'random';
  readonly message: ChatMessage;
  readonly badgeLabel: string;
  readonly totalPoolSize: number;
}

/**
 * 简单确定性字符串哈希，用于按自然日稳定挑选当日回忆原话。
 */
function deterministicHash(seed: string): number {
  let h = 2166136261;
  for (let i = 0; i < seed.length; i++) {
    h ^= seed.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

/**
 * 从历史原话中挑选「那年今日」或「随机拾句」回忆片段（仅做展示长度与时间戳筛查）。
 */
export function pickMemoryEcho(
  messages: ReadonlyArray<ChatMessage>,
  options?: {
    now?: Date;
    seedOffset?: number;
  },
): MemoryEchoResult | null {
  const now = options?.now ?? new Date();
  const seedOffset = Math.max(0, Math.floor(options?.seedOffset ?? 0));
  const today = getLocalDayParts(now);

  const candidates = messages.filter((m) => {
    if (m.isShare || !m.time) return false;
    const text = (m.authored ?? m.text).trim();
    if (text.length < 6) return false;
    // 展示层避免抽到纯系统/媒体方括号短占位（如 `[图片]`）。
    if (text.startsWith('[') && text.endsWith(']') && text.length <= 14) {
      return false;
    }
    const dt = new Date(m.time);
    return !Number.isNaN(dt.getTime());
  });

  if (candidates.length === 0) return null;

  const onThisDay = candidates.filter((m) => {
    const dt = new Date(m.time);
    return (
      dt.getFullYear() < today.year &&
      dt.getMonth() + 1 === today.month &&
      dt.getDate() === today.day
    );
  });

  if (onThisDay.length > 0 && seedOffset < onThisDay.length) {
    const picked = onThisDay[seedOffset % onThisDay.length];
    const year = new Date(picked.time).getFullYear();
    return {
      mode: 'onThisDay',
      message: picked,
      badgeLabel: `那年今日 · ${year} 年`,
      totalPoolSize: candidates.length,
    };
  }

  const dayKey = `${today.year}-${today.month}-${today.day}`;
  const baseIdx = deterministicHash(dayKey) % candidates.length;
  // 质数步长让每次「换一句」在原话库中均匀游走，减少相邻重复。
  const stride = candidates.length > 7 ? 7 : 1;
  const idx = (baseIdx + seedOffset * stride) % candidates.length;
  const picked = candidates[idx];

  return {
    mode: 'random',
    message: picked,
    badgeLabel: `时光拾句 · ${formatDateLabel(picked.time)}`,
    totalPoolSize: candidates.length,
  };
}

// =============================================================================
// 4. 月度 / 阶段「恋爱小报」统计引擎
// =============================================================================

export type LoveReportRange = 'thisMonth' | 'lastMonth' | 'last30Days' | 'all';

export interface ReportTimeBucket {
  readonly key: string;
  readonly label: string;
  readonly rangeText: string;
  readonly count: number;
  readonly percent: number;
}

export interface ReportPlatformRow {
  readonly platform: PlatformName;
  readonly count: number;
  readonly percent: number;
}

export interface LoveReportStats {
  readonly range: LoveReportRange;
  readonly rangeLabel: string;
  readonly totalMessages: number;
  readonly herCount: number;
  readonly meCount: number;
  readonly herChars: number;
  readonly meChars: number;
  readonly herRatioPercent: number;
  readonly meRatioPercent: number;
  readonly activeDays: number;
  readonly avgPerActiveDay: number;
  readonly busiestDay: { readonly dateLabel: string; readonly count: number } | null;
  readonly platforms: ReadonlyArray<ReportPlatformRow>;
  readonly timeBuckets: ReadonlyArray<ReportTimeBucket>;
  readonly peakBucket: ReportTimeBucket;
  readonly interactionTag: string;
  readonly savedMemoriesCount: number;
  readonly wishesTotal: number;
  readonly wishesDone: number;
  readonly completedWishSummaries: ReadonlyArray<string>;
  readonly todosTotal: number;
  readonly todosDone: number;
  readonly sampleLikes: ReadonlyArray<string>;
  readonly plainTextSummary: string;
}

const BUCKET_DEFS: ReadonlyArray<{
  key: string;
  label: string;
  rangeText: string;
  match: (hour: number) => boolean;
}> = [
  { key: 'dawn', label: '凌晨', rangeText: '00–05点', match: (h) => h < 6 },
  { key: 'early', label: '清晨', rangeText: '06–08点', match: (h) => h >= 6 && h < 9 },
  { key: 'morning', label: '上午', rangeText: '09–11点', match: (h) => h >= 9 && h < 12 },
  { key: 'afternoon', label: '下午', rangeText: '12–17点', match: (h) => h >= 12 && h < 18 },
  { key: 'evening', label: '傍晚', rangeText: '18–20点', match: (h) => h >= 18 && h < 21 },
  { key: 'night', label: '深夜', rangeText: '21–23点', match: (h) => h >= 21 },
];

/**
 * 统计指定时间范围内的双人互动数据与手帐成长进度，驱动「恋爱小报」页面展示。
 */
export function computeLoveReport(
  messages: ReadonlyArray<ChatMessage>,
  memories: ReadonlyArray<MemoryEntry>,
  range: LoveReportRange,
  personName: string,
  now: Date = new Date(),
): LoveReportStats {
  const year = now.getFullYear();
  const month = now.getMonth(); // 0-based

  let startMs = Number.NEGATIVE_INFINITY;
  let endMs = Number.POSITIVE_INFINITY;
  let rangeLabel = '全部时光';

  if (range === 'thisMonth') {
    startMs = new Date(year, month, 1, 0, 0, 0, 0).getTime();
    endMs = new Date(year, month + 1, 1, 0, 0, 0, 0).getTime();
    rangeLabel = `${year}年${month + 1}月`;
  } else if (range === 'lastMonth') {
    const prevStart = new Date(year, month - 1, 1, 0, 0, 0, 0);
    startMs = prevStart.getTime();
    endMs = new Date(year, month, 1, 0, 0, 0, 0).getTime();
    rangeLabel = `${prevStart.getFullYear()}年${prevStart.getMonth() + 1}月`;
  } else if (range === 'last30Days') {
    endMs = now.getTime() + 1000;
    startMs = now.getTime() - 30 * MS_PER_DAY;
    rangeLabel = '最近 30 天';
  }

  const scoped = messages.filter((m) => {
    if (range === 'all') return true;
    if (!m.time) return false;
    const ms = Date.parse(m.time);
    return !Number.isNaN(ms) && ms >= startMs && ms < endMs;
  });

  let herCount = 0;
  let meCount = 0;
  let herChars = 0;
  let meChars = 0;
  const dayCounter = new Map<string, number>();
  const platformCounter: Record<PlatformName, number> = {
    微信: 0,
    抖音: 0,
    小红书: 0,
  };
  const bucketCounts = BUCKET_DEFS.map(() => 0);

  for (const m of scoped) {
    const len = (m.authored ?? m.text).trim().length;
    if (m.speaker === '她') {
      herCount += 1;
      herChars += len;
    } else {
      meCount += 1;
      meChars += len;
    }
    if (m.platform in platformCounter) {
      platformCounter[m.platform] += 1;
    }
    if (m.time) {
      const dt = new Date(m.time);
      if (!Number.isNaN(dt.getTime())) {
        const dayKey = formatDateLabel(m.time);
        dayCounter.set(dayKey, (dayCounter.get(dayKey) ?? 0) + 1);
        const h = dt.getHours();
        const bIdx = BUCKET_DEFS.findIndex((b) => b.match(h));
        if (bIdx >= 0) bucketCounts[bIdx] += 1;
      }
    }
  }

  const totalMessages = scoped.length;
  const herRatioPercent =
    totalMessages > 0 ? Math.round((herCount / totalMessages) * 100) : 50;
  const meRatioPercent = totalMessages > 0 ? 100 - herRatioPercent : 50;

  const activeDays = dayCounter.size;
  const avgPerActiveDay =
    activeDays > 0 ? Math.round(totalMessages / activeDays) : 0;

  let busiestDay: LoveReportStats['busiestDay'] = null;
  for (const [dateLabel, count] of dayCounter.entries()) {
    if (!busiestDay || count > busiestDay.count) {
      busiestDay = { dateLabel, count };
    }
  }

  const platforms: ReportPlatformRow[] = (['微信', '抖音', '小红书'] as const)
    .map((platform) => ({
      platform,
      count: platformCounter[platform],
      percent:
        totalMessages > 0
          ? Math.round((platformCounter[platform] / totalMessages) * 100)
          : 0,
    }))
    .filter((row) => row.count > 0)
    .sort((a, b) => b.count - a.count);

  const maxBucketCount = Math.max(1, ...bucketCounts);
  const timeBuckets: ReportTimeBucket[] = BUCKET_DEFS.map((def, idx) => ({
    key: def.key,
    label: def.label,
    rangeText: def.rangeText,
    count: bucketCounts[idx],
    percent: Math.round((bucketCounts[idx] / maxBucketCount) * 100),
  }));

  const peakBucket = timeBuckets.reduce(
    (best, cur) => (cur.count > best.count ? cur : best),
    timeBuckets[0],
  );

  let interactionTag = '细水长流的日常陪伴';
  if (totalMessages === 0) {
    interactionTag = '这一阶段还没有导入聊天记录';
  } else if (peakBucket.key === 'night' || peakBucket.key === 'dawn') {
    interactionTag = `深夜心动频率 · 最爱在 ${peakBucket.rangeText} 聊心事`;
  } else if (Math.abs(herRatioPercent - meRatioPercent) <= 8) {
    interactionTag = '双向奔赴 · 聊天频率旗鼓相当';
  } else if (herRatioPercent > 58) {
    interactionTag = `她很爱跟你分享日常（占比 ${herRatioPercent}%）`;
  } else {
    interactionTag = `你总是很积极回应她（占比 ${meRatioPercent}%）`;
  }

  const saved = memories.filter((m) => m.status === 'saved');
  const savedMemoriesCount = saved.filter((m) => m.section !== 'shares').length;
  const wishes = saved.filter((m) => m.section === 'wishes');
  const completedWishes = wishes.filter((m) => Boolean(m.done));
  const todos = saved.filter((m) => m.section === 'todos');
  const todosDone = todos.filter((m) => Boolean(m.done)).length;
  const sampleLikes = saved
    .filter((m) => m.section === 'likes')
    .slice(0, 4)
    .map((m) => (m.slot ? `${m.slot}：${m.summary}` : m.summary));

  const summaryLines = [
    `【${personName}的恋爱小报 · ${rangeLabel}】`,
    `• 共留下 ${totalMessages} 条聊天原话，覆盖 ${activeDays} 个活跃日（活跃日均 ${avgPerActiveDay} 条）`,
    `• 互动比例：她 ${herCount} 条（${herRatioPercent}%） / 我 ${meCount} 条（${meRatioPercent}%）`,
    busiestDay ? `• 最热聊的一天：${busiestDay.dateLabel}（共 ${busiestDay.count} 条）` : '',
    totalMessages > 0 ? `• 最活跃时段：${peakBucket.label}（${peakBucket.rangeText}）` : '',
    `• 手帐档案：已记录 ${savedMemoriesCount} 条，心愿单完成 ${completedWishes.length}/${wishes.length} 项`,
  ].filter(Boolean);

  return {
    range,
    rangeLabel,
    totalMessages,
    herCount,
    meCount,
    herChars,
    meChars,
    herRatioPercent,
    meRatioPercent,
    activeDays,
    avgPerActiveDay,
    busiestDay,
    platforms,
    timeBuckets,
    peakBucket,
    interactionTag,
    savedMemoriesCount,
    wishesTotal: wishes.length,
    wishesDone: completedWishes.length,
    completedWishSummaries: completedWishes.map((w) => w.summary),
    todosTotal: todos.length,
    todosDone,
    sampleLikes,
    plainTextSummary: summaryLines.join('\n'),
  };
}
