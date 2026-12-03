/**
 * 应用支持的三大社交导入平台。
 */
export type PlatformName = '微信' | '抖音' | '小红书';

/**
 * 双人私聊中的说话人身份：`她` 代表档案主角（女朋友），`我` 代表用户本人。
 */
export type Speaker = '她' | '我';

/**
 * 记忆事实指向的真实主体归属：
 * - `her`：专属于她的客观属性、喜恶、雷点、社交圈或健康事件
 * - `us`：双方关系共创（纪念日、心愿单、哄她指南、我需改进的沟通习惯与承诺）
 * - `me`：男方个人自述（硬门禁直接拦截丢弃，绝不混入她的档案）
 * - `other`：无关外人八卦（除社交圈备注降级待确认外一律拦截丢弃）
 */
export type MemoryAbout = 'her' | 'us' | 'me' | 'other';

/**
 * 候选记忆的语义类别：
 * - `fact`：长期客观事实、喜恶、雷点、原则、心愿或承诺
 * - `feeling`：累、困、饿等一般身体感受（保留原话，不入档案）
 * - `period` / `illness` / `symptom`：经期、疾病、症状等可多次独立发生的健康事件
 */
export type MemoryKind =
  | 'fact'
  | 'feeling'
  | 'period'
  | 'illness'
  | 'symptom';

/**
 * 同槽位记忆的合并意图模式。
 */
export type MergeMode = 'auto' | 'append' | 'replace';

/**
 * 健康事件与既有记录的延续关系。
 */
export type EpisodeRelation = 'new' | 'separate' | 'continuing' | 'unspecified';

/**
 * 档案记忆生命周期状态：
 * - `saved`：已确认生效并展示在手帐活文档中
 * - `pending`：存在新旧冲突、并列追加建议或由男方复述待人工确认
 * - `past`：被新说法覆盖归档的历史记录
 * - `ignored`：被人工删除或忽略（记录关联原话防止再次提炼复活）
 */
export type MemoryStatus = 'saved' | 'pending' | 'past' | 'ignored';

/**
 * 活文档 11 大结构化板块标识（对齐《女朋友.md》）。
 */
export type ProfileSectionKey =
  | 'profile'
  | 'likes'
  | 'dislikes'
  | 'taboos'
  | 'todos'
  | 'guide'
  | 'dates'
  | 'wishes'
  | 'circle'
  | 'health'
  | 'shares';

/**
 * 活文档各板块的界面排版形态。
 */
export type SectionLayout =
  | 'bento_kv'
  | 'table'
  | 'taboo'
  | 'checklist'
  | 'guide'
  | 'events'
  | 'shares';

/**
 * 人物档案顶层实体。
 */
export interface PersonProfile {
  readonly id: string;
  readonly name: string;
  readonly motto: string;
  readonly createdAt: string;
}

/**
 * 沟通人设实体（内置自然直接 / 温柔体贴 / 轻松幽默，支持用户自定义增删）。
 */
export interface ReplyPersona {
  readonly id: string;
  readonly name: string;
  readonly instruction: string;
  readonly builtin?: boolean;
}

/**
 * 标准化后的单条聊天原话记录。
 * 注意：`id`、`chatId`、`replyToId` 全程保持字符串原样存储，严禁转 Number 以防 64 位长整型精度丢失。
 */
export interface ChatMessage {
  readonly id: string;
  readonly chatId: string;
  readonly platform: PlatformName;
  readonly speaker: Speaker;
  readonly rawAccount: string;
  readonly time: string;
  readonly text: string;
  readonly authored?: string;
  readonly title: string;
  readonly url: string;
  readonly cover: string;
  readonly isShare: boolean;
  readonly replyToId: string;
}

/**
 * 导入文件解析出的待绑定单人会话预览对象。
 */
export interface ParsedConversation {
  readonly key: string;
  readonly platform: PlatformName;
  readonly chatId: string;
  readonly name: string;
  readonly sourceFormat: string;
  readonly accounts: Readonly<Record<string, string>>;
  readonly suggestedMe?: string;
  readonly skipped: number;
  readonly messages: ReadonlyArray<Omit<ChatMessage, 'speaker'>>;
}

