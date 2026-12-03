import React, { useEffect, useMemo, useState } from 'react';
import {
  Image,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  View,
} from 'react-native';
import { useNavigation } from '@react-navigation/native';
import {
  NativeStackNavigationProp,
  NativeStackScreenProps,
} from '@react-navigation/native-stack';
import {
  Check,
  CheckSquare,
  Copy,
  Eye,
  EyeOff,
  ImagePlus,
  Layers,
  Pencil,
  RotateCcw,
  Sparkles,
  Square,
  Wand2,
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
  ConfirmModal,
  NoticeModal,
  PromptModal,
} from '@/components/ui/FeedbackModals';
import {
  CredentialManager,
  supportsDirectVision,
} from '@/data/credentialStore';
import { useJournalStore } from '@/data/journalStore';
import { useStealthStore } from '@/data/stealthStore';
import { buildProfileDigest, ProfileReplyDigest } from '@/domain/markdown';
import { getSectionDef, isHerValidMemory } from '@/domain/sections';
import {
  ChatMessage,
  ModelEndpointConfig,
  ReplyCandidate,
  ReplySceneKey,
} from '@/domain/types';
import { formatDateLabel } from '@/domain/utils';
import { SubPageHeader } from '@/features/notebook/MemoryDetailScreen';
import { RootStackParamList } from '@/navigation/types';
import { AiService, REPLY_SCENES } from '@/services/aiService';
import {
  copyTextToClipboard,
  pickChatScreenshots,
  PickedScreenshotItem,
} from '@/services/devicePickers';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

type NavProp = NativeStackNavigationProp<RootStackParamList>;

const SCENE_KEYS = Object.keys(REPLY_SCENES) as ReplySceneKey[];

/**
 * 智能回复工作台核心视图：
 * 草稿实时持久化防丢、自动挂载人物活文档画像、支持 6 大场景切换、纯文本模型识图协同与单条微调重写。
 */
