import { create } from 'zustand';
import {
  applyAiOperationsToMemories,
  compareEvidence,
  findReviewSelectionConflict,
  isHealthMemory,
  mergeSlotValues,
} from '@/domain/memoryExecutor';
import { createManualMessage } from '@/domain/importers';
import { BUILTIN_PERSONAS, getSectionDef } from '@/domain/sections';
import {
  ChatMessage,
  ExtractedFactProposal,
  MemoryEntry,
  MemoryKind,
  OrganizeCheckpoint,
  PersonProfile,
  ProfileSectionKey,
  ReplyDraft,
  ReplyPersona,
  SessionMapping,
  Speaker,
} from '@/domain/types';
import { str, uid } from '@/domain/utils';
import {
  createDefaultStorageBackend,
  PersistedRecord,
  StorageBackend,
} from './storageBackend';

const GLOBAL_SCOPE = '';

const DEFAULT_REPLY_DRAFT: ReplyDraft = {
  personaId: 'warm',
  sceneKey: 'auto',
  autoProfile: true,
  autoRecent: true,
  contextMessageIds: [],
  extraMemoryIds: [],
  input: '',
  notes: '',
  options: [],
  generatedFor: '',
};

/**
 * 核心手帐仓储引擎（`JournalEngine`）：
 * 封装全部事务级读写、幂等消息导入、记忆冲突裁决、Checklist 交互与 4 级安全清理，
 * 可在纯单元测试中独立实例化，也可挂载到全局 Zustand 响应式状态供 React Native 视图订阅。
 */
export class JournalEngine {
  private state = new Map<string, Map<string, Map<string, unknown>>>();
  private orderedMessagesCache = new Map<string, ReadonlyArray<ChatMessage>>();
  private chatTimelineCache = new Map<string, Map<string, ChatMessage[]>>();
  private queue: Promise<void> = Promise.resolve();
  private readonly listeners = new Set<() => void>();
  public revision = 0;

  private constructor(public readonly backend: StorageBackend) {}

  /**
   * 打开并恢复手帐引擎；首次启动时自动初始化内置三大沟通人设。
   */
  static async open(customBackend?: StorageBackend): Promise<JournalEngine> {
    const backend = customBackend ?? (await createDefaultStorageBackend());
    const engine = new JournalEngine(backend);
    const records = await backend.loadAll();
    for (const r of records) {
      engine.applyInMemory(r.scope, r.kind, r.id, r.data);
    }
    if (engine.getPersonas().length === 0) {
      await engine.commitBatch({
        upserts: BUILTIN_PERSONAS.map((p) => ({
          scope: GLOBAL_SCOPE,
          kind: 'persona',
          id: p.id,
          data: { ...p },
        })),
      });
    }
    return engine;
  }

  /**
   * 订阅手帐数据变更，供 UI 层触发轻量刷新。
   */
  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private notify(): void {
    this.revision += 1;
    for (const fn of this.listeners) fn();
  }

  private applyInMemory(
    scope: string,
    kind: string,
    id: string,
    data: unknown,
  ): void {
    let scopeMap = this.state.get(scope);
    if (!scopeMap) {
      scopeMap = new Map();
      this.state.set(scope, scopeMap);
    }
    let kindMap = scopeMap.get(kind);
    if (!kindMap) {
      kindMap = new Map();
      scopeMap.set(kind, kindMap);
    }
    kindMap.set(id, data);
    if (kind === 'message') {
      this.invalidateMessageCache(scope);
    }
  }

  private invalidateMessageCache(personId: string): void {
    this.orderedMessagesCache.delete(personId);
    this.chatTimelineCache.delete(personId);
  }

  private enqueue<T>(work: () => Promise<T>): Promise<T> {
    const next = this.queue.then(work);
    this.queue = next.then(
      () => undefined,
      () => undefined,
    );
    return next;
  }

  private async commitBatch(params: {
    upserts: ReadonlyArray<PersistedRecord>;
    deletes?: ReadonlyArray<{ scope: string; kind: string; id: string }>;
    replaceAll?: boolean;
  }): Promise<void> {
    await this.backend.commitBatch(params);
    if (params.replaceAll) {
      this.state.clear();
      this.orderedMessagesCache.clear();
      this.chatTimelineCache.clear();
    }
    for (const u of params.upserts) {
      this.applyInMemory(u.scope, u.kind, u.id, u.data);
    }
    for (const d of params.deletes ?? []) {
      this.state.get(d.scope)?.get(d.kind)?.delete(d.id);
      if (d.kind === 'message') {
        this.invalidateMessageCache(d.scope);
      }
    }
    this.notify();
  }

  // ---------------------------------------------------------------------------
  // 只读查询接口
  // ---------------------------------------------------------------------------

  getRecord<T>(scope: string, kind: string, id: string): T | undefined {
    return this.state.get(scope)?.get(kind)?.get(id) as T | undefined;
  }

  getRows<T>(scope: string, kind: string): T[] {
    const map = this.state.get(scope)?.get(kind);
    return map ? (Array.from(map.values()) as T[]) : [];
  }

  get currentPersonId(): string {
    const doc = this.getRecord<{ id: string; value: string }>(
      GLOBAL_SCOPE,
      'setting',
      'current',
    );
    const savedId = str(doc?.value);
    if (savedId && this.getPerson(savedId)) return savedId;
    return this.getPeople()[0]?.id ?? '';
  }

  getPeople(): PersonProfile[] {
    return this.getRows<PersonProfile>(GLOBAL_SCOPE, 'person');
  }

  getPerson(personId: string): PersonProfile | undefined {
    return this.getRecord<PersonProfile>(GLOBAL_SCOPE, 'person', personId);
  }

