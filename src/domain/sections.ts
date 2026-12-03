import {
  MemoryAbout,
  MemoryEntry,
  ProfileSectionKey,
  SectionLayout,
} from './types';

export interface SectionDefinition {
  readonly key: ProfileSectionKey;
  readonly title: string;
  readonly layout: SectionLayout;
  readonly suggestedSlots: ReadonlyArray<string>;
  readonly aggregatable: boolean;
  readonly herExclusive: boolean;
}

/**
 * 对齐《女朋友.md》的 11 大结构化人物活文档板块元数据。
 */
export const PROFILE_SECTIONS: ReadonlyArray<SectionDefinition> = [
  {
    key: 'profile',
    title: '关于她 · 个人简介',
    layout: 'bento_kv',
    suggestedSlots: [
      '姓名',
      '昵称',
      '生日与星座',
      '老家',
      '身高体重',
      '穿戴尺码',
      '性格偏好',
      'MBTI',
      '电话',
      '住址',
      '社交账号',
      '手机设备',
      '工作职业',
      '大学专业',
      '会的技能',
      '密码备忘',
    ],
    aggregatable: false,
    herExclusive: true,
  },
  {
    key: 'likes',
    title: '她的喜好',
    layout: 'table',
    suggestedSlots: [
      '花',
      '奶茶',
      '食物',
      '口味',
      '火锅',
      '星巴克',
      '巧克力',
      '颜色',
      '游戏',
      '明星',
      'IP与盲盒',
    ],
    aggregatable: true,
    herExclusive: true,
  },
  {
    key: 'dislikes',
    title: '不喜欢与忌口',
    layout: 'table',
    suggestedSlots: ['食物', '味道', '体质忌口', '讨厌的事物'],
    aggregatable: true,
    herExclusive: true,
  },
  {
    key: 'taboos',
    title: '守护红线 · 雷点',
    layout: 'taboo',
    suggestedSlots: ['欺骗敷衍', '言语禁忌', '行为红线', '家暴动作', '过往敏感点'],
    aggregatable: false,
    herExclusive: true,
  },
  {
    key: 'dates',
    title: '重要日子与纪念日',
    layout: 'table',
    suggestedSlots: ['她的生日', '在一起纪念日', '初次见面', '重要约定'],
    aggregatable: false,
    herExclusive: false,
  },
  {
    key: 'circle',
    title: '重要的人与社交圈',
    layout: 'table',
    suggestedSlots: ['闺蜜好友', '家人亲属', '同事同学', '宠物'],
    aggregatable: true,
    herExclusive: true,
  },
  {
    key: 'todos',
    title: '需要改进的点 & 承诺',
    layout: 'checklist',
    suggestedSlots: ['沟通方式', '情绪回应', '待兑现承诺', '日常习惯'],
    aggregatable: false,
    herExclusive: false,
  },
  {
    key: 'wishes',
    title: '一起完成的心愿单',
    layout: 'checklist',
    suggestedSlots: ['想去的旅行地', '想吃的店', '想要的礼物', '共同计划'],
    aggregatable: false,
    herExclusive: false,
  },
  {
    key: 'guide',
    title: '相处原则与哄人指南',
    layout: 'guide',
    suggestedSlots: ['哄她流程', '吵架与情绪原则', '复盘时机', '安全感细节'],
    aggregatable: false,
    herExclusive: false,
  },
  {
    key: 'health',
    title: '健康与经期记录',
    layout: 'events',
    suggestedSlots: ['经期', '感冒', '痛经', '头痛', '发烧', '过敏'],
    aggregatable: false,
    herExclusive: true,
  },
  {
    key: 'shares',
    title: '分享过的内容',
    layout: 'shares',
    suggestedSlots: ['分享'],
    aggregatable: false,
    herExclusive: false,
  },
];

const SECTION_MAP: ReadonlyMap<ProfileSectionKey, SectionDefinition> = new Map(
  PROFILE_SECTIONS.map((s) => [s.key, s]),
);

/**
 * 可由 AI 自动提取及人工录入的 10 大核心板块（不含仅由链接消息生成的分享折叠区）。
 */
export const EXTRACTABLE_SECTION_KEYS: ReadonlyArray<ProfileSectionKey> =
  PROFILE_SECTIONS.filter((s) => s.key !== 'shares').map((s) => s.key);

/**
 * 活文档首页主视图直接平铺展示的 9 大核心板块（健康与分享默认置于底部折叠区）。
 */
export const PRIMARY_DOCUMENT_SECTIONS: ReadonlyArray<SectionDefinition> =
  PROFILE_SECTIONS.filter((s) => s.key !== 'health' && s.key !== 'shares');

/**
 * 根据板块键名获取完整定义，未知值安全回退到 `profile`。
 */
export function getSectionDef(key: string | undefined | null): SectionDefinition {
  if (key && SECTION_MAP.has(key as ProfileSectionKey)) {
    return SECTION_MAP.get(key as ProfileSectionKey)!;
  }
  const byTitle = PROFILE_SECTIONS.find((s) => s.title === key);
  return byTitle ?? PROFILE_SECTIONS[0];
}

/**
 * 判断某个板块的同一槽位是否天然支持多项并列聚合（喜好、忌口、社交圈）。
 */
export function isAggregatableSection(key: ProfileSectionKey): boolean {
  return getSectionDef(key).aggregatable;
}

/**
 * 判断某个板块是否严格专属于「她」本人（严禁混入男方自述）。
 */
export function isHerExclusiveSection(key: ProfileSectionKey): boolean {
  return getSectionDef(key).herExclusive;
}

/**
 * 校验单条记忆是否符合人物档案的主体归属边界，防止遗留脏数据污染她的专属板块。
 */
export function isHerValidMemory(memory: MemoryEntry): boolean {
  if (!isHerExclusiveSection(memory.section)) return true;
  if (memory.manual) return true;
  const about: MemoryAbout | undefined = memory.about;
  if (about === 'me' || about === 'other') return false;
  if (about === 'her') return true;
  return memory.speaker !== '我';
}

/**
 * 内置三大默认沟通人设。
 */
export const BUILTIN_PERSONAS = [
  {
    id: 'direct',
    name: '自然直接',
    instruction: '自然简短，像日常情侣说话，少用客套词与生硬句式。',
    builtin: true,
  },
  {
    id: 'warm',
    name: '温柔体贴',
    instruction: '先接住她的情绪和感受，语气温和笃定，给足安全感，绝不讲冷冰冰的大道理。',
    builtin: true,
  },
  {
    id: 'playful',
    name: '轻松俏皮',
    instruction: '带一点恰到好处的幽默和亲密推拉感，不挖苦对方，遇到严肃话题认真回应。',
    builtin: true,
  },
] as const;
