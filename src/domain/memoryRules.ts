import {
  getSectionDef,
  isAggregatableSection,
  isHerExclusiveSection,
} from './sections';
import {
  ChatMessage,
  EpisodeRelation,
  ExtractedFactProposal,
  MemoryAbout,
  MemoryEntry,
  MemoryKind,
  MergeMode,
  ProfileSectionKey,
  Speaker,
} from './types';
import { isValidCalendarDate, str, uid } from './utils';

export const MEMORY_KINDS: ReadonlyArray<MemoryKind> = [
  'fact',
  'feeling',
  'period',
  'illness',
  'symptom',
];

export const EPISODE_RELATIONS: ReadonlyArray<EpisodeRelation> = [
  'new',
  'separate',
  'continuing',
  'unspecified',
];

export const MERGE_MODES: ReadonlyArray<MergeMode> = ['auto', 'append', 'replace'];

export const HEALTH_WORD_KIND_MAP: Readonly<Record<string, MemoryKind>> = {
  月经: 'period',
  经期: 'period',
  例假: 'period',
  大姨妈: 'period',
  感冒: 'illness',
  生病: 'illness',
  发烧: 'symptom',
  发热: 'symptom',
  头痛: 'symptom',
  头疼: 'symptom',
  咳嗽: 'symptom',
  痛经: 'symptom',
};

/**
 * 识别一般身体感受（累、困、饿等）：只保留在聊天原话中阅读，不写入人物档案。
 */
const FEELING_TEXT_RE =
  /^(?:我|她|他|自己|今天|昨天|今晚|现在|最近|当天|当时|还是|仍然|又|也|感觉|感到|觉得|有点儿?|非常|真的|特别|有些|太|好|很|比较|身心|身体|并不|不再|不)*(?:累|困|饿|疲倦|疲惫|疲劳|困倦|犯困|肚子饿)(?:死了|极了|得很|了|啊|呀|哦|呢)?$/;

/**
 * 仅去除首尾空白与句末感叹句号，完整保留数字、程度与否定词。
 */
export function cleanPhrase(value: unknown): string {
  return str(value).trim().replace(/[。！!]+$/, '').trim();
}

/**
 * 判断提取摘要或原话是否属于一般身体感受（累、困、饿）。
 */
export function isFeelingExpression(
  summary: string,
  rawMessageText: string,
): boolean {
  const cleanSummary = cleanPhrase(summary);
  const cleanMsg = cleanPhrase(rawMessageText);
  return FEELING_TEXT_RE.test(cleanMsg) || FEELING_TEXT_RE.test(cleanSummary);
}

/**
 * 判断记忆类别是否为可独立发生多次的健康/经期事件。
 */
export function isHealthKind(kind: MemoryKind | string | undefined): boolean {
  return kind === 'period' || kind === 'illness' || kind === 'symptom';
}

export function isHealthMemory(entry: Pick<MemoryEntry, 'kind'>): boolean {
  return isHealthKind(entry.kind);
}

/**
 * 裁决单条候选记忆的主体归属与直接入档资格：
 * - 她的 6 大专属板块严禁混入男方自述（`about === 'me'` 或男方无显式 `her` 标记一律返回 `null` 丢弃）；
 * - 男方在聊天中复述/备忘她的属性（`speaker === '我' && about === 'her'`）强制降级为 `direct: false` 进入待确认；
 * - 关系共创板块中，男方承诺与沟通改进进入 `todos`。
 */
