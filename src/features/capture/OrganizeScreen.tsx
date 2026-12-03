import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  CheckCircle2,
  CheckSquare,
  PauseCircle,
  PlayCircle,
  Search,
  Settings,
  Sparkles,
  Square,
} from 'lucide-react-native';
import {
  AppScreen,
  PageScroll,
  PillButton,
  SoftCard,
} from '@/components/ui/Primitives';
import { ConfirmModal, NoticeModal } from '@/components/ui/FeedbackModals';
import { CredentialManager, MODEL_PROVIDERS } from '@/data/credentialStore';
import { useJournalStore } from '@/data/journalStore';
import { buildSceneWindows } from '@/domain/importers';
import { ModelEndpointConfig } from '@/domain/types';
import { formatDateLabel } from '@/domain/utils';
import { SubPageHeader } from '@/features/notebook/MemoryDetailScreen';
import { RootStackParamList } from '@/navigation/types';
import { AiService } from '@/services/aiService';
import { OrganizeRunner } from '@/services/organizeRunner';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

type ScopeMode = 'unorganized' | 'recentDays' | 'manual';

/**
 * 通用分幕整理控制台：
 * 本地过滤寒暄占位 -> 90 分钟时间窗分幕 -> 任意已配置文本大模型断点续传提炼。
 */
