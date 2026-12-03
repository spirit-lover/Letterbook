import {
  ModelEndpointConfig,
  ModelFeatureKey,
  ProviderKey,
} from '@/domain/types';
import { str } from '@/domain/utils';
import {
  createDefaultSecretBackend,
  SecretStoreBackend,
} from './storageBackend';

export interface ProviderPreset {
  readonly key: ProviderKey;
  readonly label: string;
  readonly defaultBase: string;
  readonly suggestedTextModels: ReadonlyArray<string>;
  readonly suggestedVisionModels: ReadonlyArray<string>;
}

/**
 * 五大主流模型服务商预设与推荐模型列表（用户也可在线拉取账号目录或手动输入任意模型 ID）。
 */
export const MODEL_PROVIDERS: ReadonlyArray<ProviderPreset> = [
  {
    key: 'deepseek',
    label: 'DeepSeek',
    defaultBase: 'https://api.deepseek.com',
    suggestedTextModels: ['deepseek-chat', 'deepseek-reasoner'],
    suggestedVisionModels: [],
  },
  {
    key: 'google',
    label: 'Google（Gemini）',
    defaultBase: 'https://generativelanguage.googleapis.com/v1beta/openai',
    suggestedTextModels: ['gemini-2.5-flash', 'gemini-2.5-pro'],
    suggestedVisionModels: ['gemini-2.5-flash', 'gemini-2.5-pro'],
  },
  {
    key: 'qwen',
    label: '阿里云百炼（通义千问）',
    defaultBase: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    suggestedTextModels: ['qwen-plus', 'qwen-max', 'qwen-turbo'],
    suggestedVisionModels: ['qwen-vl-max', 'qwen-vl-plus'],
  },
  {
    key: 'openai',
    label: 'OpenAI',
    defaultBase: 'https://api.openai.com/v1',
    suggestedTextModels: ['gpt-4.1-mini', 'gpt-4.1', 'gpt-4o-mini', 'gpt-4o'],
    suggestedVisionModels: ['gpt-4.1-mini', 'gpt-4.1', 'gpt-4o-mini', 'gpt-4o'],
  },
  {
    key: 'custom',
    label: '自定义 HTTPS 兼容接口',
    defaultBase: '',
    suggestedTextModels: [],
    suggestedVisionModels: [],
  },
];

export const MODEL_FEATURES: ReadonlyArray<{
  readonly key: ModelFeatureKey;
  readonly label: string;
  readonly subtitle: string;
  readonly requireVision: boolean;
}> = [
  {
    key: 'batch',
    label: '档案分幕整理',
    subtitle: '从历史聊天记录中逐幕提炼个人简介、喜恶、雷点与心愿单',
    requireVision: false,
  },
  {
    key: 'reply',
    label: '智能回复助手',
    subtitle: '结合档案红线与沟通习惯拟定 3 条高情商候选回复',
    requireVision: false,
  },
  {
    key: 'screenshot',
    label: '聊天截图识别',
    subtitle: '读取长截图中的文字气泡，并为纯文本回复模型提供协同识图',
    requireVision: true,
  },
];

/**
 * 校验并构造安全的 Chat Completions HTTPS 请求地址，拒绝明文 HTTP 或 URL 内嵌账号凭据。
 */
export function buildChatCompletionsUrl(baseUrl: string): string {
  const trimmed = baseUrl.trim();
  if (!trimmed) {
    throw new Error('请填写有效的 HTTPS 模型接口基础地址。');
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new Error('请填写有效的 HTTPS 接口基础地址，例如 https://api.deepseek.com。');
  }
  if (
    parsed.protocol !== 'https:' ||
    !parsed.hostname ||
    parsed.username ||
    parsed.password ||
    parsed.search ||
    parsed.hash
  ) {
    throw new Error('仅支持纯 HTTPS 接口基础地址（不可内嵌查询参数或明文账号密码）。');
  }
  const cleanPath = parsed.pathname.replace(/\/+$/, '');
  parsed.pathname = cleanPath.endsWith('/chat/completions')
    ? cleanPath
    : `${cleanPath}/chat/completions`;
  return parsed.toString();
}

/**
 * 根据请求基础地址反推所属预设服务商；私有网关保留为 `custom`。
 */
export function inferProviderFromBase(baseUrl: string): ProviderKey {
  if (!baseUrl.trim()) return 'custom';
  try {
    const normalized = buildChatCompletionsUrl(baseUrl);
    for (const preset of MODEL_PROVIDERS) {
      if (
        preset.key !== 'custom' &&
        normalized === buildChatCompletionsUrl(preset.defaultBase)
      ) {
        return preset.key;
      }
    }
    if (normalized === buildChatCompletionsUrl('https://api.deepseek.com/v1')) {
      return 'deepseek';
    }
  } catch {
    // 非法地址留给用户表单修正。
  }
  return 'custom';
}

/**
 * 判断某模型配置是否原生支持多模态图像输入（决定回复助手带截图时是直接看图还是协同转写）。
 */