export function resolveMemoryOwnership(
  section: ProfileSectionKey,
  proposal: ExtractedFactProposal,
  message: Pick<ChatMessage, 'speaker'>,
): { speaker: Speaker; about: MemoryAbout; direct: boolean } | null {
  const srcSpeaker = message.speaker;
  const rawAbout = proposal.about;

  if (isHerExclusiveSection(section)) {
    if (rawAbout === 'me') return null;
    if (rawAbout === 'other') {
      // 她亲口聊起闺蜜/家人但被模型误标为 other 时，仅在社交圈板块降级为待确认保留。
      if (srcSpeaker === '她' && section === 'circle') {
        return { speaker: '她', about: 'her', direct: false };
      }
      return null;
    }
    if (srcSpeaker === '我') {
      if (rawAbout === 'her') {
        return { speaker: '她', about: 'her', direct: false };
      }
      return null;
    }
    return {
      speaker: '她',
      about: 'her',
      direct: (rawAbout === undefined || rawAbout === 'her') && proposal.clear === true,
    };
  }

  if (rawAbout === 'other') return null;
  if (section !== 'todos' && rawAbout === 'me') return null;
  const targetSpeaker: Speaker = section === 'todos' ? '我' : '她';
  return {
    speaker: targetSpeaker,
    about: 'us',
    direct: proposal.clear === true,
  };
}

/**
 * 标准化模型提取出的记忆字段，统一饮食喜恶主宾语序与板块映射。
 */
export function normalizeProposalFields(
  proposal: ExtractedFactProposal,
  message: ChatMessage,
): {
  kind: MemoryKind;
  section: ProfileSectionKey;
  slot: string;
  item: string;
  meaning: string;
  summary: string;
  mergeMode?: MergeMode;
  startedOn?: string;
} {
  const rawSlot = str(proposal.slot).trim();
  const summary = str(proposal.summary).trim();
  const plain = cleanPhrase(summary);
  const rawMsgText = message.authored ?? message.text;

  let kind: MemoryKind = MEMORY_KINDS.includes(proposal.kind as MemoryKind)
    ? (proposal.kind as MemoryKind)
    : 'fact';

  if (!isHealthKind(kind) && isFeelingExpression(plain, rawMsgText)) {
    kind = 'feeling';
  }

  let meaning = cleanPhrase(proposal.meaning ?? plain) || plain;
  let item = rawSlot;

  if (kind === 'period') item = '经期';
  if (kind === 'symptom' || kind === 'illness') {
    if (plain in HEALTH_WORD_KIND_MAP) item = plain;
    if (item === '头疼') item = '头痛';
    if (item === '发热') item = '发烧';
    if (item === '疾病' || item === '症状') item = meaning;
  }

  let section: ProfileSectionKey = isHealthKind(kind)
    ? 'health'
    : getSectionDef(proposal.section).key;

  // 饮食喜恶简单句统一主宾语序，确保“我不吃香菜”与“香菜我也不吃”识别为同一事项 `香菜`，并自动对齐喜好/忌口板块。
  if (section === 'likes' || section === 'dislikes') {
    const normalMatch = /^我?(?:现在)?(不吃|吃)([\u4e00-\u9fff]{1,8}?)(?:了)?$/.exec(
      meaning,
    );
    const reversedMatch = /^([\u4e00-\u9fff]{1,8})我也?(不吃|吃)$/.exec(meaning);
    if (normalMatch || reversedMatch) {
      const action = normalMatch ? normalMatch[1] : reversedMatch![2];
      const food = normalMatch ? normalMatch[2] : reversedMatch![1];
      item = food;
      meaning = `${action}${food}`;
      section = action === '不吃' ? 'dislikes' : 'likes';
    }
  }

  const secDef = getSectionDef(section);
  // 待办清单与哄人指南按具体语义区分事项，避免多条不同待办因共用“沟通方式”槽位而误判互斥冲突。
  if (secDef.layout === 'checklist' || secDef.layout === 'guide') {
    item = meaning;
  }

  return {
    kind,
    section,
    slot: rawSlot || (secDef.suggestedSlots[0] ?? '记录'),
    item: item || rawSlot || '记录',
    meaning,
    summary,
    ...(proposal.mergeMode && MERGE_MODES.includes(proposal.mergeMode)
      ? { mergeMode: proposal.mergeMode }
      : {}),
    ...(proposal.startedOn && isValidCalendarDate(proposal.startedOn)
      ? { startedOn: proposal.startedOn }
      : {}),
  };
}