export function ReplyWorkbench({
  personId,
  sourceMessage,
  standalone = false,
}: {
  personId: string;
  sourceMessage?: ChatMessage;
  standalone?: boolean;
}) {
  const { colors } = useAppTheme();
  const navigation = useNavigation<NavProp>();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);
  const lockAssistant = useStealthStore((s) => s.lockAssistant);

  const savedDraft = useMemo(
    () => engine?.getReplyDraft(personId),
    [engine, personId, revision],
  );

  const [personaId, setPersonaId] = useState(savedDraft?.personaId ?? 'warm');
  const [sceneKey, setSceneKey] = useState<ReplySceneKey>(
    savedDraft?.sceneKey ?? 'auto',
  );
  const [autoProfile, setAutoProfile] = useState(
    savedDraft?.autoProfile ?? true,
  );
  const [autoRecent, setAutoRecent] = useState(savedDraft?.autoRecent ?? true);
  const [inputText, setInputText] = useState(
    sourceMessage ? sourceMessage.text : (savedDraft?.input ?? ''),
  );
  const [notesText, setNotesText] = useState(
    sourceMessage ? '' : (savedDraft?.notes ?? ''),
  );
  const [options, setOptions] = useState<ReplyCandidate[]>(
    sourceMessage ? [] : [...(savedDraft?.options ?? [])],
  );
  const [generatedFor, setGeneratedFor] = useState(
    sourceMessage ? '' : (savedDraft?.generatedFor ?? ''),
  );
  const [screenshots, setScreenshots] = useState<PickedScreenshotItem[]>([]);

  const [busy, setBusy] = useState(false);
  const [refiningIdx, setRefiningIdx] = useState<number | null>(null);
  const [editingIdx, setEditingIdx] = useState<number | null>(null);
  const [editingText, setEditingText] = useState('');
  const [tweakTargetIdx, setTweakTargetIdx] = useState<number | null>(null);
  const [showDigestModal, setShowDigestModal] = useState(false);

  const [visionConfirm, setVisionConfirm] = useState<{
    replyCfg: ModelEndpointConfig;
    visionCfg?: ModelEndpointConfig;
  } | null>(null);
  const [notice, setNotice] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  // 当切换查看不同人物档案时，自动切换恢复对应人物保存的草稿。
  useEffect(() => {
    if (!engine || standalone) return;
    const d = engine.getReplyDraft(personId);
    setPersonaId(d.personaId);
    setSceneKey(d.sceneKey);
    setAutoProfile(d.autoProfile);
    setAutoRecent(d.autoRecent);
    setInputText(d.input);
    setNotesText(d.notes);
    setOptions([...d.options]);
    setGeneratedFor(d.generatedFor);
    setScreenshots([]);
  }, [engine, personId, standalone]);

  if (!engine) return null;

  const personas = engine.getPersonas();
  const activePersona =
    personas.find((p) => p.id === personaId) ?? personas[0];
  const person = engine.getPerson(personId);
  const allMemories = engine.getMemories(personId);
  const profileDigest = useMemo(
    () => buildProfileDigest(person, allMemories),
    [person, allMemories],
  );

  const contextIds = savedDraft?.contextMessageIds ?? [];
  const extraMemIds = savedDraft?.extraMemoryIds ?? [];

  /**
   * 实时持久化草稿（独立弹窗模式不覆盖主页签草稿输入框）。
   */
  const persistDraft = async (patch?: {
    personaId?: string;
    sceneKey?: ReplySceneKey;
    autoProfile?: boolean;
    autoRecent?: boolean;
    input?: string;
    notes?: string;
    options?: ReadonlyArray<ReplyCandidate>;
    generatedFor?: string;
  }) => {
    await engine.saveReplyDraft(personId, {
      personaId: patch?.personaId ?? personaId,
      sceneKey: patch?.sceneKey ?? sceneKey,
      autoProfile: patch?.autoProfile ?? autoProfile,
      autoRecent: patch?.autoRecent ?? autoRecent,
      ...(!standalone
        ? {
            input: patch?.input ?? inputText,
            notes: patch?.notes ?? notesText,
            options: patch?.options ?? options,
            generatedFor: patch?.generatedFor ?? generatedFor,
          }
        : {}),
    });
  };

  /**
   * 计算本次实际注入给模型的对话上下文（手选优先，否则自动挂载同会话最近 6 条消息）。
   */
  const resolveContextMessages = (): ChatMessage[] => {
    const all = engine.getOrderedMessages(personId);
    if (contextIds.length > 0) {
      const set = new Set(contextIds);
      return all.filter((m) => set.has(m.id));
    }
    if (!autoRecent || all.length === 0) return [];
    if (sourceMessage) {
      const thread = all.filter(
        (m) =>
          m.platform === sourceMessage.platform &&
          m.chatId === sourceMessage.chatId,
      );
      const idx = thread.findIndex((m) => m.id === sourceMessage.id);
      return idx > 0 ? thread.slice(Math.max(0, idx - 6), idx) : [];
    }
    const last = all[all.length - 1];
    const recentThread = all.filter(
      (m) => m.platform === last.platform && m.chatId === last.chatId,
    );
    return recentThread.slice(-6);
  };

  /**
   * 用户主动点击「清空本轮」时清空输入、备注、截图与候选卡片，保留人设与开关偏好。
   */
  const handleClearRound = async () => {
    setInputText('');
    setNotesText('');
    setScreenshots([]);
    setOptions([]);
    setGeneratedFor('');
    setEditingIdx(null);
    if (!standalone) {
      await persistDraft({
        input: '',
        notes: '',
        options: [],
        generatedFor: '',
      });
    }
  };

  const handlePickScreenshots = async () => {
    if (busy) return;
    try {
      const added = await pickChatScreenshots();
      if (added.length > 0) {
        setScreenshots((prev) => [...prev, ...added]);
      }
    } catch (e) {
      setNotice({
        title: '添加截图未完成',
        detail: e instanceof Error ? e.message : '无法打开相册',
      });
    }
  };

  /**
   * 准备生成候选回复：若携带聊天截图且当前回复模型为纯文本模型（如 DeepSeek），自动校验截图识别协同模型并弹窗确认。
   */
  const prepareGenerate = async () => {
    if (busy || refiningIdx !== null) return;
    if (!inputText.trim() && screenshots.length === 0) {
      setNotice({
        title: '请先提供对方消息',
        detail: '请粘贴或输入她说的话，或添加聊天截图。',
      });
      return;
    }

    const creds = new CredentialManager();
    const replyCfg = await creds.readFeatureConfig('reply');
    if (!replyCfg || !replyCfg.apiKey.trim() || !replyCfg.model.trim()) {
      setNotice({
        title: '请先配置「智能回复助手」模型',
        detail: '请前往右上角「设置 → 智能回复助手」配置模型名称与 API Key。',
      });
      return;
    }

    if (screenshots.length > 0) {
      if (supportsDirectVision(replyCfg)) {
        setVisionConfirm({ replyCfg });
        return;
      }
      const sCfg = await creds.readFeatureConfig('screenshot');
      if (sCfg && sCfg.apiKey.trim() && sCfg.model.trim()) {
        setVisionConfirm({ replyCfg, visionCfg: sCfg });
        return;
      }
      setNotice({
        title: '当前回复模型不支持直接看图',
        detail:
          '你当前使用的是纯文本回复模型（如 DeepSeek）。请先在「设置 → 聊天截图识别」配置一个视觉模型以开启自动协同识图拟稿，或更换支持看图的回复模型。',
      });
      return;
    }

    await executeGenerate(replyCfg);
  };

  const executeGenerate = async (
    replyCfg: ModelEndpointConfig,
    visionCfg?: ModelEndpointConfig,
  ) => {
    setVisionConfirm(null);
    setBusy(true);
    try {
      await persistDraft();
      let promptBody = inputText.trim();
      let directScreens = screenshots.map((s) => s.base64);

      if (screenshots.length > 0 && visionCfg) {
        const visionAi = new AiService(visionCfg);
        const lines: string[] = [];
        for (const img of screenshots) {
          const bubbles = await visionAi.transcribeChatScreenshot(
            img.base64,
            '微信',
          );
          for (const b of bubbles) {
            lines.push(`${b.speaker}：${b.text}`);
          }
        }
        if (lines.length > 0) {
          const transcript = `【聊天截图对话记录】\n${lines.join('\n')}`;
          promptBody = promptBody
            ? `${transcript}\n\n【补充说明】\n${promptBody}`
            : transcript;
        }
        directScreens = [];
      }

      const extraMems = allMemories.filter(
        (m) => m.status === 'saved' && extraMemIds.includes(m.id),
      );
      const replyAi = new AiService(replyCfg);
      const candidates = await replyAi.generateReplies({
        persona: activePersona,
        input: promptBody,
        contextMessages: resolveContextMessages(),
        extraMemories: extraMems,
        screenshotsBase64: directScreens,
        notes: notesText,
        sceneKey,
        profileDigest: autoProfile ? profileDigest : undefined,
      });

      const summaryTag = [
        activePersona.name,
        REPLY_SCENES[sceneKey].label,
        autoProfile && Object.keys(profileDigest).length > 0 ? '含档案画像' : '',
        screenshots.length > 0 ? `${screenshots.length} 张截图` : '',
      ]
        .filter(Boolean)
        .join(' · ');

      setOptions(candidates);
      setGeneratedFor(summaryTag);
      setEditingIdx(null);
      await persistDraft({ options: candidates, generatedFor: summaryTag });
    } catch (e) {
      setNotice({
        title: '生成回复失败',
        detail: e instanceof Error ? e.message : '请检查网络与模型设置',
      });
    } finally {
      setBusy(false);
    }
  };

  /**
   * 对单条候选回复按微调指令快速改写。
   */
  const executeRefine = async (idx: number, tweak: string) => {
    const target = options[idx];
    if (!target) return;
    setRefiningIdx(idx);
    try {
      const replyCfg = await new CredentialManager().readFeatureConfig('reply');
      if (!replyCfg || !replyCfg.apiKey.trim()) {
        throw new Error('请先配置智能回复模型。');
      }
      const nextText = await new AiService(replyCfg).refineSingleReply({
        persona: activePersona,
        originalText: target.text,
        tweakInstruction: tweak,
        incomingMessage: inputText,
        profileDigest: autoProfile ? profileDigest : undefined,
      });
      const updated = options.map((opt, i) =>
        i === idx ? { ...opt, text: nextText } : opt,
      );
      setOptions(updated);
      await persistDraft({ options: updated });
    } catch (e) {
      setNotice({
        title: '微调未完成',
        detail: e instanceof Error ? e.message : '请稍后重试',
      });
    } finally {
      setRefiningIdx(null);
    }
  };

  const digestCount =
    (profileDigest.strictTaboos?.length ?? 0) +
    (profileDigest.myCommunicationRules?.length ?? 0) +
    (profileDigest.coaxAndConflictGuide?.length ?? 0) +
    (profileDigest.likes?.length ?? 0) +
    (profileDigest.dislikesAndAllergies?.length ?? 0);

  return (
    <>
      <PageScroll>
        {/* 一键重新隐藏回复模块快捷条（仅在主工作台展示） */}
        {!standalone ? (
          <View style={styles.stealthTopRow}>
            <Text style={[typography.micro, { color: colors.inkMuted }]}>
              已临时解锁 · 重开应用将自动隐藏
            </Text>
            <PillButton
              size="sm"
              variant="outline"
              label="立即隐藏"
              icon={<EyeOff size={13} color={colors.inkSecondary} />}
              onPress={lockAssistant}
            />
          </View>
        ) : null}

        {/* 档案画像与上下文自动挂载状态卡 */}
        <SoftCard style={{ marginTop: spacing.xs }}>
          <View style={styles.switchRow}>
            <Pressable
              style={styles.flexOne}
              onPress={() => setShowDigestModal(true)}
            >
              <View style={styles.inlineTitleRow}>
                <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                  自动挂载她的档案画像
                </Text>
                <Eye size={14} color={colors.accent} />
              </View>
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                {autoProfile
                  ? `已关联 ${digestCount} 项红线/习惯/喜好（轻点预览明细）`
                  : '已关闭画像注入'}
              </Text>
            </Pressable>
            <Switch
              value={autoProfile}
              onValueChange={(v) => {
                setAutoProfile(v);
                persistDraft({ autoProfile: v });
              }}
              trackColor={{ false: colors.border, true: colors.accent }}
            />
          </View>

          <View
            style={[
              styles.divider,
              { backgroundColor: colors.border },
            ]}
          />

          <View style={styles.switchRow}>
            <View style={styles.flexOne}>
              <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                自动附带最近对话上下文
              </Text>
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                {contextIds.length > 0
                  ? `已手动挑选 ${contextIds.length} 条原话与 ${extraMemIds.length} 条记忆`
                  : autoRecent
                    ? '默认自动带上最近 6 条连贯原话'
                    : '不附带历史对话'}
              </Text>
            </View>
            <PillButton
              size="sm"
              variant="soft"
              label="挑参考"
              icon={<Layers size={13} color={colors.accent} />}
              onPress={() =>
                navigation.navigate('ContextPicker', {
                  personId,
                  sourceMessageId: sourceMessage?.id,
                })
              }
            />
          </View>
        </SoftCard>

        {/* 6 大沟通场景切换胶囊 */}
        <SectionHeader title="沟通场景" />
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={styles.horizontalPills}
        >
          {SCENE_KEYS.map((key) => {
            const active = sceneKey === key;
            return (
              <Pressable
                key={key}
                onPress={() => {
                  setSceneKey(key);
                  persistDraft({ sceneKey: key });
                }}
                style={[
                  styles.choicePill,
                  {
                    backgroundColor: active ? colors.accent : colors.surface,
                    borderColor: active ? colors.accent : colors.border,
                  },
                ]}
              >
                <Text
                  style={[
                    typography.caption,
                    { color: active ? colors.onAccent : colors.inkSecondary },
                  ]}
                >
                  {REPLY_SCENES[key].label}
                </Text>
              </Pressable>
            );
          })}
        </ScrollView>

        {/* 语气人设切换胶囊 */}
        <SectionHeader title="回复语气人设" />
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={styles.horizontalPills}
        >
          {personas.map((p) => {
            const active = activePersona?.id === p.id;
            return (
              <Pressable
                key={p.id}
                onPress={() => {
                  setPersonaId(p.id);
                  persistDraft({ personaId: p.id });
                }}
                style={[
                  styles.choicePill,
                  {
                    backgroundColor: active
                      ? colors.accentSoft
                      : colors.surface,
                    borderColor: active ? colors.accent : colors.border,
                  },
                ]}
              >
                <Text
                  style={[
                    typography.caption,
                    {
                      color: active ? colors.accent : colors.inkSecondary,
                      fontWeight: active ? '700' : '500',
                    },
                  ]}
                >
                  {p.name}
                </Text>
              </Pressable>
            );
          })}
        </ScrollView>

        {/* 对方消息输入与防丢清空控制 */}
        <SectionHeader
          title="她说的话 / 聊天截图"
          actionLabel="清空本轮"
          onAction={
            inputText || notesText || screenshots.length > 0 || options.length > 0
              ? handleClearRound
              : undefined
          }
        />

        <SoftTextField
          value={inputText}
          onChangeText={(t) => {
            setInputText(t);
            if (!standalone) persistDraft({ input: t });
          }}
          placeholder="粘贴她刚发来的消息，或直接上传聊天截图…"
          multiline
          minLines={3}
        />

        {screenshots.length > 0 ? (
          <ScrollView
            horizontal
            showsHorizontalScrollIndicator={false}
            style={{ marginTop: spacing.sm }}
          >
            {screenshots.map((img, idx) => (
              <View key={img.id} style={styles.thumbBox}>
                <Image source={{ uri: img.uri }} style={styles.thumbImg} />
                <Pressable
                  onPress={() =>
                    setScreenshots((prev) => prev.filter((_, i) => i !== idx))
                  }
                  style={[
                    styles.removeTag,
                    { backgroundColor: colors.dangerSoft },
                  ]}
                >
                  <Text style={[typography.micro, { color: colors.danger }]}>
                    移除
                  </Text>
                </Pressable>
              </View>
            ))}
          </ScrollView>
        ) : null}

        <View style={{ marginTop: spacing.sm }}>
          <SoftTextField
            value={notesText}
            onChangeText={(t) => {
              setNotesText(t);
              if (!standalone) persistDraft({ notes: t });
            }}
            placeholder="补充幕后背景或嘱咐（选填，例如：是我迟到了半小时，想诚恳认错）"
          />
        </View>

        <View style={styles.ctaRow}>
          <PillButton
            label="添加截图"
            variant="soft"
            icon={<ImagePlus size={16} color={colors.accent} />}
            disabled={busy}
            onPress={handlePickScreenshots}
          />
          <PillButton
            label={busy ? '正在结合画像拟稿…' : '生成 3 条候选回复'}
            size="lg"
            loading={busy}
            icon={<Sparkles size={17} color={colors.onAccent} />}
            onPress={prepareGenerate}
            style={styles.flexOne}
          />
        </View>

        {/* 3 条候选回复展示、就地编辑、一键复制与微调重写 */}
        {options.length > 0 ? (
          <View style={{ marginTop: spacing.xl }}>
            <View style={styles.resultHeader}>
              <Text style={[typography.sectionTitle, { color: colors.ink }]}>
                候选回复
              </Text>
              {generatedFor ? (
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  {generatedFor}
                </Text>
              ) : null}
            </View>

            {options.map((opt, idx) => {
              const isEditing = editingIdx === idx;
              const isRefining = refiningIdx === idx;

              return (
                <SoftCard key={`${idx}-${opt.label}`} style={styles.optionCard}>
                  <View style={styles.optionTopRow}>
                    <View
                      style={[
                        styles.strategyBadge,
                        { backgroundColor: colors.accentSoft },
                      ]}
                    >
                      <Text
                        style={[
                          typography.micro,
                          { color: colors.accent, fontWeight: '700' },
                        ]}
                      >
                        {opt.label}
                      </Text>
                    </View>
                    {opt.tip ? (
                      <Text
                        style={[
                          typography.micro,
                          { color: colors.inkMuted },
                          styles.flexOne,
                        ]}
                        numberOfLines={1}
                      >
                        {opt.tip}
                      </Text>
                    ) : null}
                  </View>

                  {isEditing ? (
                    <View style={{ marginTop: spacing.sm }}>
                      <SoftTextField
                        value={editingText}
                        onChangeText={setEditingText}
                        multiline
                        minLines={2}
                        autoFocus
                      />
                      <View style={styles.optionBtnsRow}>
                        <PillButton
                          size="sm"
                          variant="outline"
                          label="取消"
                          onPress={() => setEditingIdx(null)}
                        />
                        <PillButton
                          size="sm"
                          label="保存修改"
                          icon={<Check size={13} color={colors.onAccent} />}
                          onPress={async () => {
                            const next = options.map((item, i) =>
                              i === idx
                                ? { ...item, text: editingText.trim() || item.text }
                                : item,
                            );
                            setOptions(next);
                            setEditingIdx(null);
                            await persistDraft({ options: next });
                          }}
                        />
                      </View>
                    </View>
                  ) : (
                    <>
                      <Text
                        style={[
                          typography.bodyMedium,
                          { color: colors.ink, marginTop: spacing.sm },
                        ]}
                      >
                        {opt.text}
                      </Text>

                      <View style={styles.optionBtnsRow}>
                        <PillButton
                          size="sm"
                          variant="primary"
                          label="复制发送"
                          icon={<Copy size={13} color={colors.onAccent} />}
                          onPress={async () => {
                            await copyTextToClipboard(opt.text);
                            setNotice({
                              title: '已复制回复正文',
                              detail: '可直接切回微信 / 抖音粘贴发送。',
                            });
                          }}
                        />
                        <PillButton
                          size="sm"
                          variant="soft"
                          label={isRefining ? '重写中…' : '微调重写'}
                          loading={isRefining}
                          icon={<Wand2 size={13} color={colors.accent} />}
                          onPress={() => setTweakTargetIdx(idx)}
                        />
                        <PillButton
                          size="sm"
                          variant="outline"
                          label="手动改字"
                          icon={<Pencil size={13} color={colors.ink} />}
                          onPress={() => {
                            setEditingIdx(idx);
                            setEditingText(opt.text);
                          }}
                        />
                      </View>
                    </>
                  )}
                </SoftCard>
              );
            })}

            <PillButton
              label="换一批思路重新生成"
              variant="outline"
              fullWidth
              icon={<RotateCcw size={15} color={colors.ink} />}
              disabled={busy}
              onPress={prepareGenerate}
              style={{ marginTop: spacing.sm }}
            />
          </View>
        ) : null}
      </PageScroll>

      {/* 画像摘要透明预览弹窗 */}
      <DigestPreviewModal
        visible={showDigestModal}
        digest={profileDigest}
        onClose={() => setShowDigestModal(false)}
      />

      {/* 微调指令输入弹窗 */}
      <PromptModal
        visible={tweakTargetIdx !== null}
        title="希望怎么微调这条回复？"
        placeholder="例如：再简短自然一点 / 语气更温柔诚恳 / 加上周末带她喝果茶"
        confirmLabel="开始重写"
        onCancel={() => setTweakTargetIdx(null)}
        onSubmit={(instruction) => {
          const idx = tweakTargetIdx;
          setTweakTargetIdx(null);
          if (idx !== null) {
            executeRefine(idx, instruction);
          }
        }}
      />

      {/* 截图协同拟稿二次确认 */}
      <ConfirmModal
        visible={visionConfirm !== null}
        title={`发送 ${screenshots.length} 张截图并生成回复？`}
        detail={
          visionConfirm?.visionCfg
            ? `当前回复模型为纯文本模型，系统将先用「截图识别」模型（${visionConfirm.visionCfg.model}）转写图中对话气泡，再交由 ${visionConfirm.replyCfg.model} 结合档案画像拟稿。`
            : `将把所选截图、对话上下文及人物画像发往 ${visionConfirm?.replyCfg.model ?? ''} 拟定 3 条回复。`
        }
        confirmLabel="生成回复"
        onCancel={() => setVisionConfirm(null)}
        onConfirm={() => {
          if (visionConfirm) {
            executeGenerate(visionConfirm.replyCfg, visionConfirm.visionCfg);
          }
        }}
      />

      <NoticeModal
        visible={notice !== null}
        title={notice?.title ?? ''}
        detail={notice?.detail}
        onClose={() => setNotice(null)}
      />
    </>
  );
}

