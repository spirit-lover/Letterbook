import React, { useEffect, useState } from 'react';
import {
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  ChevronRight,
  EyeOff,
  KeyRound,
  Lock,
  Moon,
  Sparkles,
  Sun,
  Trash2,
} from 'lucide-react-native';
import {
  AppScreen,
  PageScroll,
  PillButton,
  SectionHeader,
  SoftCard,
  SoftTextField,
} from '@/components/ui/Primitives';
import {
  ActionSheetModal,
  ConfirmModal,
  NoticeModal,
  PromptModal,
} from '@/components/ui/FeedbackModals';
import {
  CredentialManager,
  MODEL_FEATURES,
  MODEL_PROVIDERS,
} from '@/data/credentialStore';
import { seedDemoArchive, useJournalStore } from '@/data/journalStore';
import { useStealthStore } from '@/data/stealthStore';
import {
  ModelEndpointConfig,
  ModelFeatureKey,
  ProviderKey,
} from '@/domain/types';
import { SubPageHeader } from '@/features/notebook/MemoryDetailScreen';
import { RootStackParamList } from '@/navigation/types';
import { AiService } from '@/services/aiService';
import {
  radii,
  spacing,
  ThemePreference,
  typography,
  useAppTheme,
  useThemeStore,
} from '@/theme/tokens';

/**
 * 设置与 4 级安全数据清理中心：
 * 统一管理各服务商 API Key 跨功能复用、三大 AI 功能模型绑定、日/夜主题切换及带二次确认的分级数据清理。
 */