/**
 * 将同一可聚合槽位的新增偏好去重合并为自然紧凑的中文短语（如“满天星和玫瑰” + “郁金香” -> “满天星和玫瑰，郁金香”）。
 */
export function mergeSlotValues(existing: string, addition: string): string {
  const base = existing.trim();
  const extra = addition.trim();
  if (!base) return extra;
  if (!extra || base.includes(extra)) return base;
  if (extra.includes(base)) return extra;

  const splitter = /[，,、；;]+/;
  const parts: string[] = [];
  for (const token of [...base.split(splitter), ...extra.split(splitter)]) {
    const cleaned = cleanPhrase(token);
    if (cleaned && !parts.includes(cleaned)) {
      parts.push(cleaned);
    }
  }
  return parts.join('，');
}

/**
 * 判断两条记忆是否指向同一个具体事项：
 * - `likes` 与 `dislikes` 之间共享同一 `item`（如从“不吃香菜”变为“吃香菜”），准确捕获前后矛盾；
 * - 其余板块要求 `speaker`、`kind`、`section` 与 `item` 均一致。
 */
export function sameMemoryMatter(
  a: Pick<MemoryEntry, 'speaker' | 'kind' | 'section' | 'item' | 'slot'>,
  b: Pick<MemoryEntry, 'speaker' | 'kind' | 'section' | 'item' | 'slot'>,
): boolean {
  if (a.speaker !== b.speaker) return false;
  if ((a.kind || 'fact') !== (b.kind || 'fact')) return false;
  const bothTaste =
    (a.section === 'likes' || a.section === 'dislikes') &&
    (b.section === 'likes' || b.section === 'dislikes');
  if (!bothTaste && a.section !== b.section) return false;
  return (a.item || a.slot) === (b.item || b.slot);
}

/**
 * 比较两条聊天证据的先后顺序；时间相同或缺失时按稳定消息 ID 字典序打破平局，保证结果不受并发返回顺序影响。
 */
export function compareEvidence(
  a: Pick<ChatMessage, 'id' | 'time'>,
  b: Pick<ChatMessage, 'id' | 'time'>,
): number {
  const at = a.time ? Date.parse(a.time) : Number.NaN;
  const bt = b.time ? Date.parse(b.time) : Number.NaN;
  const aValid = !Number.isNaN(at);
  const bValid = !Number.isNaN(bt);
  if (!aValid && !bValid) return a.id.localeCompare(b.id);
  if (!aValid) return -1;
  if (!bValid) return 1;
  if (at !== bt) return at - bt;
  return a.id.localeCompare(b.id);
}

/**
 * 查找多选待确认列表中是否存在同一事项但语义互斥的冲突项（阻止用户一次性同时勾选采用“吃香菜”和“不吃香菜”）。
 */
export function findReviewSelectionConflict(
  items: ReadonlyArray<MemoryEntry>,
): string | null {
  const seen = new Map<string, MemoryEntry>();
  for (const f of items) {
    if (isHealthMemory(f)) continue;
    const groupKey =
      f.section === 'likes' || f.section === 'dislikes' ? 'taste' : f.section;
    const itemKey = f.item || f.slot;
    const composite = `${f.speaker}::${groupKey}::${itemKey}`;
    const prev = seen.get(composite);
    if (prev && (prev.meaning || prev.summary) !== (f.meaning || f.summary)) {
      const title = getSectionDef(f.section).title;
      return `${title} · ${itemKey}：“${prev.summary}”与“${f.summary}”前后矛盾，请只选其中一条采用，或逐条合并。`;
    }
    seen.set(composite, f);
  }
  return null;
}

/**
 * 将一批候选记忆归并到当前人物现有记忆库中（纯内存计算，由仓储层在单一事务内原子提交）：
 * 完整覆盖普通事实同义更新、可聚合偏好追加、互斥冲突转待确认，以及健康经期事件续接。
 */
