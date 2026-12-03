import { getSectionDef, isHerValidMemory } from './sections';
import { MemoryEntry, PersonProfile, ProfileSectionKey } from './types';

function escapeMdCell(value: string): string {
  return value.trim().replace(/\|/g, '\\|').replace(/\r?\n/g, '；');
}

/**
 * 将人物档案渲染为对齐《女朋友.md》排版的标准 Markdown 文档，供一键复制分享或本地备份。
 */
export function renderProfileMarkdown(
  person: PersonProfile,
  allMemories: ReadonlyArray<MemoryEntry>,
): string {
  const saved = allMemories.filter(
    (f) => f.status === 'saved' && isHerValidMemory(f),
  );
  const bySection = new Map<ProfileSectionKey, MemoryEntry[]>();
  for (const f of saved) {
    const list = bySection.get(f.section) ?? [];
    list.push(f);
    bySection.set(f.section, list);
  }

  const lines: string[] = [`# ${person.name.trim()}`];

  const writeKv = (sec: ProfileSectionKey, heading: string) => {
    const items = bySection.get(sec);
    if (!items || items.length === 0) return;
    lines.push('', `## ${heading}：`);
    for (const f of items) {
      const slot = f.slot.trim();
      const summary = f.summary.trim();
      if (!slot || slot === '手记' || summary.startsWith(`${slot}：`)) {
        lines.push(summary);
      } else {
        lines.push(`${slot}：${summary}`);
      }
    }
  };

  const writeTable = (sec: ProfileSectionKey, heading: string) => {
    const items = bySection.get(sec);
    if (!items || items.length === 0) return;
    lines.push('', `## ${heading}：`, '', '| 项目 | 内容 |', '| --- | --- |');
    for (const f of items) {
      const slot = escapeMdCell(f.slot.trim() || '记录');
      lines.push(`| ${slot} | ${escapeMdCell(f.summary)} |`);
    }
  };

  const writeChecklist = (sec: ProfileSectionKey, heading: string) => {
    const items = bySection.get(sec);
    if (!items || items.length === 0) return;
    lines.push('', `## ${heading}：`);
    for (const f of items) {
      const mark = f.done ? 'x' : ' ';
      lines.push(`- [${mark}] ${f.summary.trim()}`);
    }
  };

  writeKv('profile', '个人简介');
  writeTable('likes', '喜好');
  writeTable('dislikes', '不喜欢');
  writeTable('taboos', '雷点');
  writeTable('dates', '重要日子与纪念日');
  writeTable('circle', '重要的人与社交圈');
  writeChecklist('todos', '需要改进的点');
  writeChecklist('wishes', '心愿单与想一起做的事');

  const motto = person.motto.trim();
  if (motto) {
    lines.push('', `# ${motto}`);
  }

  const guides = bySection.get('guide');
  if (guides && guides.length > 0) {
    if (!motto) lines.push('', '## 相处原则与哄人指南：');
    lines.push('');
    for (const f of guides) {
      const slot = f.slot.trim();
      const summary = f.summary.trim();
      if (slot && slot !== '手记' && slot !== '原则' && !summary.startsWith(slot)) {
        lines.push(`${slot}：${summary}`);
      } else {
        lines.push(summary);
      }
    }
  }

  const health = bySection.get('health');
  if (health && health.length > 0) {
    lines.push('', '## 健康与经期记录：');
    for (const f of health) {
      const start = f.startedOn ? `（开始于 ${f.startedOn}）` : '';
      lines.push(`- ${f.slot.trim() || getSectionDef('health').title}：${f.summary.trim()}${start}`);
    }
  }

  return `${lines.join('\n').trimEnd()}\n`;
}

export interface ProfileReplyDigest {
  readonly herName?: string;
  readonly coreMotto?: string;
  readonly strictTaboos?: ReadonlyArray<string>;
  readonly myCommunicationRules?: ReadonlyArray<string>;
  readonly coaxAndConflictGuide?: ReadonlyArray<string>;
  readonly basicProfile?: ReadonlyArray<string>;
  readonly likes?: ReadonlyArray<string>;
  readonly dislikesAndAllergies?: ReadonlyArray<string>;
  readonly importantDates?: ReadonlyArray<string>;
  readonly pendingWishes?: ReadonlyArray<string>;
  readonly socialCircle?: ReadonlyArray<string>;
}

/**
 * 组装当前人物的核心画像摘要，供「智能回复」工作台自动挂载，确保 AI 严格避开雷点并遵守沟通改进习惯。
 */
export function buildProfileDigest(
  person: PersonProfile | undefined,
  allMemories: ReadonlyArray<MemoryEntry>,
): ProfileReplyDigest {
  const saved = allMemories.filter(
    (f) => f.status === 'saved' && isHerValidMemory(f),
  );

  const formatItems = (sec: ProfileSectionKey, onlyUndone = false): string[] => {
    const def = getSectionDef(sec);
    const out: string[] = [];
    for (const f of saved.filter((m) => m.section === sec)) {
      if (onlyUndone && f.done) continue;
      const slot = f.slot.trim();
      const text = f.summary.trim();
      if (def.layout === 'checklist') {
        const state = f.done ? '（已养成习惯，需继续保持）' : '（重点注意）';
        out.push(`${text}${state}`);
      } else if (!slot || slot === '手记' || text.startsWith(slot)) {
        out.push(text);
      } else {
        out.push(`${slot}：${text}`);
      }
    }
    return out;
  };

  const motto = person?.motto.trim() ?? '';
  const taboos = formatItems('taboos');
  const selfTodos = formatItems('todos');
  const guides = formatItems('guide');
  const profile = formatItems('profile');
  const likes = formatItems('likes');
  const dislikes = formatItems('dislikes');
  const dates = formatItems('dates');
  const wishes = formatItems('wishes', true);
  const circle = formatItems('circle');

  return {
    ...(person?.name.trim() ? { herName: person.name.trim() } : {}),
    ...(motto ? { coreMotto: motto } : {}),
    ...(taboos.length ? { strictTaboos: taboos } : {}),
    ...(selfTodos.length ? { myCommunicationRules: selfTodos } : {}),
    ...(guides.length ? { coaxAndConflictGuide: guides } : {}),
    ...(profile.length ? { basicProfile: profile } : {}),
    ...(likes.length ? { likes } : {}),
    ...(dislikes.length ? { dislikesAndAllergies: dislikes } : {}),
    ...(dates.length ? { importantDates: dates } : {}),
    ...(wishes.length ? { pendingWishes: wishes } : {}),
    ...(circle.length ? { socialCircle: circle } : {}),
  };
}
