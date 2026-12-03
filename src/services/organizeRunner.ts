import { JournalEngine } from '@/data/journalStore';
import {
  ChatMessage,
  ExtractedFactProposal,
  OrganizeCheckpoint,
  ProfileSectionKey,
} from '@/domain/types';
import { uid } from '@/domain/utils';
import { AiService } from './aiService';

/**
 * 本机持久化检查点驱动的分幕提炼引擎（`OrganizeRunner`）：
 * 支持任意兼容大模型、小并发窗口加速、随时安全暂停、重启恢复与失败幕单独重试。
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

  private existingSlotDigest(personId: string): Array<{
    section: ProfileSectionKey;
    slot: string;
    summary: string;
  }> {
    return this.journal
      .getMemories(personId)
      .filter((f) => f.status === 'saved' && f.section !== 'shares')
      .map((f) => ({
        section: f.section,
        slot: f.slot,
        summary: f.summary,
      }));
  }

  /**
   * 推进当前分幕任务直至全部完成、被用户暂停或遇到连续网络/鉴权故障。
   */
  async advance(options?: {
    concurrency?: number;
    isCancelled?: () => boolean;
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

    const step = Math.max(1, options?.concurrency ?? 2);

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
      const digest = this.existingSlotDigest(personId);

      // 小并发窗口并行请求模型，但后续严格按 sliceIndices 升序串行入账，保证前后说法演进顺序确定性。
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
          try {
            const facts = await this.ai.extractResilientScene(messages, digest);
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

      // 若整批请求全部报错（如 API Key 失效或断网），提前中止后续循环防止无效刷错。
      if (outcomes.every((o) => Boolean(o.error))) {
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