/**
 * 独立路由进入的「帮我回这句」页面。
 */
export function ReplyStandaloneScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'ReplyStandalone'>) {
  const { personId, sourceMessageId } = route.params;
  const engine = useJournalStore((s) => s.engine);
  const msg =
    engine && sourceMessageId
      ? engine.getMessage(personId, sourceMessageId)
      : undefined;

  return (
    <AppScreen>
      <SubPageHeader title="帮我回这句" onBack={() => navigation.goBack()} />
      <ReplyWorkbench personId={personId} sourceMessage={msg} standalone />
    </AppScreen>
  );
}

/**
 * 手动挑选跨会话参考原话与额外档案条目的选择器页面。
 */
export function ContextPickerScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'ContextPicker'>) {
  const { personId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);

  const draft = engine?.getReplyDraft(personId);
  const [msgSet, setMsgSet] = useState<Set<string>>(
    new Set(draft?.contextMessageIds ?? []),
  );
  const [memSet, setMemSet] = useState<Set<string>>(
    new Set(draft?.extraMemoryIds ?? []),
  );
  const [tab, setTab] = useState<'messages' | 'memories'>('messages');

  if (!engine) return null;

  const recentMessages = [...engine.getOrderedMessages(personId)]
    .reverse()
    .slice(0, 120);
  const validMemories = engine
    .getMemories(personId)
    .filter((f) => f.status === 'saved' && isHerValidMemory(f));

  const handleConfirm = async () => {
    await engine.saveReplyDraft(personId, {
      contextMessageIds: Array.from(msgSet),
      extraMemoryIds: Array.from(memSet),
    });
    navigation.goBack();
  };

  return (
    <AppScreen>
      <SubPageHeader
        title="挑选回复参考上下文"
        onBack={() => navigation.goBack()}
        right={
          <Pressable
            onPress={() => {
              setMsgSet(new Set());
              setMemSet(new Set());
            }}
          >
            <Text style={[typography.caption, { color: colors.danger }]}>
              清空
            </Text>
          </Pressable>
        }
      />
      <View style={styles.pickerContainer}>
        <View
          style={[
            styles.pickerTabs,
            { backgroundColor: colors.surfaceSoft, borderColor: colors.border },
          ]}
        >
          <Pressable
            onPress={() => setTab('messages')}
            style={[
              styles.pickerTabItem,
              tab === 'messages' && { backgroundColor: colors.surface },
            ]}
          >
            <Text style={[typography.caption, { color: colors.ink }]}>
              聊天原话 ({msgSet.size})
            </Text>
          </Pressable>
          <Pressable
            onPress={() => setTab('memories')}
            style={[
              styles.pickerTabItem,
              tab === 'memories' && { backgroundColor: colors.surface },
            ]}
          >
            <Text style={[typography.caption, { color: colors.ink }]}>
              重点档案 ({memSet.size})
            </Text>
          </Pressable>
        </View>

        <ScrollView style={styles.flexOne}>
          {tab === 'messages'
            ? recentMessages.map((m) => {
                const checked = msgSet.has(m.id);
                return (
                  <Pressable
                    key={m.id}
                    onPress={() =>
                      setMsgSet((prev) => {
                        const next = new Set(prev);
                        if (next.has(m.id)) next.delete(m.id);
                        else next.add(m.id);
                        return next;
                      })
                    }
                    style={[
                      styles.pickRow,
                      { borderBottomColor: colors.border },
                    ]}
                  >
                    {checked ? (
                      <CheckSquare size={18} color={colors.accent} />
                    ) : (
                      <Square size={18} color={colors.inkMuted} />
                    )}
                    <View style={styles.flexOne}>
                      <Text
                        numberOfLines={2}
                        style={[typography.body, { color: colors.ink }]}
                      >
                        {m.text}
                      </Text>
                      <Text
                        style={[typography.micro, { color: colors.inkMuted }]}
                      >
                        {m.speaker} · {m.platform} · {formatDateLabel(m.time)}
                      </Text>
                    </View>
                  </Pressable>
                );
              })
            : validMemories.map((f) => {
                const checked = memSet.has(f.id);
                return (
                  <Pressable
                    key={f.id}
                    onPress={() =>
                      setMemSet((prev) => {
                        const next = new Set(prev);
                        if (next.has(f.id)) next.delete(f.id);
                        else next.add(f.id);
                        return next;
                      })
                    }
                    style={[
                      styles.pickRow,
                      { borderBottomColor: colors.border },
                    ]}
                  >
                    {checked ? (
                      <CheckSquare size={18} color={colors.accent} />
                    ) : (
                      <Square size={18} color={colors.inkMuted} />
                    )}
                    <View style={styles.flexOne}>
                      <Text style={[typography.body, { color: colors.ink }]}>
                        {f.slot}：{f.summary}
                      </Text>
                      <Text
                        style={[typography.micro, { color: colors.inkMuted }]}
                      >
                        {getSectionDef(f.section).title}
                      </Text>
                    </View>
                  </Pressable>
                );
              })}
        </ScrollView>

        <PillButton
          label={`确认使用参考（${msgSet.size + memSet.size} 项）`}
          size="lg"
          fullWidth
          onPress={handleConfirm}
          style={{ marginTop: spacing.md }}
        />
      </View>
    </AppScreen>
  );
}