export function OrganizeScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'OrganizeConsole'>) {
  const { personId, importIds, singleMessageId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const initialManual = useMemo(() => {
    if (singleMessageId) return new Set([singleMessageId]);
    if (importIds?.length) return new Set(importIds);
    return new Set<string>();
  }, [importIds, singleMessageId]);

  const [scope, setScope] = useState<ScopeMode>(
    singleMessageId || importIds?.length ? 'manual' : 'unorganized',
  );
  const [recentDays, setRecentDays] = useState<number>(30);
  const [manualIds, setManualIds] = useState<Set<string>>(initialManual);
  const [filterText, setFilterText] = useState('');
  const [modelCfg, setModelCfg] = useState<ModelEndpointConfig | null>(null);
  const [runningLoop, setRunningLoop] = useState(false);
  const [issueText, setIssueText] = useState<string | null>(null);
  const [confirmStart, setConfirmStart] = useState(false);
  const [confirmAbort, setConfirmAbort] = useState(false);
  const [notice, setNotice] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  const unmountedRef = useRef(false);
  const runningRef = useRef(false);

  const refreshConfig = async () => {
    const creds = new CredentialManager();
    const cfg = await creds.readFeatureConfig('batch');
    if (!unmountedRef.current) setModelCfg(cfg);
  };

  useEffect(() => {
    unmountedRef.current = false;
    refreshConfig();
    const unsubFocus = navigation.addListener('focus', () => {
      refreshConfig();
    });
    return () => {
      unmountedRef.current = true;
      unsubFocus();
    };
  }, [navigation]);

  /**
   * 驱动后台分幕提炼执行循环。
   */
  const driveRunnerLoop = async (
    resumeFirst = false,
    explicitCfg?: ModelEndpointConfig,
  ) => {
    if (!engine || runningRef.current) return;
    const job = engine.organizeCheckpoint;
    if (!job) return;

    runningRef.current = true;
    setRunningLoop(true);
    setIssueText(null);

    try {
      const cfg =
        explicitCfg ?? (await new CredentialManager().readFeatureConfig('batch'));
      if (!cfg || !cfg.apiKey.trim() || !cfg.model.trim()) {
        throw new Error('请先在「设置 → 档案分幕整理」配置可用的文本模型和 API Key。');
      }
      if (resumeFirst) {
        await OrganizeRunner.resume(engine);
      }
      const runner = new OrganizeRunner(
        engine,
        new AiService({
          base: job.base || cfg.base,
          model: job.model || cfg.model,
          apiKey: cfg.apiKey,
          provider: cfg.provider,
        }),
      );
      await runner.advance({
        concurrency: 2,
        isCancelled: () => unmountedRef.current,
      });
    } catch (e) {
      if (!unmountedRef.current) {
        setIssueText(
          e instanceof Error
            ? e.message
            : '提炼中断，已完成各幕结果均已安全保存。',
        );
      }
    } finally {
      runningRef.current = false;
      if (!unmountedRef.current) setRunningLoop(false);
    }
  };

  const computed = useMemo(() => {
    if (!engine) return null;
    const allMsgs = engine.getOrderedMessages(personId);
    const unorgMsgs = engine.getUnorganizedMessages(personId);
    let targetMsgs = unorgMsgs;

    if (scope === 'recentDays') {
      const cutoff = Date.now() - recentDays * 86_400_000;
      targetMsgs = allMsgs.filter((m) => {
        if (m.isShare) return false;
        const ts = m.time ? Date.parse(m.time) : Number.NaN;
        return !Number.isNaN(ts) && ts >= cutoff;
      });
    } else if (scope === 'manual') {
      targetMsgs = allMsgs.filter((m) => manualIds.has(m.id));
    }

    const scenes = buildSceneWindows(targetMsgs);
    const needle = filterText.trim().toLowerCase();
    const manualCandidates = [...allMsgs]
      .reverse()
      .filter((m) => !needle || m.text.toLowerCase().includes(needle));

    return {
      unorgCount: unorgMsgs.length,
      targetMsgs,
      scenes,
      manualCandidates,
      activeJob: engine.organizeCheckpoint,
    };
  }, [engine, personId, scope, recentDays, manualIds, filterText, revision]);

  if (!engine || !computed) return null;
  const { unorgCount, targetMsgs, scenes, manualCandidates, activeJob } =
    computed;

  const handlePrepareStart = async () => {
    const cfg = await new CredentialManager().readFeatureConfig('batch');
    if (!cfg || !cfg.apiKey.trim() || !cfg.model.trim()) {
      setNotice({
        title: '请先配置「档案分幕整理」模型',
        detail: '支持 DeepSeek、Gemini、阿里云百炼、OpenAI 或自定义兼容接口的任意文本对话模型。点击右上角「模型设置」即可配置。',
      });
      return;
    }
    setModelCfg(cfg);

    if (scenes.length === 0) {
      await engine.archiveExtractedBatch(personId, targetMsgs, []);
      setNotice({
        title: '已完成本地预筛',
        detail: '所选记录全部为纯表情、分享或极短寒暄，无需耗费模型额度，已直接标记为已整理。',
      });
      return;
    }
    setConfirmStart(true);
  };

  const executeStart = async () => {
    setConfirmStart(false);
    if (!modelCfg) return;
    await OrganizeRunner.start(engine, personId, scenes, {
      base: modelCfg.base,
      model: modelCfg.model,
    });
    await driveRunnerLoop(false, modelCfg);
  };

  const providerLabel = modelCfg
    ? MODEL_PROVIDERS.find((p) => p.key === modelCfg.provider)?.label ?? '兼容接口'
    : '';

  return (
    <AppScreen>
      <SubPageHeader
        title="整理到手帐"
        onBack={() => navigation.goBack()}
        right={
          <Pressable
            hitSlop={8}
            onPress={() => navigation.navigate('SettingsCenter')}
            style={[styles.modelBtn, { backgroundColor: colors.surfaceSoft }]}
          >
            <Settings size={14} color={colors.accent} />
            <Text style={[typography.micro, { color: colors.accent }]}>
              模型设置
            </Text>
          </Pressable>
        }
      />

      {/* 若存在活跃任务，直接展示断点续传实时状态看板 */}
      {activeJob ? (
        <PageScroll>
          <SoftCard style={styles.boardCard}>
            {activeJob.phase === 'running' && runningLoop ? (
              <ActivityIndicator size="large" color={colors.accent} />
            ) : activeJob.phase === 'complete' ? (
              <CheckCircle2 size={44} color={colors.sage} />
            ) : (
              <PauseCircle size={44} color={colors.accent} />
            )}

            <Text
              style={[
                typography.sectionTitle,
                { color: colors.ink, textAlign: 'center', marginTop: spacing.md },
              ]}
            >
              {issueText ??
                (activeJob.phase === 'complete'
                  ? '分幕提炼已全部完成'
                  : activeJob.phase === 'paused'
                    ? '已安全暂停在检查点'
                    : activeJob.phase === 'partial'
                      ? `已完成 ${activeJob.done.length} 幕，${activeJob.failed.length} 幕待重试`
                      : runningLoop
                        ? `正在提炼对话幕 (${activeJob.done.length} / ${activeJob.sceneCount})…`
                        : '准备继续分幕提炼')}
            </Text>

            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginTop: spacing.xs },
              ]}
            >
              模型：{activeJob.model} · 进度：{activeJob.done.length} /{' '}
              {activeJob.sceneCount} 幕
            </Text>

            <View
              style={[
                styles.statsBanner,
                { backgroundColor: colors.accentSoft },
              ]}
            >
              <Text style={[typography.bodyMedium, { color: colors.accent }]}>
                新增入档 {activeJob.factsAdded} 条 · 待确认 {activeJob.pendingAdded}{' '}
                条
              </Text>
            </View>

            {activeJob.reason && !issueText ? (
              <Text
                style={[
                  typography.caption,
                  { color: colors.danger, textAlign: 'center', marginTop: spacing.sm },
                ]}
              >
                {activeJob.reason}
              </Text>
            ) : null}

            <View style={styles.boardActions}>
              {activeJob.phase === 'running' && runningLoop ? (
                <PillButton
                  label="暂停（跑完当前幕后安全停住）"
                  variant="soft"
                  fullWidth
                  icon={<PauseCircle size={16} color={colors.accent} />}
                  onPress={() => OrganizeRunner.pause(engine)}
                />
              ) : null}

              {!runningLoop && activeJob.phase !== 'complete' ? (
                <PillButton
                  label={
                    activeJob.phase === 'partial'
                      ? `仅重试剩余 ${activeJob.sceneCount - activeJob.done.length} 幕`
                      : `继续提炼剩余 ${activeJob.sceneCount - activeJob.done.length} 幕`
                  }
                  fullWidth
                  icon={<PlayCircle size={17} color={colors.onAccent} />}
                  onPress={() => driveRunnerLoop(true)}
                />
              ) : null}

              {!runningLoop &&
              activeJob.phase === 'complete' &&
              activeJob.pendingAdded > 0 ? (
                <PillButton
                  label={`去处理 ${activeJob.pendingAdded} 条待确认记录`}
                  fullWidth
                  onPress={async () => {
                    const who = activeJob.personId;
                    await engine.saveOrganizeCheckpoint(null);
                    navigation.replace('PendingReview', { personId: who });
                  }}
                />
              ) : null}

              {!runningLoop ? (
                <PillButton
                  label={
                    activeJob.phase === 'complete'
                      ? '完成并返回手帐'
                      : '结束本次任务（保留已入档结果）'
                  }
                  variant="outline"
                  fullWidth
                  onPress={async () => {
                    if (activeJob.phase === 'complete') {
                      await engine.saveOrganizeCheckpoint(null);
                      navigation.goBack();
                    } else {
                      setConfirmAbort(true);
                    }
                  }}
                />
              ) : null}
            </View>
          </SoftCard>
        </PageScroll>
      ) : (
        /* 范围选择与启动界面 */
        <View style={styles.mainBody}>
          {/* 三范围胶囊切换 */}
          <View
            style={[
              styles.scopeSwitch,
              { backgroundColor: colors.surfaceSoft, borderColor: colors.border },
            ]}
          >
            {(
              [
                ['unorganized', `未整理 (${unorgCount})`],
                ['recentDays', '按时间段'],
                ['manual', '手动挑选'],
              ] as const
            ).map(([key, label]) => {
              const active = scope === key;
              return (
                <Pressable
                  key={key}
                  onPress={() => setScope(key)}
                  style={[
                    styles.scopeTab,
                    active && { backgroundColor: colors.surface },
                  ]}
                >
                  <Text
                    style={[
                      typography.caption,
                      {
                        color: active ? colors.accent : colors.inkSecondary,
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

          <Text
            style={[
              typography.micro,
              { color: colors.inkMuted, marginVertical: spacing.sm },
            ]}
          >
            当前整理模型：
            {modelCfg
              ? `${providerLabel} · ${modelCfg.model}`
              : '尚未配置（点击右上角“模型设置”填写）'}
          </Text>

          {scope === 'unorganized' ? (
            <View style={styles.centerFlex}>
              <SoftCard>
                <Sparkles size={24} color={colors.accent} />
                <Text
                  style={[
                    typography.sectionTitle,
                    { color: colors.ink, marginTop: spacing.sm },
                  ]}
                >
                  {unorgCount === 0
                    ? '全部原话均已整理完毕'
                    : `增量提炼 ${unorgCount} 条新原话`}
                </Text>
                <Text
                  style={[
                    typography.body,
                    { color: colors.inkSecondary, marginTop: spacing.xs },
                  ]}
                >
                  {unorgCount === 0
                    ? '再次导入更新的微信 / 抖音 / 小红书记录后，新消息会自动出现在此处；也可切换到「按时间段」或「手动挑选」重新复盘旧对话。'
                    : `系统已自动剔除纯表情与系统噪音，按 90 分钟对话时间窗切分为 ${scenes.length} 幕连贯对话，完整保留喜好讨论与承诺的前因后果。`}
                </Text>
              </SoftCard>
            </View>
          ) : scope === 'recentDays' ? (
            <View style={styles.centerFlex}>
              <View style={styles.daysPillsRow}>
                {[7, 30, 90, 365, 3650].map((d) => {
                  const active = recentDays === d;
                  return (
                    <Pressable
                      key={d}
                      onPress={() => setRecentDays(d)}
                      style={[
                        styles.dayPill,
                        {
                          backgroundColor: active
                            ? colors.accent
                            : colors.surface,
                          borderColor: active ? colors.accent : colors.border,
                        },
                      ]}
                    >
                      <Text
                        style={[
                          typography.caption,
                          {
                            color: active
                              ? colors.onAccent
                              : colors.inkSecondary,
                          },
                        ]}
                      >
                        {d >= 3650 ? '全部历史' : `最近 ${d} 天`}
                      </Text>
                    </Pressable>
                  );
                })}
              </View>
              <SoftCard style={{ marginTop: spacing.lg }}>
                <Text style={[typography.body, { color: colors.inkSecondary }]}>
                  命中 {targetMsgs.length} 条原话 → 过滤纯寒暄占位后共{' '}
                  {scenes.length} 幕连续对话。已手工锁定的档案条目不会被覆盖。
                </Text>
              </SoftCard>
            </View>
          ) : (
            <View style={styles.flexOne}>
              <View
                style={[
                  styles.manualSearch,
                  { backgroundColor: colors.surface, borderColor: colors.border },
                ]}
              >
                <Search size={14} color={colors.inkMuted} />
                <TextInput
                  value={filterText}
                  onChangeText={setFilterText}
                  placeholder="搜索挑选要提炼的原话片段…"
                  placeholderTextColor={colors.inkMuted}
                  style={[typography.caption, { color: colors.ink, flex: 1 }]}
                />
              </View>
              <View style={styles.manualToolbar}>
                <Pressable
                  onPress={() =>
                    setManualIds((prev) => {
                      const next = new Set(prev);
                      manualCandidates.slice(0, 200).forEach((m) => next.add(m.id));
                      return next;
                    })
                  }
                >
                  <Text style={[typography.micro, { color: colors.accent }]}>
                    选中当前筛选结果
                  </Text>
                </Pressable>
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  已选 {manualIds.size} 条
                </Text>
                <Pressable onPress={() => setManualIds(new Set())}>
                  <Text style={[typography.micro, { color: colors.danger }]}>
                    清空选择
                  </Text>
                </Pressable>
              </View>

              <ScrollView style={styles.flexOne}>
                {manualCandidates.slice(0, 200).map((m) => {
                  const checked = manualIds.has(m.id);
                  return (
                    <Pressable
                      key={m.id}
                      onPress={() =>
                        setManualIds((prev) => {
                          const next = new Set(prev);
                          if (next.has(m.id)) next.delete(m.id);
                          else next.add(m.id);
                          return next;
                        })
                      }
                      style={[
                        styles.manualItemRow,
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
                })}
              </ScrollView>
            </View>
          )}

          <PillButton
            label={
              targetMsgs.length === 0
                ? '没有待整理的所选原话'
                : `开始分幕提炼（${targetMsgs.length} 条原话 · ${scenes.length} 幕）`
            }
            size="lg"
            fullWidth
            disabled={targetMsgs.length === 0}
            onPress={handlePrepareStart}
            style={{ marginTop: spacing.md }}
          />
        </View>
      )}

      <ConfirmModal
        visible={confirmStart}
        title={`开始分幕提炼 ${scenes.length} 幕对话？`}
        detail={`已从 ${targetMsgs.length} 条原话中剔除纯表情与系统噪音，将发往 ${modelCfg?.model ?? ''} 逐幕提炼个人简介、喜好、忌口、守护红线与相处原则。中途可随时安全暂停。`}
        confirmLabel="开始提炼"
        onCancel={() => setConfirmStart(false)}
        onConfirm={executeStart}
      />

      <ConfirmModal
        visible={confirmAbort}
        title="结束当前分幕任务？"
        detail="已完成各幕提取出的档案与已整理标记均会保留，剩余未处理的原话下次仍可增量整理。"
        confirmLabel="结束任务"
        destructive
        onCancel={() => setConfirmAbort(false)}
        onConfirm={async () => {
          setConfirmAbort(false);
          await engine.saveOrganizeCheckpoint(null);
          navigation.goBack();
        }}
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

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  modelBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  boardCard: {
    alignItems: 'center',
    paddingVertical: spacing.xxl,
    paddingHorizontal: spacing.xl,
    marginTop: spacing.xl,
  },
  statsBanner: {
    paddingHorizontal: 16,
    paddingVertical: 8,
    borderRadius: radii.pill,
    marginTop: spacing.md,
  },
  boardActions: {
    width: '100%',
    gap: spacing.sm,
    marginTop: spacing.xl,
  },
  mainBody: {
    flex: 1,
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.sm,
    paddingBottom: spacing.xl,
  },
  scopeSwitch: {
    flexDirection: 'row',
    borderRadius: radii.pill,
    borderWidth: 1,
    padding: 4,
  },
  scopeTab: {
    flex: 1,
    minHeight: 36,
    borderRadius: radii.pill,
    alignItems: 'center',
    justifyContent: 'center',
  },
  centerFlex: {
    flex: 1,
    justifyContent: 'center',
  },
  daysPillsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  dayPill: {
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  manualSearch: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    borderRadius: radii.pill,
    borderWidth: 1,
    paddingHorizontal: 13,
    minHeight: 38,
  },
  manualToolbar: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    paddingVertical: spacing.sm,
  },
  manualItemRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingVertical: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
});