export function SettingsScreen({
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'SettingsCenter'>) {
  const { colors, preference } = useAppTheme();
  const setPreference = useThemeStore((s) => s.setPreference);
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const [featureConfigs, setFeatureConfigs] = useState<
    Partial<Record<ModelFeatureKey, ModelEndpointConfig | null>>
  >({});
  const [editingFeature, setEditingFeature] = useState<ModelFeatureKey | null>(
    null,
  );
  const [addingPersona, setAddingPersona] = useState(false);
  const [editingPasscode, setEditingPasscode] = useState(false);
  const assistantUnlocked = useStealthStore((s) => s.assistantUnlocked);
  const lockAssistant = useStealthStore((s) => s.lockAssistant);
  const updatePasscode = useStealthStore((s) => s.updatePasscode);
  const [cleanAction, setCleanAction] = useState<
    | 'level1'
    | 'level2'
    | 'level3'
    | 'level4'
    | 'clearKeys'
    | null
  >(null);
  const [notice, setNotice] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  const loadAllConfigs = async () => {
    const creds = new CredentialManager();
    const batch = await creds.readFeatureConfig('batch');
    const reply = await creds.readFeatureConfig('reply');
    const screenshot = await creds.readFeatureConfig('screenshot');
    setFeatureConfigs({ batch, reply, screenshot });
  };

  useEffect(() => {
    loadAllConfigs();
  }, [revision]);

  if (!engine) return null;

  const currentPersonId = engine.currentPersonId;
  const currentPerson = currentPersonId
    ? engine.getPerson(currentPersonId)
    : undefined;
  const personas = engine.getPersonas();

  /**
   * 执行经过二次确认的 4 级安全清理动作。
   */
  const executeClean = async () => {
    const act = cleanAction;
    setCleanAction(null);
    if (!act) return;

    try {
      if (act === 'clearKeys') {
        await new CredentialManager().clearAllCredentials();
        await loadAllConfigs();
        setNotice({ title: '已清除本机保存的全部 API Key' });
        return;
      }
      if (act === 'level4') {
        await engine.clearAllLocalData();
        setNotice({
          title: '手帐数据已清空重置',
          detail: '已清除本机保存的档案、聊天原话与草稿，恢复至初始状态。',
        });
        return;
      }
      if (!currentPersonId) return;

      if (act === 'level1') {
        const n = await engine.clearPendingMemories(currentPersonId);
        setNotice({ title: `已清理 ${n} 条待确认记录` });
      } else if (act === 'level2') {
        const n = await engine.clearExtractedMemories(currentPersonId, true);
        setNotice({
          title: `已重置 ${n} 条自动提取记忆`,
          detail: '手写记录与全部聊天原话已完整保留，可更换模型后重新分幕提炼。',
        });
      } else if (act === 'level3') {
        const n = await engine.clearChatHistory(currentPersonId);
        setNotice({
          title: `已清空 ${n} 条聊天原话`,
          detail: '已整理入档的个人档案文字均已安全保留。',
        });
      }
    } catch (e) {
      setNotice({
        title: '清理操作未完成',
        detail: e instanceof Error ? e.message : '请稍后重试',
      });
    }
  };

  const cleanMeta = (() => {
    const pName = currentPerson?.name ?? '她';
    switch (cleanAction) {
      case 'level1':
        return {
          title: '第 1 级：仅清空待确认队列？',
          detail: `清空「${pName}」尚未裁决的待确认项，不影响已保存手帐与任何聊天原话。`,
        };
      case 'level2':
        return {
          title: '第 2 级：重置自动提取档案？',
          detail: `清除由 AI 自动提取的记忆并将原话恢复为“未整理”，但保留你手写的条目与全部原话，方便换模型重提。`,
        };
      case 'level3':
        return {
          title: '第 3 级：清空聊天原话保留手帐？',
          detail: `删除导入的全部原始聊天记录以释放空间，但完整保留已整理出的个人档案文字。`,
        };
      case 'level4':
        return {
          title: '第 4 级：清空重置整份手帐？',
          detail: '将永久删除本机保存的档案、聊天原话与草稿，恢复至首次安装的全新状态。',
        };
      case 'clearKeys':
        return {
          title: '清除全部已保存 API Key？',
          detail: '将从设备钥匙串 / 本地存储移除所有服务商密钥，不影响手帐与聊天数据。',
        };
      default:
        return { title: '', detail: '' };
    }
  })();

  const visibleModelFeatures = MODEL_FEATURES.filter(
    (f) => assistantUnlocked || f.key !== 'reply',
  );

  return (
    <AppScreen>
      <SubPageHeader title="设置与数据中心" onBack={() => navigation.goBack()} />

      <PageScroll>
        {/* 外观主题偏好 */}
        <SectionHeader title="界面外观（柔和私密空间风）" />
        <View style={styles.themeRow}>
          {(
            [
              ['system', '跟随系统', Sparkles],
              ['light', '暖杏日间', Sun],
              ['dark', '可可夜读', Moon],
            ] as const
          ).map(([val, label, IconComp]) => {
            const active = preference === val;
            return (
              <Pressable
                key={val}
                onPress={() => setPreference(val as ThemePreference)}
                style={[
                  styles.themePill,
                  {
                    backgroundColor: active ? colors.accent : colors.surface,
                    borderColor: active ? colors.accent : colors.border,
                  },
                ]}
              >
                <IconComp
                  size={14}
                  color={active ? colors.onAccent : colors.inkSecondary}
                />
                <Text
                  style={[
                    typography.caption,
                    {
                      color: active ? colors.onAccent : colors.inkSecondary,
                      fontWeight: '600',
                    },
                  ]}
                >
                  {label}
                </Text>
              </Pressable>
            );
          })}
        </View>

        {/* AI 功能模型独立配置与 API Key 共享 */}
        <SectionHeader
          title="AI 模型与服务商密钥"
          actionLabel="清空密钥"
          onAction={() => setCleanAction('clearKeys')}
        />
        <Text
          style={[
            typography.micro,
            { color: colors.inkMuted, marginBottom: spacing.sm },
          ]}
        >
          同一服务商（DeepSeek / Gemini / 阿里云百炼 / OpenAI）的 API Key 保存一次即可跨功能自动复用，全程直连官方接口不经过第三方服务器。
        </Text>

        <SoftCard padded={false}>
          {visibleModelFeatures.map((feat, idx) => {
            const cfg = featureConfigs[feat.key];
            const preset = cfg
              ? MODEL_PROVIDERS.find((p) => p.key === cfg.provider)
              : undefined;
            return (
              <Pressable
                key={feat.key}
                onPress={() => setEditingFeature(feat.key)}
                style={[
                  styles.settingRow,
                  idx < visibleModelFeatures.length - 1 && {
                    borderBottomWidth: StyleSheet.hairlineWidth,
                    borderBottomColor: colors.border,
                  },
                ]}
              >
                <KeyRound
                  size={18}
                  color={cfg?.apiKey ? colors.sage : colors.accent}
                />
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    {feat.label}
                  </Text>
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    {cfg?.model
                      ? `${preset?.label ?? '兼容服务'} · ${cfg.model}`
                      : feat.subtitle}
                  </Text>
                </View>
                <ChevronRight size={16} color={colors.inkMuted} />
              </Pressable>
            );
          })}
        </SoftCard>

        {/* 仅在解锁隐蔽模块后展示回复人设与口令管理，平时完全无痕 */}
        {assistantUnlocked ? (
          <>
            <SectionHeader
              title="回复语气人设"
              actionLabel="新增人设"
              onAction={() => setAddingPersona(true)}
            />
            <SoftCard padded={false}>
              {personas.map((p, idx) => (
                <View
                  key={p.id}
                  style={[
                    styles.settingRow,
                    idx < personas.length - 1 && {
                      borderBottomWidth: StyleSheet.hairlineWidth,
                      borderBottomColor: colors.border,
                    },
                  ]}
                >
                  <View style={styles.flexOne}>
                    <Text
                      style={[typography.bodyMedium, { color: colors.ink }]}
                    >
                      {p.name}
                    </Text>
                    <Text
                      style={[typography.micro, { color: colors.inkMuted }]}
                    >
                      {p.instruction}
                    </Text>
                  </View>
                </View>
              ))}
            </SoftCard>

            <SectionHeader title="隐藏模块安全设置" />
            <SoftCard padded={false}>
              <Pressable
                onPress={() => setEditingPasscode(true)}
                style={[
                  styles.settingRow,
                  {
                    borderBottomWidth: StyleSheet.hairlineWidth,
                    borderBottomColor: colors.border,
                  },
                ]}
              >
                <Lock size={17} color={colors.accent} />
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    修改解锁口令
                  </Text>
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    连点首页顶栏小爱心 5 次后需要验证此口令（初始口令 520）
                  </Text>
                </View>
                <ChevronRight size={15} color={colors.inkMuted} />
              </Pressable>

              <Pressable
                onPress={() => {
                  lockAssistant();
                  setNotice({
                    title: '已重新隐藏回复模块',
                    detail: '底栏入口与相关设置项均已无痕隐藏。',
                  });
                }}
                style={styles.settingRow}
              >
                <EyeOff size={17} color={colors.inkSecondary} />
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    立即隐藏回复模块
                  </Text>
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    立即锁回隐藏状态（重启或刷新应用也会自动隐藏）
                  </Text>
                </View>
                <ChevronRight size={15} color={colors.inkMuted} />
              </Pressable>
            </SoftCard>
          </>
        ) : null}

        {/* 仅在尚未建立档案时展示一键初始化示例入口，严禁创建第二个人物 */}
        {!currentPerson ? (
          <>
            <SectionHeader title="示例体验" />
            <SoftCard>
              <Text style={[typography.body, { color: colors.inkSecondary }]}>
                当前尚未建立档案，可一键载入「小禾」示例手帐，预览完整的双栏表格、温柔红线横幅、心愿单原话溯源与回复画像效果。
              </Text>
              <PillButton
                label="载入「小禾」示例手帐"
                variant="soft"
                size="sm"
                onPress={async () => {
                  await seedDemoArchive(engine);
                  setNotice({
                    title: '已载入「小禾」示例手帐',
                    detail: '返回首页即可体验全套活文档排版、溯源气泡与智能回复画像。',
                  });
                }}
                style={{ alignSelf: 'flex-start', marginTop: spacing.md }}
              />
            </SoftCard>
          </>
        ) : null}

        {/* 4 级安全数据清理中心 */}
        <SectionHeader title="分级安全数据清理中心" />
        <SoftCard padded={false}>
          {currentPerson ? (
            <>
              <CleanItemRow
                title="第 1 级：清理待确认记录"
                subtitle="仅清空待确认列表，保留已入档手帐与全部原话"
                onPress={() => setCleanAction('level1')}
              />
              <CleanItemRow
                title="第 2 级：重置自动提取档案（保留原话与手写）"
                subtitle="清除 AI 提取结果并将原话恢复为未整理，方便换更强模型重新提炼"
                onPress={() => setCleanAction('level2')}
              />
              <CleanItemRow
                title="第 3 级：清空聊天原话（保留个人手帐文档）"
                subtitle="删除全部原始聊天记录释放空间，保留整理好的个人档案文字"
                onPress={() => setCleanAction('level3')}
              />
            </>
          ) : null}
          <CleanItemRow
            title="第 4 级：清空重置整份手帐全部数据"
            subtitle="彻底清除本机保存的专属档案、聊天原话与草稿，恢复初始态"
            danger
            isLast
            onPress={() => setCleanAction('level4')}
          />
        </SoftCard>
      </PageScroll>

      {/* 功能模型编辑弹窗 */}
      {editingFeature ? (
        <FeatureModelModal
          featureKey={editingFeature}
          onClose={() => setEditingFeature(null)}
          onSaved={async () => {
            setEditingFeature(null);
            await loadAllConfigs();
          }}
        />
      ) : null}

      {/* 新增自定义人设弹窗 */}
      <PromptModal
        visible={addingPersona}
        title="新增自定义语气人设"
        placeholder="用“名称：具体语气要求”格式输入，例如：宠溺男友：语气温柔笃定，多肯定她的情绪"
        onCancel={() => setAddingPersona(false)}
        onSubmit={async (raw) => {
          setAddingPersona(false);
          const sep = raw.indexOf('：') >= 0 ? raw.indexOf('：') : raw.indexOf(':');
          const name = sep > 0 ? raw.slice(0, sep).trim() : '自定义风格';
          const inst = sep > 0 ? raw.slice(sep + 1).trim() : raw.trim();
          try {
            await engine.upsertPersona({ name, instruction: inst });
          } catch (e) {
            setNotice({
              title: '保存失败',
              detail: e instanceof Error ? e.message : '',
            });
          }
        }}
      />

      {/* 修改解锁口令弹窗 */}
      <PromptModal
        visible={editingPasscode}
        title="设置新的解锁口令"
        placeholder="输入自定义数字或简短暗语"
        confirmLabel="保存口令"
        onCancel={() => setEditingPasscode(false)}
        onSubmit={async (next) => {
          setEditingPasscode(false);
          try {
            await updatePasscode(next);
            setNotice({ title: '已更新解锁口令' });
          } catch (e) {
            setNotice({
              title: '修改未完成',
              detail: e instanceof Error ? e.message : '',
            });
          }
        }}
      />

      {/* 4 级清理二次确认弹窗 */}
      <ConfirmModal
        visible={cleanAction !== null}
        title={cleanMeta.title}
        detail={cleanMeta.detail}
        confirmLabel="确认执行"
        destructive
        onCancel={() => setCleanAction(null)}
        onConfirm={executeClean}
      />

      <NoticeModal
        visible={notice !== null}
        title={notice?.title ?? ''}
        detail={notice?.detail}
        onClose={() => setNotice(null)}
      />
    </AppScreen>
  );
}

/**
 * 分级安全数据清理中心的单行操作卡片项。
 */
function CleanItemRow({
  title,
  subtitle,
  danger = false,
  isLast = false,
  onPress,
}: {
  title: string;
  subtitle: string;
  danger?: boolean;
  isLast?: boolean;
  onPress: () => void;
}) {
  const { colors } = useAppTheme();
  return (
    <Pressable
      onPress={onPress}
      style={({ pressed }) => [
        styles.settingRow,
        !isLast && {
          borderBottomWidth: StyleSheet.hairlineWidth,
          borderBottomColor: colors.border,
        },
        pressed && { backgroundColor: colors.surfaceSoft },
      ]}
    >
      <Trash2
        size={17}
        color={danger ? colors.danger : colors.inkSecondary}
      />
      <View style={styles.flexOne}>
        <Text
          style={[
            typography.bodyMedium,
            { color: danger ? colors.danger : colors.ink },
          ]}
        >
          {title}
        </Text>
        <Text style={[typography.micro, { color: colors.inkMuted }]}>
          {subtitle}
        </Text>
      </View>
      <ChevronRight size={15} color={colors.inkMuted} />
    </Pressable>
  );
}

/**
 * 单个 AI 功能的服务商切换、在线拉取模型目录与手动输入模型配置弹窗。
 */
function FeatureModelModal({
  featureKey,
  onClose,
  onSaved,
}: {
  featureKey: ModelFeatureKey;
  onClose: () => void;
  onSaved: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const meta = MODEL_FEATURES.find((f) => f.key === featureKey)!;

  const [provider, setProvider] = useState<ProviderKey>('deepseek');
  const [customBase, setCustomBase] = useState('');
  const [apiKey, setApiKey] = useState('');
  const [model, setModel] = useState('');
  const [fetchedModels, setFetchedModels] = useState<string[]>([]);
  const [fetchingCatalog, setFetchingCatalog] = useState(false);
  const [showCatalogSheet, setShowCatalogSheet] = useState(false);
  const [errorText, setErrorText] = useState<string | null>(null);

  useEffect(() => {
    (async () => {
      const creds = new CredentialManager();
      const existing = await creds.readFeatureConfig(featureKey);
      const initProvider =
        existing?.provider ??
        (meta.requireVision ? 'google' : 'deepseek');
      setProvider(initProvider);
      if (existing) {
        setModel(existing.model);
        setApiKey(existing.apiKey);
        if (initProvider === 'custom') setCustomBase(existing.base);
      } else {
        const pCred = await creds.readProviderCredential(initProvider);
        setApiKey(pCred.apiKey);
        if (initProvider === 'custom') setCustomBase(pCred.base);
        const preset = MODEL_PROVIDERS.find((p) => p.key === initProvider);
        const defModels = meta.requireVision
          ? preset?.suggestedVisionModels
          : preset?.suggestedTextModels;
        setModel(defModels?.[0] ?? '');
      }
    })();
  }, [featureKey, meta.requireVision]);

  const handleSwitchProvider = async (next: ProviderKey) => {
    setProvider(next);
    setErrorText(null);
    const creds = new CredentialManager();
    const pCred = await creds.readProviderCredential(next);
    setApiKey(pCred.apiKey);
    if (next === 'custom') setCustomBase(pCred.base);
    const preset = MODEL_PROVIDERS.find((p) => p.key === next);
    const suggestions = meta.requireVision
      ? preset?.suggestedVisionModels
      : preset?.suggestedTextModels;
    setModel(suggestions?.[0] ?? '');
  };

  const effectiveBase =
    provider === 'custom'
      ? customBase.trim()
      : (MODEL_PROVIDERS.find((p) => p.key === provider)?.defaultBase ?? '');

  const handleFetchCatalog = async () => {
    setFetchingCatalog(true);
    setErrorText(null);
    try {
      const list = await new AiService({
        provider,
        base: effectiveBase,
        model: model || 'probe',
        apiKey,
      }).fetchAvailableModels(meta.requireVision);
      if (list.length === 0) {
        setErrorText(
          meta.requireVision
            ? '该服务商账号下未查询到支持看图的模型，请切换 Gemini / OpenAI / 通义千问或手动输入模型名。'
            : '未返回模型列表，可直接手动输入模型 ID。',
        );
      } else {
        setFetchedModels(list);
        setShowCatalogSheet(true);
      }
    } catch (e) {
      setErrorText(e instanceof Error ? e.message : '拉取目录失败');
    } finally {
      setFetchingCatalog(false);
    }
  };

  const handleSave = async () => {
    setErrorText(null);
    try {
      await new CredentialManager().writeFeatureConfig(featureKey, {
        provider,
        base: effectiveBase,
        model,
        apiKey,
      });
      onSaved();
    } catch (e) {
      setErrorText(e instanceof Error ? e.message : '保存失败');
    }
  };

  const preset = MODEL_PROVIDERS.find((p) => p.key === provider);
  const quickModels = meta.requireVision
    ? (preset?.suggestedVisionModels ?? [])
    : (preset?.suggestedTextModels ?? []);

  return (
    <Modal visible transparent animationType="slide" onRequestClose={onClose}>
      <View style={[styles.modalBackdrop, { backgroundColor: colors.scrim }]}>
        <View
          style={[
            styles.configModalCard,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <Text style={[typography.sectionTitle, { color: colors.ink }]}>
            配置「{meta.label}」
          </Text>
          <Text
            style={[
              typography.micro,
              { color: colors.inkMuted, marginTop: 2 },
            ]}
          >
            {meta.subtitle}
          </Text>

          <ScrollView style={{ maxHeight: 430, marginTop: spacing.md }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: 6 },
              ]}
            >
              选择服务商
            </Text>
            <View style={styles.providerGrid}>
              {MODEL_PROVIDERS.map((p) => {
                const active = provider === p.key;
                return (
                  <Pressable
                    key={p.key}
                    onPress={() => handleSwitchProvider(p.key)}
                    style={[
                      styles.providerChip,
                      {
                        backgroundColor: active
                          ? colors.accent
                          : colors.surfaceSoft,
                      },
                    ]}
                  >
                    <Text
                      style={[
                        typography.micro,
                        {
                          color: active ? colors.onAccent : colors.inkSecondary,
                          fontWeight: '600',
                        },
                      ]}
                    >
                      {p.label}
                    </Text>
                  </Pressable>
                );
              })}
            </View>

            {provider === 'custom' ? (
              <View style={{ marginTop: spacing.md }}>
                <Text
                  style={[
                    typography.caption,
                    { color: colors.inkSecondary, marginBottom: 4 },
                  ]}
                >
                  HTTPS 接口基础地址
                </Text>
                <SoftTextField
                  value={customBase}
                  onChangeText={setCustomBase}
                  placeholder="https://你的兼容网关域名/v1"
                />
              </View>
            ) : null}

            <View style={{ marginTop: spacing.md }}>
              <Text
                style={[
                  typography.caption,
                  { color: colors.inkSecondary, marginBottom: 4 },
                ]}
              >
                API Key（保存在本机安全存储并同厂家自动共享）
              </Text>
              <SoftTextField
                value={apiKey}
                onChangeText={setApiKey}
                placeholder="sk-..."
                secureTextEntry
              />
            </View>

            <View style={{ marginTop: spacing.md }}>
              <View style={styles.betweenHeader}>
                <Text
                  style={[typography.caption, { color: colors.inkSecondary }]}
                >
                  模型 ID（可点选推荐、在线拉取或直接手动输入）
                </Text>
                <Pressable
                  disabled={fetchingCatalog}
                  onPress={handleFetchCatalog}
                >
                  <Text style={[typography.micro, { color: colors.accent }]}>
                    {fetchingCatalog ? '正在读取目录…' : '在线获取目录'}
                  </Text>
                </Pressable>
              </View>
              <SoftTextField
                value={model}
                onChangeText={setModel}
                placeholder="例如：deepseek-chat / gemini-2.5-flash"
              />
              {quickModels.length > 0 ? (
                <View style={styles.providerGrid}>
                  {quickModels.map((mId) => (
                    <Pressable
                      key={mId}
                      onPress={() => setModel(mId)}
                      style={[
                        styles.providerChip,
                        {
                          backgroundColor:
                            model.trim() === mId
                              ? colors.accentSoft
                              : colors.chipBg,
                          marginTop: 6,
                        },
                      ]}
                    >
                      <Text
                        style={[
                          typography.micro,
                          {
                            color:
                              model.trim() === mId
                                ? colors.accent
                                : colors.inkSecondary,
                          },
                        ]}
                      >
                        {mId}
                      </Text>
                    </Pressable>
                  ))}
                </View>
              ) : null}
            </View>

            {errorText ? (
              <Text
                style={[
                  typography.caption,
                  { color: colors.danger, marginTop: spacing.sm },
                ]}
              >
                {errorText}
              </Text>
            ) : null}
          </ScrollView>

          <View style={styles.modalBtnRow}>
            <PillButton
              label="取消"
              variant="outline"
              onPress={onClose}
              style={styles.flexOne}
            />
            <PillButton
              label="保存配置"
              onPress={handleSave}
              style={styles.flexOne}
            />
          </View>
        </View>
      </View>

      <ActionSheetModal
        visible={showCatalogSheet}
        title="从账号可用模型中选择"
        options={fetchedModels.map((m) => ({ key: m, label: m }))}
        onClose={() => setShowCatalogSheet(false)}
        onSelect={(picked) => {
          setShowCatalogSheet(false);
          setModel(picked);
        }}
      />
    </Modal>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  themeRow: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  themePill: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    minHeight: 42,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  settingRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.lg,
    paddingVertical: 14,
  },
  modalBackdrop: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.lg,
  },
  configModalCard: {
    width: '100%',
    maxWidth: 460,
    borderRadius: radii.xl,
    borderWidth: 1,
    padding: spacing.xl,
  },
  providerGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.xs,
  },
  providerChip: {
    paddingHorizontal: 11,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  betweenHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginBottom: 4,
  },
  modalBtnRow: {
    flexDirection: 'row',
    gap: spacing.md,
    marginTop: spacing.xl,
  },
});
