import { getSectionDef } from './sections';
import {
  AiMemoryAction,
  ChatMessage,
  ExtractedFactProposal,
  MemoryAbout,
  MemoryEntry,
  MemoryKind,
  ProfileSectionKey,
  Speaker,
} from './types';
import { isValidCalendarDate, str, uid } from './utils';

/**
 * 允许写入持久化档案的合法记忆类型枚举。
 */
export const MEMORY_KINDS: ReadonlyArray<MemoryKind> = [
  'fact',
  'period',
  'illness',
  'symptom',
];

/**
 * AI 针对每条提炼结果可下达的显式入档操作指令。
 */
export const AI_MEMORY_ACTIONS: ReadonlyArray<AiMemoryAction> = [
  'save',
  'append',
  'update',
  'pending',
];

/**
 * 判断记忆类别是否属于健康事件（经期 / 疾病 / 症状），仅用于 UI 分区与事件溯源字段选择。
 */
export function isHealthKind(kind: MemoryKind | string | undefined): boolean {
  return kind === 'period' || kind === 'illness' || kind === 'symptom';
}

/**
 * 判断已保存记忆是否为健康事件类型。
 */
export function isHealthMemory(entry: Pick<MemoryEntry, 'kind'>): boolean {
  return isHealthKind(entry.kind);
}

/**
 * 比较两条聊天证据的先后顺序；时间相同或缺失时按稳定消息 ID 字典序打破平局。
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
 * 供待确认工作台在用户手动点击「合并追加」时将两条摘要拼接去重。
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
    const cleaned = token.trim().replace(/[。！!]+$/, '').trim();
    if (cleaned && !parts.includes(cleaned)) {
      parts.push(cleaned);
    }
  }
  return parts.join('，');
}

/**
 * 在待确认多选批量采用前做纯外键防冲突检查：
 * 若用户同时勾选了两条指向同一个 `targetId` 的不同替换提议，阻止一次性盲目覆盖。
 */
export function findReviewSelectionConflict(
  items: ReadonlyArray<MemoryEntry>,
): string | null {
  const seenTargets = new Map<string, MemoryEntry>();
  for (const entry of items) {
    if (!entry.targetId) continue;
    const prev = seenTargets.get(entry.targetId);
    if (prev && prev.summary !== entry.summary) {
      const title = getSectionDef(entry.section).title;
      return `${title} · ${entry.slot}：“${prev.summary}”与“${entry.summary}”指向同一已有条目，请只选其一或逐条处理。`;
    }
    seenTargets.set(entry.targetId, entry);
  }
  return null;
}

/**
 * 纯数据执行器（零本地语义规则）：
 * 严格按照 AI 返回的操作指令（`save` / `append` / `update` / `pending`）更新内存记忆集合，
 * 仅执行存储级数据完整性保障（外键校验、人工锁定保护、已忽略原话不复活与幂等去重）。
 */
