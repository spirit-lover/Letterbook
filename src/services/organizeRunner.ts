import { JournalEngine } from '@/data/journalStore';
import {
  ChatMessage,
  ExtractedFactProposal,
  OrganizeCheckpoint,
} from '@/domain/types';
import { uid } from '@/domain/utils';
import {
  AiService,
  ExistingMemoryCatalogItem,
  RateLimitError,
} from './aiService';

const CONTEXT_BRIDGE_MAX_GAP_MS = 24 * 60 * 60 * 1000;

/**
 * 延迟指定毫秒（用于 HTTP 429 限流退避）。
 */
function sleepMs(ms: number): Promise<void> {
  if (ms <= 0) return Promise.resolve();
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * 本机持久化检查点驱动的分幕提炼引擎（`OrganizeRunner`）：
 * 默认串行逐幕推进（每幕实时读取最新档案目录并附带前幕只读衔接上下文），
 * 支持随时安全暂停、重启恢复、HTTP 429 退避重试与失败幕单独重试。
 */
export class OrganizeRunner {
  constructor(
    private readonly journal: JournalEngine,
    private readonly ai: AiService,
  ) {}

  /**
   * 创建并持久化新的分幕提炼初始检查点。
   */
  static async start(
    journal: JournalEngine,
    personId: string,
    scenes: ReadonlyArray<ReadonlyArray<ChatMessage>>,
    modelConfig: { base: string; model: string },
  ): Promise<OrganizeCheckpoint> {
    const totalMessages = scenes.reduce((sum, g) => sum + g.length, 0);
    const initial: OrganizeCheckpoint = {
      attempt: uid(),
      personId,
      model: modelConfig.model,
      base: modelConfig.base,
      phase: 'running',
      done: [],
      failed: [],
      savedMessages: 0,
      factsAdded: 0,
      pendingAdded: 0,
      totalMessages,
      sceneCount: scenes.length,
      sceneGroups: scenes.map((g) => g.map((m) => m.id)),
    };
    await journal.saveOrganizeCheckpoint(initial);
    return initial;
  }

  /**
   * 请求暂停：当前正在执行的一轮对话幕完成后立即安全停在检查点。
   */
  static async pause(journal: JournalEngine): Promise<void> {
    const job = journal.organizeCheckpoint;
    if (!job || job.phase !== 'running') return;
    await journal.saveOrganizeCheckpoint({ ...job, phase: 'paused' });
  }

  /**
   * 从暂停或部分失败状态恢复继续处理未完成的对话幕。
   */
  static async resume(journal: JournalEngine): Promise<void> {
    const job = journal.organizeCheckpoint;
    if (!job || (job.phase !== 'paused' && job.phase !== 'partial')) return;
    const next: OrganizeCheckpoint = {
      ...job,
      phase: 'running',
      failed: [],
    };
    delete (next as { reason?: string }).reason;
    await journal.saveOrganizeCheckpoint(next);
  }

  private resolveSceneMessages(
    personId: string,
    ids: ReadonlyArray<string>,
  ): ChatMessage[] {
    return ids
      .map((id) => this.journal.getMessage(personId, id))
      .filter((m): m is ChatMessage => Boolean(m));
  }

  /**
   * 构造当前人物最新已保存档案目录，供 AI 全权决定 `save / append / update / pending`。
   */
  private existingMemoryCatalog(personId: string): ExistingMemoryCatalogItem[] {
    return this.journal
      .getMemories(personId)
      .filter((f) => f.status === 'saved' && f.section !== 'shares')
      .map((f) => ({
        id: f.id,
        section: f.section,
        slot: f.slot,
        summary: f.summary,
        ...(f.locked ? { locked: true } : {}),
        ...(f.startedOn ? { startedOn: f.startedOn } : {}),
      }));
  }

  /**
   * 提取上一幕末尾最多 3 条消息作为跨幕只读衔接上下文；若与当前幕时间间隔超过 24 小时则不附带，避免无关噪音。
   */
  private resolvePriorContext(
    personId: string,
    groups: ReadonlyArray<ReadonlyArray<string>>,
    sceneIndex: number,
    currentMessages: ReadonlyArray<ChatMessage>,
  ): ChatMessage[] {
    if (sceneIndex <= 0 || currentMessages.length === 0) return [];
    const prevMessages = this.resolveSceneMessages(
      personId,
      groups[sceneIndex - 1] ?? [],
    );
    if (prevMessages.length === 0) return [];

    const prevLast = prevMessages[prevMessages.length - 1];
    const currFirst = currentMessages[0];
    const prevMs = prevLast.time ? Date.parse(prevLast.time) : Number.NaN;
    const currMs = currFirst.time ? Date.parse(currFirst.time) : Number.NaN;
    if (
      !Number.isNaN(prevMs) &&
      !Number.isNaN(currMs) &&
      Math.abs(currMs - prevMs) > CONTEXT_BRIDGE_MAX_GAP_MS
    ) {
      return [];
    }
    return prevMessages.slice(-3);
  }

  /**
   * 带 HTTP 429 指数退避重试的单幕提炼执行封装。
   */
  private async extractWithRateLimitBackoff(
    messages: ReadonlyArray<ChatMessage>,
    catalog: ReadonlyArray<ExistingMemoryCatalogItem>,
    contextMessages: ReadonlyArray<ChatMessage>,
    retryBaseDelayMs: number,
  ): Promise<ExtractedFactProposal[]> {
    const delays = [retryBaseDelayMs, retryBaseDelayMs * 2.5];
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.ai.extractResilientScene(
          messages,
          catalog,
          contextMessages,
        );
      } catch (err) {
        if (err instanceof RateLimitError && attempt < delays.length) {
          await sleepMs(delays[attempt]);
          continue;
        }
        throw err;
      }
    }
  }

  /**
   * 推进当前分幕任务直至全部完成、被用户暂停或遇到连续网络/鉴权故障。
   */
  async advance(options?: {
    concurrency?: number;
    isCancelled?: () => boolean;
    rateLimitRetryDelayMs?: number;
  }): Promise<void> {
    let job = this.journal.organizeCheckpoint;
    if (!job || job.phase !== 'running') return;

    const initialAttempt = job.attempt;
    const personId = job.personId;
    const groups = job.sceneGroups;
    const doneSet = new Set<number>(job.done);
    const failedSet = new Set<number>();
    let lastError: string | undefined;

    const pendingIndices: number[] = [];
    for (let i = 0; i < groups.length; i++) {
      if (!doneSet.has(i)) pendingIndices.push(i);
    }

    // 默认串行逐幕执行，确保每一幕都能看到上一幕最新落盘的档案目录以精准 append/update。
    const step = Math.max(1, options?.concurrency ?? 1);
    const retryBaseDelayMs = options?.rateLimitRetryDelayMs ?? 2000;

    for (let offset = 0; offset < pendingIndices.length; offset += step) {
      const latestJob = this.journal.organizeCheckpoint;
      if (
        !latestJob ||
        latestJob.attempt !== initialAttempt ||
        latestJob.phase !== 'running' ||
        options?.isCancelled?.()
      ) {
        return;
      }
      job = latestJob;

      const sliceIndices = pendingIndices.slice(offset, offset + step);
      const catalog = this.existingMemoryCatalog(personId);

      const outcomes = await Promise.all(
        sliceIndices.map(async (sceneIndex) => {
          const messages = this.resolveSceneMessages(
            personId,
            groups[sceneIndex] ?? [],
          );
          if (messages.length === 0) {
            return {
              sceneIndex,
              messages: [] as ChatMessage[],
              facts: [] as ExtractedFactProposal[],
              error: undefined as string | undefined,
            };
          }
          const contextMessages = this.resolvePriorContext(
            personId,
            groups,
            sceneIndex,
            messages,
          );
          try {
            const facts = await this.extractWithRateLimitBackoff(
              messages,
              catalog,
              contextMessages,
              retryBaseDelayMs,
            );
            return {
              sceneIndex,
              messages,
              facts,
              error: undefined as string | undefined,
            };
          } catch (err) {
            return {
              sceneIndex,
              messages,
              facts: [] as ExtractedFactProposal[],
              error:
                err instanceof Error
                  ? err.message
                  : '网络或模型请求异常，未完成的对话幕已安全保留。',
            };
          }
        }),
      );

      for (const outcome of outcomes) {
        const currentJob = this.journal.organizeCheckpoint;
        if (!currentJob || currentJob.attempt !== initialAttempt) {
          return;
        }
        job = currentJob;

        if (outcome.error) {
          failedSet.add(outcome.sceneIndex);
          lastError = outcome.error;
          continue;
        }

        doneSet.add(outcome.sceneIndex);
        const nextCheckpoint: OrganizeCheckpoint = {
          ...job,
          done: Array.from(doneSet).sort((a, b) => a - b),
          failed: Array.from(failedSet).sort((a, b) => a - b),
          savedMessages: job.savedMessages + outcome.messages.length,
        };

        await this.journal.archiveExtractedBatch(
          personId,
          outcome.messages,
          outcome.facts,
          {
            markOrganized: true,
            nextCheckpoint,
          },
        );
        job = this.journal.organizeCheckpoint ?? nextCheckpoint;
      }

      // 若整批请求全部报错且多于 1 幕连续报错（如 API Key 失效或断网），提前中止防止无效刷错；
      // 单幕串行时允许跳过偶发单幕失败，但连续 2 幕报错则中止。
      if (
        (step > 1 && outcomes.every((o) => Boolean(o.error))) ||
        (step === 1 && failedSet.size >= 2 && outcomes[0]?.error)
      ) {
        break;
      }
    }

    const finalJob = this.journal.organizeCheckpoint;
    if (
      !finalJob ||
      finalJob.attempt !== initialAttempt ||
      finalJob.phase === 'paused'
    ) {
      return;
    }

    const allDone = doneSet.size >= groups.length;
    await this.journal.saveOrganizeCheckpoint({
      ...finalJob,
      done: Array.from(doneSet).sort((a, b) => a - b),
      failed: Array.from(failedSet).sort((a, b) => a - b),
      phase: allDone ? 'complete' : 'partial',
      ...(!allDone && lastError ? { reason: lastError } : {}),
    });
  }
}
