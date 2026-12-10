export type DateSelectionMode = 'full' | 'month-day';

/**
 * 计算指定公历年月的天数（自动处理闰年 2 月）。
 */
export function getDaysInMonth(year: number, month: number): number {
  return new Date(year, month, 0).getDate();
}

/**
 * 格式化完整日期字符串 `YYYY-MM-DD`。
 */
export function formatIsoCalendarDate(
  year: number,
  month: number,
  day: number,
): string {
  const mm = String(month).padStart(2, '0');
  const dd = String(day).padStart(2, '0');
  return `${year}-${mm}-${dd}`;
}

/**
 * 格式化无年份的中文月日字符串（如 `8月16日`）。
 */
export function formatMonthDayLabel(month: number, day: number): string {
  return `${month}月${day}日`;
}

/**
 * 根据公历月日推算对应的中文星座名称（用于生日与星座快捷填充）。
 */
export function getZodiacSign(month: number, day: number): string {
  const boundaries: ReadonlyArray<[number, number, string]> = [
    [1, 20, '摩羯座'],
    [2, 19, '水瓶座'],
    [3, 21, '双鱼座'],
    [4, 20, '白羊座'],
    [5, 21, '金牛座'],
    [6, 22, '双子座'],
    [7, 23, '巨蟹座'],
    [8, 23, '狮子座'],
    [9, 23, '处女座'],
    [10, 24, '天秤座'],
    [11, 23, '天蝎座'],
    [12, 22, '射手座'],
  ];
  const entry = boundaries[month - 1];
  if (!entry) return '';
  if (day < entry[1]) return entry[2];
  return boundaries[month % 12][2];
}

/**
 * 从已有日期文本中解析出年月日及模式，支持 `YYYY-MM-DD`、`YYYY.MM.DD`、`YYYY年M月D日` 与 `M月D日`。
 */
export function parseSelectableDate(raw: string): {
  year: number;
  month: number;
  day: number;
  mode: DateSelectionMode;
  matched: boolean;
} {
  const now = new Date();
  const fallbackYear = now.getFullYear();
  const fallbackMonth = now.getMonth() + 1;
  const fallbackDay = now.getDate();
  const text = raw.trim();

  const fullMatch = /^(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?$/.exec(text);
  if (fullMatch) {
    const year = Number(fullMatch[1]);
    const month = Math.min(12, Math.max(1, Number(fullMatch[2])));
    const maxDay = getDaysInMonth(year, month);
    const day = Math.min(maxDay, Math.max(1, Number(fullMatch[3])));
    return { year, month, day, mode: 'full', matched: true };
  }

  const mdMatch = /^(\d{1,2})月(\d{1,2})日?$/.exec(text);
  if (mdMatch) {
    const month = Math.min(12, Math.max(1, Number(mdMatch[1])));
    const maxDay = getDaysInMonth(fallbackYear, month);
    const day = Math.min(maxDay, Math.max(1, Number(mdMatch[2])));
    return { year: fallbackYear, month, day, mode: 'month-day', matched: true };
  }

  return {
    year: fallbackYear,
    month: fallbackMonth,
    day: fallbackDay,
    mode: 'full',
    matched: false,
  };
}

/**
 * 从「重要日子与纪念日」的 summary 文本中拆出前置日期与补充说明（便于编辑页无损回填日期选择器与备注）。
 */
export function splitDateAndNote(summary: string): {
  dateValue: string;
  note: string;
} {
  const text = summary.trim();
  if (!text) return { dateValue: '', note: '' };

  const fullPrefix =
    /^(\d{4}[-/.]\d{1,2}[-/.]\d{1,2}|\d{4}年\d{1,2}月\d{1,2}日?)(?:[\s·，,：:]+(.*))?$/.exec(
      text,
    );
  if (fullPrefix) {
    const parsed = parseSelectableDate(fullPrefix[1]);
    return {
      dateValue: formatIsoCalendarDate(parsed.year, parsed.month, parsed.day),
      note: (fullPrefix[2] ?? '').trim(),
    };
  }

  const mdPrefix = /^(\d{1,2}月\d{1,2}日?)(?:[\s·，,：:]+(.*))?$/.exec(text);
  if (mdPrefix) {
    const parsed = parseSelectableDate(mdPrefix[1]);
    return {
      dateValue: formatMonthDayLabel(parsed.month, parsed.day),
      note: (mdPrefix[2] ?? '').trim(),
    };
  }

  return { dateValue: '', note: text };
}

/**
 * 将日期选择器产出的日期与可选备注组合为展示摘要。
 */
export function composeDateSummary(dateValue: string, note: string): string {
  const cleanDate = dateValue.trim();
  const cleanNote = note.trim();
  if (!cleanDate) return cleanNote;
  if (!cleanNote) return cleanDate;
  return `${cleanDate} · ${cleanNote}`;
}