/**
 * 导出会话账号与人物档案的持久绑定关系，确保增量重复导入自动对齐同一人物。
 */
export interface SessionMapping {
  readonly id: string;
  readonly personId: string;
  readonly selfAccount: string;
}

/**
 * 结构化档案记忆条目。
 */
export interface MemoryEntry {
  readonly id: string;
  readonly speaker: Speaker;
  readonly about: MemoryAbout;
  readonly section: ProfileSectionKey;
  readonly slot: string;
  readonly item: string;
  readonly meaning: string;
  readonly summary: string;
  readonly kind: MemoryKind;
  readonly status: MemoryStatus;
  readonly sources: ReadonlyArray<string>;
  readonly reviewedSources?: ReadonlyArray<string>;
  readonly eventSources?: ReadonlyArray<string>;
  readonly direct: boolean;
  readonly locked: boolean;
  readonly manual?: boolean;
  readonly done?: boolean;
  readonly startedOn?: string;
  readonly relation?: EpisodeRelation;
  readonly mergeMode?: MergeMode;
  readonly suggestedAction?: 'append' | 'replace';
  readonly targetId?: string;
}

/**
 * AI 从一幕对话中提取出的原始候选事实结构。
 */
export interface ExtractedFactProposal {
  readonly source: string;
  readonly quote?: string;
  readonly section: ProfileSectionKey;
  readonly slot: string;
  readonly summary: string;
  readonly about?: MemoryAbout;
  readonly clear: boolean;
  readonly kind?: MemoryKind;
  readonly meaning?: string;
  readonly mergeMode?: MergeMode;
  readonly episode?: EpisodeRelation;
  readonly continuesSource?: string;
  readonly startedOn?: string;
}

/**
 * 分幕断点续传整理任务状态快照。
 */
export interface OrganizeCheckpoint {
  readonly attempt: string;
  readonly personId: string;
  readonly model: string;
  readonly base: string;
  readonly phase: 'running' | 'paused' | 'partial' | 'complete';
  readonly done: ReadonlyArray<number>;
  readonly failed: ReadonlyArray<number>;
  readonly savedMessages: number;
  readonly factsAdded: number;
  readonly pendingAdded: number;
  readonly totalMessages: number;
  readonly sceneCount: number;
  readonly sceneGroups: ReadonlyArray<ReadonlyArray<string>>;
  readonly reason?: string;
}

/**
 * 智能回复候选单条结果。
 */
export interface ReplyCandidate {
  readonly label: string;
  readonly tip: string;
  readonly text: string;
}

/**
 * 按人物持久化防丢的智能回复工作台草稿。
 */
export interface ReplyDraft {
  readonly personaId: string;
  readonly sceneKey: ReplySceneKey;
  readonly autoProfile: boolean;
  readonly autoRecent: boolean;
  readonly contextMessageIds: ReadonlyArray<string>;
  readonly extraMemoryIds: ReadonlyArray<string>;
  readonly input: string;
  readonly notes: string;
  readonly options: ReadonlyArray<ReplyCandidate>;
  readonly generatedFor: string;
}

/**
 * 智能回复支持的 6 大沟通场景标识。
 */
export type ReplySceneKey =
  | 'auto'
  | 'daily'
  | 'coax'
  | 'serious'
  | 'playful'
  | 'plan';

/**
 * 支持的五大模型服务商标识。
 */
export type ProviderKey = 'openai' | 'google' | 'deepseek' | 'qwen' | 'custom';

/**
 * 三大独立绑定模型的 AI 功能槽位。
 */
export type ModelFeatureKey = 'screenshot' | 'reply' | 'batch';

/**
 * 单个 AI 功能生效的完整请求配置。
 */
export interface ModelEndpointConfig {
  readonly provider: ProviderKey;
  readonly base: string;
  readonly model: string;
  readonly apiKey: string;
}