export function reconcileProposalsIntoMemories(params: {
  selectedMessages: ReadonlyArray<ChatMessage>;
  proposals: ReadonlyArray<ExtractedFactProposal>;
  existingMemories: ReadonlyArray<MemoryEntry>;
  lookupMessage: (id: string) => ChatMessage | undefined;
  findPriorMessageInChat: (msg: ChatMessage) => ChatMessage | undefined;
}): {
  updatedMemories: MemoryEntry[];
  savedDelta: number;
  pendingDelta: number;
} {
  const {
    selectedMessages,
    proposals,
    existingMemories,
    lookupMessage,
    findPriorMessageInChat,
  } = params;

  const allowed = new Map<string, ChatMessage>(
    selectedMessages.map((m) => [m.id, m]),
  );
  const memoryMap = new Map<string, MemoryEntry>(
    existingMemories.map((f) => [f.id, f]),
  );
  const changedIds = new Set<string>();
  let savedDelta = 0;
  let pendingDelta = 0;

  const latestMessageOf = (entry: MemoryEntry): ChatMessage | undefined => {
    const valid = entry.sources
      .map((id) => lookupMessage(id))
      .filter((m): m is ChatMessage => m !== undefined);
    if (valid.length === 0) return undefined;
    return valid.reduce((acc, cur) =>
      compareEvidence(acc, cur) >= 0 ? acc : cur,
    );
  };

  const mergeSourceIds = (rawIds: ReadonlyArray<string>): string[] => {
    const unique = new Map<string, ChatMessage>();
    for (const id of rawIds) {
      if (!id) continue;
      const m = lookupMessage(id);
      if (m) unique.set(id, m);
    }
    return Array.from(unique.values())
      .sort((a, b) => compareEvidence(b, a))
      .slice(0, 8)
      .map((m) => m.id);
  };

  // 按原话发言时间正序处理，确保同一幕内“先说旧偏好、后改口”或健康事件续述顺序恒定准确。
  const orderedProposals = proposals
    .map((p, idx) => ({ p, idx, msg: allowed.get(p.source) }))
    .filter((item): item is { p: ExtractedFactProposal; idx: number; msg: ChatMessage } =>
      Boolean(item.msg),
    )
    .sort((a, b) => {
      const cmp = compareEvidence(a.msg, b.msg);
      return cmp !== 0 ? cmp : a.idx - b.idx;
    });

  for (const { p, msg } of orderedProposals) {
    if (msg.isShare) continue;
    if (!str(p.summary).trim() || !str(p.slot).trim()) continue;
    if (
      p.quote !== undefined &&
      (!p.quote.trim() || !(msg.authored ?? msg.text).includes(p.quote))
    ) {
      continue;
    }

    const fields = normalizeProposalFields(p, msg);
    if (fields.kind === 'feeling') continue;

    const ownership = resolveMemoryOwnership(fields.section, p, msg);
    if (!ownership) continue;

    // 已被人工锁定或明确忽略过的原话不再因重新整理而复活。
    const allCurrent = Array.from(memoryMap.values());
    if (
      allCurrent.some(
        (f) =>
          f.locked &&
          (f.sources.includes(msg.id) ||
            (f.reviewedSources ?? []).includes(msg.id)),
      )
    ) {
      continue;
    }

    const candidateBase: Omit<MemoryEntry, 'id' | 'status'> = {
      speaker: ownership.speaker,
      about: ownership.about,
      section: fields.section,
      slot: fields.slot,
      item: fields.item,
      meaning: fields.meaning,
      summary: fields.summary,
      kind: fields.kind,
      sources: [msg.id],
      direct: ownership.direct,
      locked: false,
      ...(getSectionDef(fields.section).layout === 'checklist'
        ? { done: false }
        : {}),
      ...(fields.mergeMode ? { mergeMode: fields.mergeMode } : {}),
      ...(fields.startedOn ? { startedOn: fields.startedOn } : {}),
    };

    const same = allCurrent.filter((f) => sameMemoryMatter(f, candidateBase));
    if (
      same.some(
        (f) =>
          f.sources.includes(msg.id) ||
          (f.eventSources ?? []).includes(msg.id),
      )
    ) {
      continue;
    }

    const existedBefore = new Set(memoryMap.keys());
    const resolvedEntry = isHealthKind(candidateBase.kind)
      ? archiveHealthEvent({
          candidate: candidateBase,
          msg,
          relation: p.episode ?? 'unspecified',
          same,
          linkedSource: msg.replyToId || p.continuesSource || undefined,
          latestMessageOf,
          findPriorMessageInChat,
        })
      : archiveNormalFact({
          candidate: candidateBase,
          msg,
          same,
          latestMessageOf,
          mergeSourceIds,
        });

    if (!resolvedEntry) continue;
    if (!existedBefore.has(resolvedEntry.id)) {
      if (resolvedEntry.status === 'saved') savedDelta += 1;
      if (resolvedEntry.status === 'pending') pendingDelta += 1;
    }
    memoryMap.set(resolvedEntry.id, resolvedEntry);
    changedIds.add(resolvedEntry.id);
  }

  return {
    updatedMemories: Array.from(changedIds).map((id) => memoryMap.get(id)!),
    savedDelta,
    pendingDelta,
  };
}