  getPersonas(): ReplyPersona[] {
    return this.getRows<ReplyPersona>(GLOBAL_SCOPE, 'persona');
  }

  getSessionMapping(mappingKey: string): SessionMapping | undefined {
    return this.getRecord<SessionMapping>(GLOBAL_SCOPE, 'mapping', mappingKey);
  }

  getMemories(personId: string): MemoryEntry[] {
    return this.getRows<MemoryEntry>(personId, 'memory');
  }

  getMemory(personId: string, memoryId: string): MemoryEntry | undefined {
    return this.getRecord<MemoryEntry>(personId, 'memory', memoryId);
  }

  getMessage(personId: string, messageId: string): ChatMessage | undefined {
    return this.getRecord<ChatMessage>(personId, 'message', messageId);
  }

  /**
   * 返回按真实发言时间升序稳定排列的原话只读缓存。
   */
  getOrderedMessages(personId: string): ReadonlyArray<ChatMessage> {
    const cached = this.orderedMessagesCache.get(personId);
    if (cached) return cached;
    const indexed = this.getRows<ChatMessage>(personId, 'message').map(
      (msg, idx) => ({ msg, idx }),
    );
    indexed.sort((a, b) => {
      const byTime = a.msg.time.localeCompare(b.msg.time);
      return byTime !== 0 ? byTime : a.idx - b.idx;
    });
    const frozen = Object.freeze(indexed.map((x) => x.msg));
    this.orderedMessagesCache.set(personId, frozen);
    return frozen;
  }

  /**
   * 读取某人物已被 AI 分幕整理过的原话 ID 集合。
   */
  getOrganizedMessageIds(personId: string): Set<string> {
    const meta = this.getRecord<{ id: string; ids: string[] }>(
      personId,
      'meta',
      'organized',
    );
    return new Set(Array.isArray(meta?.ids) ? meta.ids.map(str) : []);
  }

  /**
   * 返回尚未经 AI 分幕整理、且非单纯链接分享的原话列表（按时间正序）。
   */
  getUnorganizedMessages(personId: string): ChatMessage[] {
    const done = this.getOrganizedMessageIds(personId);
    return this.getOrderedMessages(personId).filter(
      (m) => !done.has(m.id) && !m.isShare,
    );
  }

  /**
   * 获取当前人物的智能回复草稿（未保存过时返回默认偏好）。
   */
  getReplyDraft(personId: string): ReplyDraft {
    const saved = this.getRecord<Partial<ReplyDraft>>(personId, 'draft', 'reply');
    return { ...DEFAULT_REPLY_DRAFT, ...saved };
  }

  /**
   * 读取当前在途或待恢复的分幕整理检查点。
   */
  get organizeCheckpoint(): OrganizeCheckpoint | null {
    const job = this.getRecord<OrganizeCheckpoint>(
      GLOBAL_SCOPE,
      'setting',
      'organize',
    );
    return job?.attempt ? job : null;
  }

  /**
   * 查找与某条待确认记录关联且当前已生效的已有档案记录（直接依据 AI 标注的 `targetId` 外键，不做本地语义猜测）。
   */
  findConflictingSavedMemory(
    personId: string,
    pending: MemoryEntry,
  ): MemoryEntry | undefined {
    if (!pending.targetId) return undefined;
    const explicit = this.getMemory(personId, pending.targetId);
    return explicit && explicit.status === 'saved' ? explicit : undefined;
  }