/**
 * 弹窗展示当前自动注入给回复模型的完整画像内容。
 */
function DigestPreviewModal({
  visible,
  digest,
  onClose,
}: {
  visible: boolean;
  digest: ProfileReplyDigest;
  onClose: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const blocks: Array<{ title: string; items: ReadonlyArray<string> }> = [];

  if (digest.coreMotto) {
    blocks.push({ title: '核心守护目标', items: [digest.coreMotto] });
  }
  if (digest.strictTaboos?.length) {
    blocks.push({ title: '绝对雷点红线（严禁触碰）', items: digest.strictTaboos });
  }
  if (digest.myCommunicationRules?.length) {
    blocks.push({
      title: '我的沟通改进准则与承诺',
      items: digest.myCommunicationRules,
    });
  }
  if (digest.coaxAndConflictGuide?.length) {
    blocks.push({
      title: '哄她流程与情绪原则',
      items: digest.coaxAndConflictGuide,
    });
  }
  if (digest.likes?.length) {
    blocks.push({ title: '她的喜好', items: digest.likes });
  }
  if (digest.dislikesAndAllergies?.length) {
    blocks.push({ title: '不喜欢与忌口', items: digest.dislikesAndAllergies });
  }

  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onClose}>
      <View style={[styles.modalBackdrop, { backgroundColor: colors.scrim }]}>
        <View
          style={[
            styles.digestModalCard,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <Text style={[typography.sectionTitle, { color: colors.ink }]}>
            已自动挂载的档案画像
          </Text>
          <ScrollView style={{ maxHeight: 380, marginTop: spacing.md }}>
            {blocks.length === 0 ? (
              <Text style={[typography.body, { color: colors.inkSecondary }]}>
                当前人物档案暂无已保存条目。整理聊天记录或手动添加雷点、喜好后，回复助手会自动在此挂载。
              </Text>
            ) : (
              blocks.map((b) => (
                <View key={b.title} style={{ marginBottom: spacing.md }}>
                  <Text
                    style={[
                      typography.caption,
                      { color: colors.accent, fontWeight: '700' },
                    ]}
                  >
                    【{b.title}】
                  </Text>
                  {b.items.map((line, i) => (
                    <Text
                      key={`${b.title}-${i}`}
                      style={[
                        typography.body,
                        { color: colors.ink, marginTop: 2 },
                      ]}
                    >
                      · {line}
                    </Text>
                  ))}
                </View>
              ))
            )}
          </ScrollView>
          <PillButton
            label="关闭预览"
            fullWidth
            onPress={onClose}
            style={{ marginTop: spacing.md }}
          />
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  stealthTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginBottom: spacing.xs,
  },
  switchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.md,
  },
  inlineTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  divider: {
    height: StyleSheet.hairlineWidth,
    marginVertical: spacing.md,
  },
  horizontalPills: {
    gap: spacing.sm,
    paddingBottom: 2,
  },
  choicePill: {
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  thumbBox: {
    marginRight: spacing.sm,
    alignItems: 'center',
    gap: 4,
  },
  thumbImg: {
    width: 76,
    height: 96,
    borderRadius: radii.md,
  },
  removeTag: {
    paddingHorizontal: 8,
    paddingVertical: 2,
    borderRadius: radii.pill,
  },
  ctaRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    marginTop: spacing.lg,
  },
  resultHeader: {
    flexDirection: 'row',
    alignItems: 'baseline',
    justifyContent: 'space-between',
    marginBottom: spacing.sm,
  },
  optionCard: {
    marginBottom: spacing.md,
  },
  optionTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  strategyBadge: {
    paddingHorizontal: 10,
    paddingVertical: 3,
    borderRadius: radii.pill,
  },
  optionBtnsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginTop: spacing.md,
  },
  pickerContainer: {
    flex: 1,
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.sm,
    paddingBottom: spacing.xl,
  },
  pickerTabs: {
    flexDirection: 'row',
    borderRadius: radii.pill,
    borderWidth: 1,
    padding: 4,
    marginBottom: spacing.sm,
  },
  pickerTabItem: {
    flex: 1,
    minHeight: 36,
    borderRadius: radii.pill,
    alignItems: 'center',
    justifyContent: 'center',
  },
  pickRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingVertical: 11,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  modalBackdrop: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.xl,
  },
  digestModalCard: {
    width: '100%',
    maxWidth: 440,
    borderRadius: radii.xl,
    borderWidth: 1,
    padding: spacing.xl,
  },
});