export function applyAiOperationsToMemories(params: {
  selectedMessages: ReadonlyArray<ChatMessage>;
  proposals: ReadonlyArray<ExtractedFactProposal>;
  existingMemories: ReadonlyArray<MemoryEntry>;
  lookupMessage: (id: string) => ChatMessage | undefined;
}): {
  updatedMemories: MemoryEntry[];
  savedDelta: number;
  pendingDelta: number;
} {
  const { selectedMessages, proposals, existingMemories, lookupMessage } = params;

  const allowedMessages = new Map<string, ChatMessage>(
    selectedMessages.map((m) => [m.id, m]),
  );
  const memoryMap = new Map<string, MemoryEntry>(
    existingMemories.map((f) => [f.id, f]),
  );
  const changedIds = new Set<string>();
  let savedDelta = 0;
  let pendingDelta = 0;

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

  // 按消息时间正序执行 AI 指令，确保同一幕内多条指令落盘顺序确定。
  const ordered = proposals
    .map((p, idx) => ({ p, idx, msg: allowedMessages.get(p.source) }))
    .filter(
      (
        item,
      ): item is { p: ExtractedFactProposal; idx: number; msg: ChatMessage } =>
        Boolean(item.msg),
    )
    .sort((a, b) => {
      const cmp = compareEvidence(a.msg, b.msg);
      return cmp !== 0 ? cmp : a.idx - b.idx;
    });

  for (const { p, msg } of ordered) {
    const slot = str(p.slot).trim();
    const summary = str(p.summary).trim();
    if (!slot || !summary) continue;

    // 数据完整性保护 1：用户手工删除/忽略或已锁定审阅过的原话不再因重跑复活。
    const currentEntries = Array.from(memoryMap.values());
    const alreadyReviewedAndLocked = currentEntries.some(
      (f) =>
        f.locked &&
        (f.status === 'ignored' || f.status === 'saved') &&
        ((f.reviewedSources ?? []).includes(msg.id) ||
          (f.status === 'ignored' && f.sources.includes(msg.id))),
    );
    if (alreadyReviewedAndLocked) continue;

    const kind: MemoryKind = MEMORY_KINDS.includes(p.kind as MemoryKind)
      ? (p.kind as MemoryKind)
      : 'fact';
    const section: ProfileSectionKey = isHealthKind(kind)
      ? 'health'
      : getSectionDef(p.section).key;
    const secDef = getSectionDef(section);
    const about: MemoryAbout =
      p.about === 'her' || p.about === 'us'
        ? p.about
        : secDef.herExclusive
          ? 'her'
          : 'us';
    const speaker: Speaker = section === 'todos' ? '我' : '她';
    const itemKey =
      secDef.layout === 'checklist' || secDef.layout === 'guide'
        ? summary
        : slot;
    const validStartedOn =
      p.startedOn && isValidCalendarDate(p.startedOn) ? p.startedOn : undefined;

    const action: AiMemoryAction = AI_MEMORY_ACTIONS.includes(p.action)
      ? p.action
      : 'save';
    const target =
      p.targetId && memoryMap.get(p.targetId)?.status === 'saved'
        ? memoryMap.get(p.targetId)
        : undefined;

    // 执行分支 A：AI 指示追加或更新指定已有条目。
    if ((action === 'append' || action === 'update') && target) {
      // 数据完整性保护 2：同一条原话不重复写入同一条记忆。
      if (
        target.sources.includes(msg.id) ||
        (target.eventSources ?? []).includes(msg.id)
      ) {
        continue;
      }

      // 数据完整性保护 3：用户手工锁定的档案不静默覆写文案，转为挂靠 targetId 的待确认条目。
      if (target.locked) {
        const pendingEntry: MemoryEntry = {
          id: uid(),
          speaker,
          about,
          section,
          slot,
          item: itemKey,
          meaning: summary,
          summary,
          kind,
          status: 'pending',
          sources: [msg.id],
          direct: false,
          locked: false,
          targetId: target.id,
          suggestedAction:
            p.suggestedAction ?? (action === 'append' ? 'append' : 'replace'),
          ...(secDef.layout === 'checklist' ? { done: false } : {}),
          ...(validStartedOn ? { startedOn: validStartedOn } : {}),
        };
        memoryMap.set(pendingEntry.id, pendingEntry);
        changedIds.add(pendingEntry.id);
        pendingDelta += 1;
        continue;
      }

      // append 为并列补充，保留多条原话证据；update 为状态刷新/延续，sources 指向最新原话（健康事件全历程存入 eventSources）。
      const nextSources =
        action === 'update'
          ? [msg.id]
          : mergeSourceIds([...target.sources, msg.id]);
      const nextEventSources = isHealthKind(kind)
        ? Array.from(
            new Set([...(target.eventSources ?? []), ...target.sources, msg.id]),
          )
        : target.eventSources;

      const updated: MemoryEntry = {
        ...target,
        section,
        slot,
        item: itemKey,
        summary,
        meaning: summary,
        kind,
        sources: nextSources,
        ...(nextEventSources ? { eventSources: nextEventSources } : {}),
        ...(validStartedOn ? { startedOn: validStartedOn } : {}),
      };
      memoryMap.set(updated.id, updated);
      changedIds.add(updated.id);
      continue;
    }

    // 数据完整性保护 2（新建幂等）：同一条原话在同板块同槽位同摘要下不重复新建。
    const duplicate = currentEntries.some(
      (f) =>
        f.status !== 'past' &&
        f.section === section &&
        f.slot === slot &&
        f.summary === summary &&
        f.sources.includes(msg.id),
    );
    if (duplicate) continue;

    // 执行分支 B：AI 指示直接入档或进入待确认（当 append/update 未命中有效目标时也落入此分支）。
    const status = action === 'pending' ? 'pending' : 'saved';
    const created: MemoryEntry = {
      id: uid(),
      speaker,
      about,
      section,
      slot,
      item: itemKey,
      meaning: summary,
      summary,
      kind,
      status,
      sources: [msg.id],
      direct: status === 'saved',
      locked: false,
      ...(secDef.layout === 'checklist' ? { done: false } : {}),
      ...(validStartedOn ? { startedOn: validStartedOn } : {}),
      ...(status === 'pending' && target
        ? {
            targetId: target.id,
            suggestedAction: p.suggestedAction ?? 'replace',
          }
        : {}),
    };

    memoryMap.set(created.id, created);
    changedIds.add(created.id);
    if (status === 'saved') savedDelta += 1;
    else pendingDelta += 1;
  }

  return {
    updatedMemories: Array.from(changedIds).map((id) => memoryMap.get(id)!),
    savedDelta,
    pendingDelta,
  };
}