export function supportsDirectVision(config: {
  provider?: ProviderKey;
  base: string;
  model: string;
}): boolean {
  const provider = config.provider ?? inferProviderFromBase(config.base);
  const model = config.model.trim().toLowerCase();
  if (!model) return false;
  if (provider === 'deepseek') {
    return model.includes('vl') || model.includes('vision');
  }
  if (
    model.includes('embed') ||
    model.includes('whisper') ||
    model.includes('tts') ||
    model.includes('rerank') ||
    model.startsWith('o1-mini') ||
    model.startsWith('o3-mini')
  ) {
    return false;
  }
  if (provider === 'google') {
    return model.startsWith('gemini-');
  }
  if (provider === 'qwen') {
    return model.includes('vl') || model.includes('omni') || model.includes('qvq');
  }
  if (provider === 'openai') {
    return /^(?:gpt-4o|gpt-4\.1|gpt-4\.5|gpt-5|o1|o3|o4|chatgpt-4o)/.test(model);
  }
  // 自定义兼容网关：若模型名不含已知纯文本特征（如 deepseek-chat / r1），允许用户按需直传或回退。
  if (model.includes('deepseek-chat') || model.includes('deepseek-reasoner')) {
    return false;
  }
  return true;
}

/**
 * 统一凭据管理服务：支持按服务商保存一次 API Key，跨「截图识别 / 回复助手 / 档案整理」自动共享复用。
 */
export class CredentialManager {
  constructor(
    private readonly backend: SecretStoreBackend = createDefaultSecretBackend(),
  ) {}

  private providerSlot(provider: ProviderKey): string {
    return `provider.${provider}`;
  }

  private featureSlot(feature: ModelFeatureKey): string {
    return `feature.${feature}`;
  }

  /**
   * 读取某个服务商已保存的 API Key 与地址。
   */
  async readProviderCredential(
    provider: ProviderKey,
  ): Promise<{ base: string; apiKey: string }> {
    const preset = MODEL_PROVIDERS.find((p) => p.key === provider);
    const fallbackBase = preset?.defaultBase ?? '';
    const raw = await this.backend.getSecret(this.providerSlot(provider));
    if (raw) {
      try {
        const doc = JSON.parse(raw) as Record<string, unknown>;
        return {
          base: provider === 'custom' ? str(doc.base) : fallbackBase,
          apiKey: str(doc.apiKey),
        };
      } catch {
        // 忽略损坏配置。
      }
    }
    return { base: fallbackBase, apiKey: '' };
  }

  /**
   * 保存或清空单个服务商的 API Key（自定义服务同时校验 HTTPS 地址合法性）。
   */
  async writeProviderCredential(
    provider: ProviderKey,
    apiKey: string,
    customBase?: string,
  ): Promise<void> {
    const cleanKey = apiKey.trim();
    const preset = MODEL_PROVIDERS.find((p) => p.key === provider);
    const base =
      provider === 'custom' ? (customBase ?? '').trim() : (preset?.defaultBase ?? '');

    if (!cleanKey) {
      await this.backend.setSecret(this.providerSlot(provider), '');
      return;
    }
    buildChatCompletionsUrl(base);
    await this.backend.setSecret(
      this.providerSlot(provider),
      JSON.stringify({ base, apiKey: cleanKey }),
    );
  }

  /**
   * 读取某个 AI 功能当前绑定的完整模型与最新密钥（若服务商槽位更新了密钥，自动同步最新密钥）。
   */
  async readFeatureConfig(
    feature: ModelFeatureKey,
  ): Promise<ModelEndpointConfig | null> {
    const raw = await this.backend.getSecret(this.featureSlot(feature));
    if (!raw) return null;
    try {
      const doc = JSON.parse(raw) as Record<string, unknown>;
      const base = str(doc.base).trim();
      const model = str(doc.model).trim();
      if (!base || !model) return null;
      const provider: ProviderKey =
        (doc.provider as ProviderKey | undefined) ?? inferProviderFromBase(base);
      const providerCred = await this.readProviderCredential(provider);
      const apiKey = providerCred.apiKey || str(doc.apiKey).trim();
      const effectiveBase =
        provider === 'custom' && providerCred.base ? providerCred.base : base;

      return {
        provider,
        base: effectiveBase,
        model,
        apiKey,
      };
    } catch {
      return null;
    }
  }

  /**
   * 为指定 AI 功能绑定服务商、模型 ID 与 API Key，并同步写入服务商共享凭据池。
   */
  async writeFeatureConfig(
    feature: ModelFeatureKey,
    config: {
      provider: ProviderKey;
      base: string;
      model: string;
      apiKey: string;
    },
  ): Promise<void> {
    const cleanBase = config.base.trim();
    const cleanModel = config.model.trim();
    const cleanKey = config.apiKey.trim();
    buildChatCompletionsUrl(cleanBase);
    if (!cleanModel || !cleanKey) {
      throw new Error('请填写或选择模型名称及有效的 API Key。');
    }

    await this.writeProviderCredential(
      config.provider,
      cleanKey,
      config.provider === 'custom' ? cleanBase : undefined,
    );
    await this.backend.setSecret(
      this.featureSlot(feature),
      JSON.stringify({
        provider: config.provider,
        base: cleanBase,
        model: cleanModel,
        apiKey: cleanKey,
      }),
    );
  }

  /**
   * 彻底清除本机保存的所有服务商与功能级 API Key。
   */
  async clearAllCredentials(): Promise<void> {
    for (const p of MODEL_PROVIDERS) {
      await this.backend.setSecret(this.providerSlot(p.key), '');
    }
    for (const f of MODEL_FEATURES) {
      await this.backend.setSecret(this.featureSlot(f.key), '');
    }
  }
}