  /**
   * 在同一单聊时间线内二分查找某条消息紧邻的前一条消息（用于关联健康续述或回复上下文）。
   */
  findPriorMessageInChat(
    personId: string,
    target: ChatMessage,
  ): ChatMessage | undefined {
    if (!target.time) return undefined;
    let personTimelines = this.chatTimelineCache.get(personId);
    if (!personTimelines) {
      personTimelines = new Map();
      for (const m of this.getRows<ChatMessage>(personId, 'message')) {
        if (!m.time) continue;
        const key = `${m.platform}::${m.chatId}`;
        const arr = personTimelines.get(key) ?? [];
        arr.push(m);
        personTimelines.set(key, arr);
      }
      for (const arr of personTimelines.values()) {
        arr.sort(compareEvidence);
      }
      this.chatTimelineCache.set(personId, personTimelines);
    }

    const timeline = personTimelines.get(`${target.platform}::${target.chatId}`);
    if (!timeline || timeline.length === 0) return undefined;

    let lo = 0;
    let hi = timeline.length;
    while (lo < hi) {
      const mid = (lo + hi) >>> 1;
      if (compareEvidence(timeline[mid], target) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo > 0 ? timeline[lo - 1] : undefined;
  }

  // ---------------------------------------------------------------------------
  // 人物、人设与草稿写操作
  // ---------------------------------------------------------------------------

  /**
   * 初始化唯一人物档案（单人专属约束：本应用仅保存一个人的信息；若已存在档案则原地更新称呼并返回该唯一档案，绝不新增第二个人物）。
   */
  async addPerson(name: string, motto = ''): Promise<PersonProfile> {
    const cleanName = name.trim();
    if (!cleanName) throw new Error('请输入她的名字或昵称。');

    let resultPerson!: PersonProfile;
    await this.enqueue(async () => {
      const existing = this.getPeople()[0];
      // 单人唯一硬门禁：已存在人物时仅更新该唯一档案，不产生第二个人的记录。
      if (existing) {
        resultPerson = {
          ...existing,
          name: cleanName,
          motto: motto.trim() ? motto.trim() : existing.motto,
        };
        await this.commitBatch({
          upserts: [
            {
              scope: GLOBAL_SCOPE,
              kind: 'person',
              id: existing.id,
              data: resultPerson,
            },
            {
              scope: GLOBAL_SCOPE,
              kind: 'setting',
              id: 'current',
              data: { id: 'current', value: existing.id },
            },
          ],
        });
        return;
      }

      resultPerson = {
        id: 'sole-person',
        name: cleanName,
        motto: motto.trim(),
        createdAt: new Date().toISOString(),
      };
      await this.commitBatch({
        upserts: [
          {
            scope: GLOBAL_SCOPE,
            kind: 'person',
            id: resultPerson.id,
            data: resultPerson,
          },
          {
            scope: GLOBAL_SCOPE,
            kind: 'setting',
            id: 'current',
            data: { id: 'current', value: resultPerson.id },
          },
        ],
      });
    });
    return resultPerson;
  }

  /**
   * 修改唯一人物称呼或核心守护备忘引言。
   */
  async updatePerson(
    personId: string,
    patch: { name?: string; motto?: string },
  ): Promise<void> {
    await this.enqueue(async () => {
      const existing = this.getPerson(personId);
      if (!existing) return;
      const updated: PersonProfile = {
        ...existing,
        name:
          patch.name !== undefined && patch.name.trim()
            ? patch.name.trim()
            : existing.name,
        motto: patch.motto !== undefined ? patch.motto.trim() : existing.motto,
      };
      await this.commitBatch({
        upserts: [
          { scope: GLOBAL_SCOPE, kind: 'person', id: personId, data: updated },
        ],
      });
    });
  }

  /**
   * 新增或修改自定义沟通人设。
   */
  async upsertPersona(persona: {
    id?: string;
    name: string;
    instruction: string;
  }): Promise<ReplyPersona> {
    const cleanName = persona.name.trim();
    const cleanInst = persona.instruction.trim();
    if (!cleanName || !cleanInst) {
      throw new Error('请填写人设名称与具体的语气要求。');
    }
    const id = persona.id ?? uid();
    const existing = this.getRecord<ReplyPersona>(GLOBAL_SCOPE, 'persona', id);
    const saved: ReplyPersona = {
      id,
      name: cleanName,
      instruction: cleanInst,
      builtin: existing?.builtin ?? false,
    };
    await this.enqueue(() =>
      this.commitBatch({
        upserts: [{ scope: GLOBAL_SCOPE, kind: 'persona', id, data: saved }],
      }),
    );
    return saved;
  }

  /**
   * 保存指定人物的智能回复工作台草稿（防切页/切后台丢失输入）。
   */
  async saveReplyDraft(
    personId: string,
    patch: Partial<ReplyDraft>,
  ): Promise<void> {
    await this.enqueue(async () => {
      if (!this.getPerson(personId)) return;
      const current = this.getReplyDraft(personId);
      const next: ReplyDraft = { ...current, ...patch };
      await this.commitBatch({
        upserts: [
          {
            scope: personId,
            kind: 'draft',
            id: 'reply',
            data: { id: 'reply', ...next },
          },
        ],
      });
    });
  }

  // ---------------------------------------------------------------------------
  // 活文档手动 CRUD 与 Checklist 勾选
  // ---------------------------------------------------------------------------

  /**
   * 手工新建或编辑一条活文档档案记录，自动打上 `locked: true` 防止后续 AI 整理覆盖。
   */
  async upsertMemory(
    personId: string,
    params: {
      id?: string;
      section: ProfileSectionKey;
      slot: string;
      summary: string;
      speaker?: Speaker;
      done?: boolean;
      startedOn?: string;
      sources?: ReadonlyArray<string>;
    },
  ): Promise<MemoryEntry> {
    let savedEntry!: MemoryEntry;
    await this.enqueue(async () => {
      if (!this.getPerson(personId)) {
        throw new Error('当前人物档案已不存在。');
      }
      const existing = params.id
        ? this.getMemory(personId, params.id)
        : undefined;
      const secDef = getSectionDef(params.section);
      const cleanSlot =
        params.slot.trim() || (secDef.suggestedSlots[0] ?? '记录');
      const cleanSummary = params.summary.trim();
      if (!cleanSummary) {
        throw new Error('请填写具体的档案内容。');
      }
      const kind: MemoryKind =
        params.section === 'health'
          ? cleanSlot === '经期'
            ? 'period'
            : existing?.kind ?? 'symptom'
          : 'fact';

      const contentChanged = Boolean(
        existing &&
          (params.section !== existing.section ||
            cleanSlot !== existing.slot ||
            cleanSummary !== existing.summary),
      );
      const prevLinkedSources = existing
        ? [
            ...(existing.reviewedSources ?? []),
            ...existing.sources,
            ...(existing.eventSources ?? []),
          ]
        : [];
      const hasExplicitSources = params.sources !== undefined;
      // 手动修改已有条目内容且未重新绑定原话时，解绑过时的旧聊天原话并记入 reviewedSources 防止重新提炼复活。
      const nextSources = hasExplicitSources
        ? [...params.sources!]
        : contentChanged
          ? []
          : (existing?.sources ?? []);
      const nextReviewedSources =
        hasExplicitSources || contentChanged
          ? Array.from(new Set(prevLinkedSources))
          : existing?.reviewedSources;
      const cleanStartedOn =
        params.section === 'health' ? params.startedOn?.trim() || undefined : undefined;

      const baseEntry: MemoryEntry = {
        ...existing,
        id: existing?.id ?? uid(),
        speaker:
          existing?.speaker ??
          params.speaker ??
          (params.section === 'todos' ? '我' : '她'),
        about: secDef.herExclusive ? 'her' : 'us',
        section: params.section,
        slot: cleanSlot,
        item:
          secDef.layout === 'checklist' || secDef.layout === 'guide'
            ? cleanSummary
            : cleanSlot,
        meaning: cleanSummary,
        summary: cleanSummary,
        kind,
        sources: nextSources,
        ...(nextReviewedSources && nextReviewedSources.length > 0
          ? { reviewedSources: nextReviewedSources }
          : {}),
        status: 'saved',
        direct: true,
        locked: true,
        manual: existing ? Boolean(existing.manual) || contentChanged : true,
        ...(secDef.layout === 'checklist'
          ? { done: params.done ?? existing?.done ?? false }
          : {}),
        ...(cleanStartedOn ? { startedOn: cleanStartedOn } : {}),
      };
      if (hasExplicitSources || contentChanged) {
        delete (baseEntry as { eventSources?: unknown }).eventSources;
      }
      if (!cleanStartedOn) {
        delete (baseEntry as { startedOn?: unknown }).startedOn;
      }
      savedEntry = baseEntry;

      await this.commitBatch({
        upserts: [
          {
            scope: personId,
            kind: 'memory',
            id: savedEntry.id,
            data: savedEntry,
          },
        ],
      });
    });
    return savedEntry;
  }

  /**
   * 切换「需要改进的点」或「心愿单」条目的打勾完成状态。
   */
  async toggleChecklist(personId: string, memoryId: string): Promise<void> {
    await this.enqueue(async () => {
      const existing = this.getMemory(personId, memoryId);
      if (!existing) return;
      const updated: MemoryEntry = {
        ...existing,
        done: !existing.done,
        locked: true,
      };
      await this.commitBatch({
        upserts: [
          { scope: personId, kind: 'memory', id: memoryId, data: updated },
        ],
      });
    });
  }

  /**
   * 删除单条档案记录：有关联原话的转为 `ignored` 防止重新提炼时死灰复燃，纯手写无源条目直接物理移除。
   */
  async deleteMemory(personId: string, memoryId: string): Promise<void> {
    await this.enqueue(async () => {
      const existing = this.getMemory(personId, memoryId);
      if (!existing) return;

      const draft = this.getReplyDraft(personId);
      const nextExtraIds = draft.extraMemoryIds.filter((id) => id !== memoryId);
      const draftUpserts: PersistedRecord[] =
        nextExtraIds.length !== draft.extraMemoryIds.length
          ? [
              {
                scope: personId,
                kind: 'draft',
                id: 'reply',
                data: { id: 'reply', ...draft, extraMemoryIds: nextExtraIds },
              },
            ]
          : [];

      if (existing.sources.length === 0 || existing.manual) {
        await this.commitBatch({
          upserts: draftUpserts,
          deletes: [{ scope: personId, kind: 'memory', id: memoryId }],
        });
      } else {
        const ignored: MemoryEntry = {
          ...existing,
          status: 'ignored',
          locked: true,
          reviewedSources: Array.from(
            new Set([...(existing.reviewedSources ?? []), ...existing.sources]),
          ),
        };
        await this.commitBatch({
          upserts: [
            { scope: personId, kind: 'memory', id: memoryId, data: ignored },
            ...draftUpserts,
          ],
        });
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 消息幂等导入与分幕提炼归档
  // ---------------------------------------------------------------------------

  /**
   * 幂等批量导入聊天原话：自动跳过已存在的稳定来源 ID，为分享链接自动建立分享卡片索引。
   */
  async importMessages(
    personId: string,
    messages: ReadonlyArray<ChatMessage>,
    options?: {
      mapping?: SessionMapping;
      manualSection?: ProfileSectionKey;
      manualLinks?: Readonly<Record<string, string>>;
    },
  ): Promise<number> {
    let added = 0;
    await this.enqueue(async () => {
      if (!this.getPerson(personId)) {
        throw new Error('当前人物档案已不存在。');
      }
      if (options?.mapping) {
        const prevMap = this.getSessionMapping(options.mapping.id);
        if (prevMap && prevMap.selfAccount !== options.mapping.selfAccount) {
          throw new Error('该会话此前绑定的本人账号不一致，请核对本人账号后再导入。');
        }
      }

      const seen = new Set<string>();
      const upserts: PersistedRecord[] = [];
      const manualLinks = options?.manualLinks ?? {};

      for (const m of messages) {
        if (seen.has(m.id)) continue;
        seen.add(m.id);

        const existing = this.getMessage(personId, m.id);
        if (existing) {
          if (manualLinks[m.id] !== undefined) {
            upserts.push({
              scope: personId,
              kind: 'message',
              id: m.id,
              data: { ...existing, replyToId: manualLinks[m.id] },
            });
          }
          continue;
        }

        const finalMsg: ChatMessage =
          manualLinks[m.id] !== undefined
            ? { ...m, replyToId: manualLinks[m.id] }
            : m;
        upserts.push({
          scope: personId,
          kind: 'message',
          id: finalMsg.id,
          data: finalMsg,
        });
        added += 1;

        if (options?.manualSection) {
          const secDef = getSectionDef(options.manualSection);
          const manualMem: MemoryEntry = {
            id: `manual:${finalMsg.id}`,
            speaker: finalMsg.speaker,
            about: secDef.herExclusive ? 'her' : 'us',
            section: secDef.key,
            slot: '手记',
            item: secDef.layout === 'checklist' ? finalMsg.text : '手记',
            meaning: finalMsg.text,
            summary: finalMsg.text,
            kind: 'fact',
            sources: [finalMsg.id],
            status: 'saved',
            direct: true,
            locked: true,
            manual: true,
            ...(secDef.layout === 'checklist' ? { done: false } : {}),
          };
          upserts.push({
            scope: personId,
            kind: 'memory',
            id: manualMem.id,
            data: manualMem,
          });
        }

        if (finalMsg.isShare) {
          const shareMem: MemoryEntry = {
            id: `share:${finalMsg.id}`,
            speaker: finalMsg.speaker,
            about: 'us',
            section: 'shares',
            slot: '分享',
            item: '分享',
            meaning: finalMsg.title || finalMsg.text,
            summary: finalMsg.title || finalMsg.text,
            kind: 'fact',
            sources: [finalMsg.id],
            status: 'saved',
            direct: true,
            locked: false,
          };
          upserts.push({
            scope: personId,
            kind: 'memory',
            id: shareMem.id,
            data: shareMem,
          });
        }
      }

      if (options?.mapping) {
        upserts.push({
          scope: GLOBAL_SCOPE,
          kind: 'mapping',
          id: options.mapping.id,
          data: options.mapping,
        });
      }

      if (upserts.length > 0) {
        await this.commitBatch({ upserts });
      }
    });
    return added;
  }

  /**
   * 保存或清除分幕断点续传检查点。
   */
  async saveOrganizeCheckpoint(
    next: OrganizeCheckpoint | null,
  ): Promise<void> {
    await this.enqueue(async () => {
      if (!next) {
        await this.commitBatch({
          upserts: [],
          deletes: [{ scope: GLOBAL_SCOPE, kind: 'setting', id: 'organize' }],
        });
      } else {
        await this.commitBatch({
          upserts: [
            {
              scope: GLOBAL_SCOPE,
              kind: 'setting',
              id: 'organize',
              data: next,
            },
          ],
        });
      }
    });
  }

  /**
   * 原子归档单幕 AI 提取结果，并同步更新已整理消息水位与分幕检查点。
   */
  async archiveExtractedBatch(
    personId: string,
    selectedMessages: ReadonlyArray<ChatMessage>,
    proposals: ReadonlyArray<ExtractedFactProposal>,
    options?: {
      markOrganized?: boolean;
      nextCheckpoint?: OrganizeCheckpoint;
    },
  ): Promise<{ saved: number; pending: number }> {
    let savedCount = 0;
    let pendingCount = 0;

    await this.enqueue(async () => {
      const validSelected = selectedMessages.filter((m) =>
        Boolean(this.getMessage(personId, m.id)),
      );
      const { updatedMemories, savedDelta, pendingDelta } =
        applyAiOperationsToMemories({
          selectedMessages: validSelected,
          proposals,
          existingMemories: this.getMemories(personId),
          lookupMessage: (id) => this.getMessage(personId, id),
        });

      savedCount = savedDelta;
      pendingCount = pendingDelta;

      const upserts: PersistedRecord[] = updatedMemories.map((mem) => ({
        scope: personId,
        kind: 'memory',
        id: mem.id,
        data: mem,
      }));

      if (options?.markOrganized !== false && validSelected.length > 0) {
        const doneSet = this.getOrganizedMessageIds(personId);
        for (const m of validSelected) doneSet.add(m.id);
        upserts.push({
          scope: personId,
          kind: 'meta',
          id: 'organized',
          data: { id: 'organized', ids: Array.from(doneSet) },
        });
      }

      if (options?.nextCheckpoint) {
        const patchedCheckpoint: OrganizeCheckpoint = {
          ...options.nextCheckpoint,
          factsAdded: options.nextCheckpoint.factsAdded + savedDelta,
          pendingAdded: options.nextCheckpoint.pendingAdded + pendingDelta,
        };
        upserts.push({
          scope: GLOBAL_SCOPE,
          kind: 'setting',
          id: 'organize',
          data: patchedCheckpoint,
        });
      }

      if (upserts.length > 0) {
        await this.commitBatch({ upserts });
      }
    });

    return { saved: savedCount, pending: pendingCount };
  }

  // ---------------------------------------------------------------------------
  // 待确认对比工作台裁决（采用 / 替换旧值 / 合并追加 / 忽略 / 一键采用无冲突项）
  // ---------------------------------------------------------------------------

  /**
   * 审核单条或批量待确认记录：
   * - `saved`：采用入档（若存在同事项旧记录，自动将旧记录归档为 `past`）；
   * - `append`：将新内容去重合并追加到已有记录中并保留双方聊天证据；
   * - `ignored`：忽略该提议并锁定源句不再重提。
   */
  async reviewMemories(
    personId: string,
    ids: ReadonlyArray<string>,
    action: 'saved' | 'append' | 'ignored',
    edits?: {
      summary?: string;
      section?: ProfileSectionKey;
      slot?: string;
    },
  ): Promise<void> {
    await this.enqueue(async () => {
      const uniqueIds = Array.from(new Set(ids));
      if (uniqueIds.length === 0) return;

      const selected: MemoryEntry[] = [];
      for (const id of uniqueIds) {
        const f = this.getMemory(personId, id);
        if (!f || f.status !== 'pending') {
          throw new Error('所选待确认记录状态已更新，请刷新后重试。');
        }
        selected.push(f);
      }

      if (action === 'saved') {
        const conflictMsg = findReviewSelectionConflict(selected);
        if (conflictMsg) throw new Error(conflictMsg);
      }

      const upserts: PersistedRecord[] = [];
      const deletes: Array<{ scope: string; kind: string; id: string }> = [];
      const savedMap = new Map<string, MemoryEntry>(
        this.getMemories(personId)
          .filter((f) => f.status === 'saved')
          .map((f) => [f.id, f]),
      );

      const latestMsgOf = (entry: MemoryEntry): ChatMessage | undefined => {
        const msgs = entry.sources
          .map((sid) => this.getMessage(personId, sid))
          .filter((m): m is ChatMessage => Boolean(m));
        return msgs.length
          ? msgs.reduce((a, b) => (compareEvidence(a, b) >= 0 ? a : b))
          : undefined;
      };

      const mergeSourceIds = (rawIds: ReadonlyArray<string>): string[] => {
        const unique = new Map<string, ChatMessage>();
        for (const sid of rawIds) {
          const m = this.getMessage(personId, sid);
          if (m) unique.set(sid, m);
        }
        return Array.from(unique.values())
          .sort((a, b) => compareEvidence(b, a))
          .slice(0, 8)
          .map((m) => m.id);
      };

      for (const f of selected) {
        const nextSection = edits?.section ?? f.section;
        const nextSlot = edits?.slot?.trim() || f.slot;
        const nextSummary = edits?.summary?.trim() || f.summary;
        const secDef = getSectionDef(nextSection);

        if (action === 'append') {
          const target = f.targetId ? savedMap.get(f.targetId) : undefined;
          if (target) {
            const mergedText = mergeSlotValues(target.summary, nextSummary);
            const mergedDoc: MemoryEntry = {
              ...target,
              summary: mergedText,
              meaning: mergedText,
              locked: true,
              direct: true,
              sources: mergeSourceIds([...target.sources, ...f.sources]),
              reviewedSources: Array.from(
                new Set([
                  ...(target.reviewedSources ?? []),
                  ...target.sources,
                  ...f.sources,
                ]),
              ),
            };
            upserts.push({
              scope: personId,
              kind: 'memory',
              id: mergedDoc.id,
              data: mergedDoc,
            });
            savedMap.set(mergedDoc.id, mergedDoc);
            deletes.push({ scope: personId, kind: 'memory', id: f.id });
            continue;
          }
        }

        const effectiveStatus = action === 'append' ? 'saved' : action;
        const nextItem =
          secDef.layout === 'checklist' || secDef.layout === 'guide'
            ? nextSummary
            : edits?.slot
              ? nextSlot
              : f.item || nextSlot;

        const probe: MemoryEntry = {
          ...f,
          section: nextSection,
          slot: nextSlot,
          item: nextItem,
        };

        if (effectiveStatus === 'saved' && !isHealthMemory(f) && f.targetId) {
          const oldTarget = savedMap.get(f.targetId);
          if (oldTarget) {
            if (oldTarget.summary === nextSummary && oldTarget.section === nextSection) {
              const latestF = latestMsgOf(f);
              const latestEq = latestMsgOf(oldTarget);
              const useF =
                latestF && (!latestEq || compareEvidence(latestF, latestEq) > 0);
              const mergedEqual: MemoryEntry = {
                ...oldTarget,
                locked: true,
                direct: true,
                sources: useF
                  ? [latestF.id]
                  : latestEq
                    ? [latestEq.id]
                    : oldTarget.sources,
                reviewedSources: Array.from(
                  new Set([
                    ...(oldTarget.reviewedSources ?? []),
                    ...oldTarget.sources,
                    ...f.sources,
                  ]),
                ),
              };
              upserts.push({
                scope: personId,
                kind: 'memory',
                id: mergedEqual.id,
                data: mergedEqual,
              });
              savedMap.set(mergedEqual.id, mergedEqual);
              deletes.push({ scope: personId, kind: 'memory', id: f.id });
              continue;
            }

            // 覆盖旧说法：将 AI 关联的旧记录平滑转为历史 `past`。
            savedMap.delete(oldTarget.id);
            const pastDoc: MemoryEntry = {
              ...oldTarget,
              status: 'past',
              locked: true,
            };
            upserts.push({
              scope: personId,
              kind: 'memory',
              id: oldTarget.id,
              data: pastDoc,
            });
          }
        }

        const finalized: MemoryEntry = {
          ...probe,
          status: effectiveStatus,
          locked: true,
          direct: effectiveStatus === 'saved' ? true : f.direct,
          summary: nextSummary,
          meaning: nextSummary,
          reviewedSources: Array.from(
            new Set([...(f.reviewedSources ?? []), ...f.sources]),
          ),
          ...(secDef.layout === 'checklist' ? { done: Boolean(f.done) } : {}),
        };
        delete (finalized as { suggestedAction?: unknown }).suggestedAction;
        delete (finalized as { targetId?: unknown }).targetId;

        upserts.push({
          scope: personId,
          kind: 'memory',
          id: finalized.id,
          data: finalized,
        });
        if (effectiveStatus === 'saved') {
          savedMap.set(finalized.id, finalized);
        }
      }

      await this.commitBatch({ upserts, deletes });
    });
  }

  /**
   * 一键采用全部无 `targetId` 冲突关联的待确认新增条目。
   */
  async acceptAllNonConflictingPending(personId: string): Promise<number> {
    const pendingList = this.getMemories(personId).filter(
      (f) => f.status === 'pending',
    );
    const safeIds: string[] = [];

    for (const f of pendingList) {
      if (this.findConflictingSavedMemory(personId, f)) continue;
      safeIds.push(f.id);
    }

    if (safeIds.length === 0) return 0;
    await this.reviewMemories(personId, safeIds, 'saved');
    return safeIds.length;
  }

  /**
   * 将待确认的健康/经期事件合并关联为已有健康事件的同一次延续。
   */
  async mergePendingHealthEvent(
    personId: string,
    pendingId: string,
    targetId: string,
  ): Promise<void> {
    await this.enqueue(async () => {
      const pending = this.getMemory(personId, pendingId);
      const target = this.getMemory(personId, targetId);
      if (
        !pending ||
        !target ||
        pending.status !== 'pending' ||
        target.status !== 'saved' ||
        !isHealthMemory(pending) ||
        !isHealthMemory(target)
      ) {
        throw new Error('健康事件已更新，请刷新后重新选择。');
      }

      const latestOf = (entry: MemoryEntry): ChatMessage | undefined => {
        const msgs = entry.sources
          .map((sid) => this.getMessage(personId, sid))
          .filter((m): m is ChatMessage => Boolean(m));
        return msgs.length
          ? msgs.reduce((a, b) => (compareEvidence(a, b) >= 0 ? a : b))
          : undefined;
      };
      const latestPending = latestOf(pending);
      const latestTarget = latestOf(target);
      const pendingIsNewer =
        Boolean(latestPending) &&
        (!latestTarget || compareEvidence(latestPending!, latestTarget) >= 0);
      const latestSources = pendingIsNewer
        ? [latestPending!.id]
        : latestTarget
          ? [latestTarget.id]
          : pending.sources.length
            ? pending.sources
            : target.sources;
      const mergedEventSources = Array.from(
        new Set([
          ...latestSources,
          ...(target.eventSources ?? []),
          ...target.sources,
          ...pending.sources,
          ...(pending.eventSources ?? []),
        ]),
      );

      const start = target.startedOn ?? pending.startedOn;
      const merged: MemoryEntry = {
        ...target,
        summary: target.locked
          ? target.summary
          : pendingIsNewer
            ? pending.summary
            : target.summary,
        ...(start ? { startedOn: start } : {}),
        sources: latestSources,
        eventSources: mergedEventSources,
        reviewedSources: Array.from(
          new Set([
            ...(target.reviewedSources ?? []),
            ...target.sources,
            ...pending.sources,
            ...(pending.eventSources ?? []),
          ]),
        ),
        locked: true,
        direct: true,
      };

      await this.commitBatch({
        upserts: [
          { scope: personId, kind: 'memory', id: target.id, data: merged },
        ],
        deletes: [{ scope: personId, kind: 'memory', id: pending.id }],
      });
    });
  }

  // ---------------------------------------------------------------------------
  // 设置中心：4 级安全数据清理接口
  // ---------------------------------------------------------------------------

  /**
   * 第 1 级清理：仅清空当前人物尚未裁决的待确认队列，保留已保存档案与全部原话。
   */
  async clearPendingMemories(personId: string): Promise<number> {
    let count = 0;
    await this.enqueue(async () => {
      const targets = this.getMemories(personId).filter(
        (f) => f.status === 'pending',
      );
      count = targets.length;
      if (count === 0) return;
      await this.commitBatch({
        upserts: [],
        deletes: targets.map((f) => ({
          scope: personId,
          kind: 'memory',
          id: f.id,
        })),
      });
    });
    return count;
  }

  /**
   * 第 2 级清理：重置自动提取出的档案记忆并恢复原话为「未整理」状态，默认保留人工手写条目。
   */
  async clearExtractedMemories(
    personId: string,
    keepManual = true,
  ): Promise<number> {
    let count = 0;
    await this.enqueue(async () => {
      const deletes: Array<{ scope: string; kind: string; id: string }> = [];
      for (const f of this.getMemories(personId)) {
        if (f.section === 'shares') continue;
        const isManual = Boolean(f.manual) || f.slot === '手记';
        if (keepManual && isManual) continue;
        deletes.push({ scope: personId, kind: 'memory', id: f.id });
      }
      count = deletes.length;
      const upserts: PersistedRecord[] = [
        {
          scope: personId,
          kind: 'meta',
          id: 'organized',
          data: { id: 'organized', ids: [] },
        },
      ];
      if (this.organizeCheckpoint?.personId === personId) {
        deletes.push({ scope: GLOBAL_SCOPE, kind: 'setting', id: 'organize' });
      }
      await this.commitBatch({ upserts, deletes });
    });
    return count;
  }

  /**
   * 第 3 级清理：清空当前人物导入的全部聊天原话与会话绑定，但完整保留已整理出的个人档案文字。
   */
  async clearChatHistory(personId: string): Promise<number> {
    let removedMessages = 0;
    await this.enqueue(async () => {
      const msgs = this.getRows<ChatMessage>(personId, 'message');
      removedMessages = msgs.length;
      const deletes: Array<{ scope: string; kind: string; id: string }> =
        msgs.map((m) => ({ scope: personId, kind: 'message', id: m.id }));

      for (const mp of this.getRows<SessionMapping>(GLOBAL_SCOPE, 'mapping')) {
        if (mp.personId === personId) {
          deletes.push({ scope: GLOBAL_SCOPE, kind: 'mapping', id: mp.id });
        }
      }

      const upserts: PersistedRecord[] = [
        {
          scope: personId,
          kind: 'meta',
          id: 'organized',
          data: { id: 'organized', ids: [] },
        },
      ];

      for (const f of this.getMemories(personId)) {
        if (f.section === 'shares' || f.status !== 'saved') {
          deletes.push({ scope: personId, kind: 'memory', id: f.id });
        } else if (f.sources.length > 0) {
          upserts.push({
            scope: personId,
            kind: 'memory',
            id: f.id,
            data: {
              ...f,
              sources: [],
              reviewedSources: [],
              eventSources: [],
            },
          });
        }
      }

      if (this.organizeCheckpoint?.personId === personId) {
        deletes.push({ scope: GLOBAL_SCOPE, kind: 'setting', id: 'organize' });
      }

      const draft = this.getReplyDraft(personId);
      if (draft.contextMessageIds.length > 0) {
        upserts.push({
          scope: personId,
          kind: 'draft',
          id: 'reply',
          data: { id: 'reply', ...draft, contextMessageIds: [] },
        });
      }

      await this.commitBatch({ upserts, deletes });
    });
    return removedMessages;
  }

  /**
   * 第 4 级清理：彻底清空整份手帐全部数据（含唯一人物档案、全部聊天原话、记忆与草稿），恢复至首次安装的干净初始状态。
   */
  async clearAllLocalData(): Promise<void> {
    await this.enqueue(() =>
      this.commitBatch({
        replaceAll: true,
        upserts: BUILTIN_PERSONAS.map((p) => ({
          scope: GLOBAL_SCOPE,
          kind: 'persona',
          id: p.id,
          data: { ...p },
        })),
      }),
    );
  }
}

/**
 * 在尚未建立人物档案时，初始化写入一套对齐风格 C 的「小禾」专属示例手帐数据。
 */
export async function seedDemoArchive(engine: JournalEngine): Promise<void> {
  if (engine.getPeople().length > 0) {
    throw new Error('当前已存在专属手帐档案，为保护已有记录，仅支持在空白初始态载入示例。');
  }
  const person = await engine.addPerson(
    '小禾',
    '多给她笃定的安全感，有情绪先抱抱安抚再谈事情。',
  );
  const who = person.id;

  const shareMsg = createManualMessage('抖音', '她', '这个营地有小溪。', {
    title: '溪边的周末露营地',
    url: 'https://example.com/camp',
    time: '2026-10-18T06:10:00Z',
  });
  await engine.importMessages(who, [shareMsg]);

  const seeds: Array<{
    speaker: Speaker;
    platform: '微信' | '抖音';
    text: string;
    section: ProfileSectionKey;
    slot: string;
    summary: string;
  }> = [
    {
      speaker: '她',
      platform: '微信',
      text: '我生日是 8 月 16 日，狮子座。',
      section: 'profile',
      slot: '生日与星座',
      summary: '8月16日 · 狮子座',
    },
    {
      speaker: '她',
      platform: '微信',
      text: '我平时穿 37 码的鞋，戒圈是 11 号。',
      section: 'profile',
      slot: '穿戴尺码',
      summary: '37码鞋 · 戒圈11号',
    },
    {
      speaker: '她',
      platform: '微信',
      text: '点桂花乌龙就好，我习惯喝三分糖。',
      section: 'likes',
      slot: '奶茶',
      summary: '桂花乌龙三分糖',
    },
    {
      speaker: '她',
      platform: '微信',
      text: '花我最喜欢满天星和郁金香。',
      section: 'likes',
      slot: '花',
      summary: '满天星，郁金香',
    },
    {
      speaker: '她',
      platform: '微信',
      text: '火锅我喜欢吃辣，就是受不了香菜。',
      section: 'dislikes',
      slot: '食物',
      summary: '不吃香菜',
    },
    {
      speaker: '她',
      platform: '微信',
      text: '不管什么事都别瞒着我，我最讨厌被敷衍欺骗。',
      section: 'taboos',
      slot: '欺骗敷衍',
      summary: '绝不欺骗敷衍，永远先接住情绪',
    },
    {
      speaker: '我',
      platform: '微信',
      text: '以后发文字末尾绝不加老气 emoji 表情了。',
      section: 'todos',
      slot: '沟通习惯',
      summary: '改掉句末老气表情',
    },
    {
      speaker: '她',
      platform: '抖音',
      text: '等秋天凉快一点，我们也去这里溪边露营吧。',
      section: 'wishes',
      slot: '露营',
      summary: '秋天一起去溪边露营',
    },
  ];

  for (let i = 0; i < seeds.length; i++) {
    const item = seeds[i];
    const msg = createManualMessage(item.platform, item.speaker, item.text, {
      time: `2026-10-18T06:${20 + i}:00Z`,
      replyToId: i === seeds.length - 1 ? shareMsg.id : '',
    });
    await engine.importMessages(who, [msg]);
    await engine.archiveExtractedBatch(who, [msg], [
      {
        source: msg.id,
        action: 'save',
        section: item.section,
        slot: item.slot,
        summary: item.summary,
        about: item.section === 'todos' || item.section === 'wishes' ? 'us' : 'her',
      },
    ]);
  }

  const todos = engine
    .getMemories(who)
    .filter((f) => f.section === 'todos' && f.status === 'saved');
  if (todos[0]) {
    await engine.toggleChecklist(who, todos[0].id);
  }

  await engine.upsertMemory(who, {
    section: 'guide',
    slot: '哄她流程',
    summary:
      '先诚恳认错并接住委屈 → 回顾原因保证不再犯 → 准备一束满天星或小惊喜，等情绪平复后再复盘。',
  });
}

interface JournalStoreState {
  engine: JournalEngine | null;
  revision: number;
  loading: boolean;
  error: string | null;
  /** 初始化并加载本机手帐引擎 */
  boot: () => Promise<void>;
}

/**
 * 全局响应式手帐 Store：组件读取 `engine` 并订阅 `revision` 实现精确高效重渲染。
 */
export const useJournalStore = create<JournalStoreState>((set, get) => ({
  engine: null,
  revision: 0,
  loading: true,
  error: null,
  boot: async () => {
    if (get().engine) return;
    set({ loading: true, error: null });
    try {
      const engine = await JournalEngine.open();
      engine.subscribe(() => {
        set({ revision: engine.revision });
      });
      set({ engine, revision: engine.revision, loading: false });
    } catch (e) {
      set({
        loading: false,
        error: e instanceof Error ? e.message : '手帐本地存储初始化失败',
      });
    }
  },
}));