function archiveNormalFact(params: {
  candidate: Omit<MemoryEntry, 'id' | 'status'>;
  msg: ChatMessage;
  same: ReadonlyArray<MemoryEntry>;
  latestMessageOf: (entry: MemoryEntry) => ChatMessage | undefined;
  mergeSourceIds: (ids: ReadonlyArray<string>) => string[];
}): MemoryEntry | null {
  const { candidate, msg, same, latestMessageOf, mergeSourceIds } = params;
  const direct = candidate.direct;
  const equal = same.filter(
    (f) => (f.meaning || f.summary) === candidate.meaning,
  );

  if (equal.some((f) => f.status === 'ignored' && f.direct === direct)) {
    return null;
  }

  const match = direct
    ? equal.find((f) => f.status !== 'past' && f.direct === direct)
    : undefined;
  if (match) {
    const prior = latestMessageOf(match);
    if (prior && compareEvidence(msg, prior) <= 0) {
      return null;
    }
    if (match.locked) {
      return {
        ...match,
        reviewedSources: match.reviewedSources ?? match.sources,
        sources: [msg.id],
      };
    }
    return {
      ...match,
      ...candidate,
      id: match.id,
      status: match.status,
    };
  }

  // 可聚合板块（喜好 / 忌口 / 社交圈）在模型标记 append 时支持自动追加或生成建议合并项。
  const savedSameSection = same.filter(
    (f) => f.status === 'saved' && f.section === candidate.section,
  );
  if (
    savedSameSection.length === 1 &&
    isAggregatableSection(candidate.section) &&
    candidate.mergeMode === 'append'
  ) {
    const target = savedSameSection[0];
    if (direct && !target.locked) {
      const combined = mergeSlotValues(target.summary, candidate.summary);
      return {
        ...target,
        summary: combined,
        meaning: combined,
        sources: mergeSourceIds([...target.sources, msg.id]),
      };
    }
    return {
      ...candidate,
      id: uid(),
      status: 'pending',
      suggestedAction: 'append',
      targetId: target.id,
    };
  }

  // 若旧说法早已被覆盖为 past，导入更早的历史聊天片段时不再倒退复活旧说法。
  if (
    equal.some((f) => f.status === 'past') &&
    same.some((f) => {
      if (f.status !== 'saved') return false;
      const latest = latestMessageOf(f);
      return Boolean(latest && compareEvidence(msg, latest) <= 0);
    })
  ) {
    return null;
  }

  const conflictTarget = same.find((f) => f.status === 'saved');
  const hasConflict = Boolean(conflictTarget);

  return {
    ...candidate,
    id: uid(),
    status: direct && !hasConflict ? 'saved' : 'pending',
    ...(conflictTarget
      ? {
          targetId: conflictTarget.id,
          suggestedAction:
            isAggregatableSection(candidate.section) &&
            conflictTarget.section === candidate.section
              ? 'append'
              : 'replace',
        }
      : {}),
  };
}

function archiveHealthEvent(params: {
  candidate: Omit<MemoryEntry, 'id' | 'status'>;
  msg: ChatMessage;
  relation: EpisodeRelation;
  same: ReadonlyArray<MemoryEntry>;
  linkedSource?: string;
  latestMessageOf: (entry: MemoryEntry) => ChatMessage | undefined;
  findPriorMessageInChat: (msg: ChatMessage) => ChatMessage | undefined;
}): MemoryEntry | null {
  const {
    candidate,
    msg,
    relation,
    same,
    linkedSource,
    latestMessageOf,
    findPriorMessageInChat,
  } = params;

  const direct = candidate.direct;
  const start = candidate.startedOn;
  const known = same.filter((f) => f.direct !== false && f.status !== 'past');
  const saved = known.filter((f) => f.status === 'saved');
  let match: MemoryEntry | undefined;

  if (direct && relation !== 'separate') {
    const linked = known.filter(
      (f) =>
        linkedSource !== undefined &&
        relation === 'continuing' &&
        ((f.eventSources ?? []).includes(linkedSource) ||
          f.sources.includes(linkedSource) ||
          (f.reviewedSources ?? []).includes(linkedSource)) &&
        (!start || !f.startedOn || start === f.startedOn),
    );
    const anchored =
      linked.length > 0
        ? linked
        : known.filter((f) => Boolean(start) && start === f.startedOn);
    if (anchored.length === 1) {
      match = anchored[0];
    }

    if (!match && relation === 'continuing' && !linkedSource && !start && msg.time) {
      const priorId = findPriorMessageInChat(msg)?.id;
      if (priorId) {
        const earlier = known.filter(
          (f) =>
            f.sources.includes(priorId) ||
            (f.eventSources ?? []).includes(priorId),
        );
        if (earlier.length === 1) match = earlier[0];
      }
    }

    if (!match && relation === 'new' && saved.length === 1 && known.length === 1) {
      const later = saved[0];
      const latestOfLater = latestMessageOf(later);
      if (
        later.relation === 'continuing' &&
        !later.startedOn &&
        latestOfLater &&
        findPriorMessageInChat(latestOfLater)?.id === msg.id
      ) {
        match = later;
      }
    }
  }

  if (match) {
    if (match.status === 'ignored') return null;
    const priorLatest = latestMessageOf(match);
    const isNewer = !priorLatest || compareEvidence(msg, priorLatest) > 0;
    const mergedEventSources = Array.from(
      new Set([...(match.eventSources ?? []), ...match.sources, msg.id]),
    );
    return {
      ...match,
      ...(isNewer && !match.locked ? candidate : {}),
      id: match.id,
      status: match.status,
      eventSources: mergedEventSources,
      ...(isNewer && match.locked
        ? {
            reviewedSources: match.reviewedSources ?? match.sources,
            sources: [msg.id],
          }
        : {}),
      ...(start ? { startedOn: start } : {}),
      ...(relation === 'new' &&
      match.relation !== 'new' &&
      match.relation !== 'separate'
        ? { relation }
        : {}),
    };
  }

  const isNewDate = Boolean(start) && known.every((f) => f.startedOn !== start);
  const independent =
    relation === 'separate' ||
    (relation === 'new' && (!start || isNewDate)) ||
    (isNewDate && known.every((f) => Boolean(f.startedOn)));

  return {
    ...candidate,
    id: uid(),
    relation,
    status: direct && (known.length === 0 || independent) ? 'saved' : 'pending',
  };
}
