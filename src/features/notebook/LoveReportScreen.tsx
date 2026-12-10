import React, { useMemo, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import { LinearGradient } from 'expo-linear-gradient';
import {
  CheckCircle2,
  Clock,
  Copy,
  Flame,
  Heart,
  MessageSquareHeart,
  Sparkles,
} from 'lucide-react-native';
import {
  AppScreen,
  EmptyStateCard,
  PageScroll,
  PillButton,
  SoftCard,
} from '@/components/ui/Primitives';
import { NoticeModal } from '@/components/ui/FeedbackModals';
import { CredentialManager } from '@/data/credentialStore';
import { useJournalStore } from '@/data/journalStore';
import { computeLoveReport, LoveReportRange } from '@/domain/insights';
import { RootStackParamList } from '@/navigation/types';
import { AiService } from '@/services/aiService';
import { copyTextToClipboard } from '@/services/devicePickers';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import { SubPageHeader } from './MemoryDetailScreen';

const RANGE_TABS: ReadonlyArray<{ key: LoveReportRange; label: string }> = [
  { key: 'thisMonth', label: '本月' },
  { key: 'lastMonth', label: '上月' },
  { key: 'last30Days', label: '近30天' },
  { key: 'all', label: '全部时光' },
];

/**
 * 月度 / 阶段「恋爱小报」页面（功能 7）：
 * 本地即时聚合双人互动频率、双向占比、作息高峰与手帐成长进度，并支持按需调用 AI 生成手帐寄语。
 */
export function LoveReportScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'LoveReport'>) {
  const { personId } = route.params;
  const { colors, softShadow } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const [range, setRange] = useState<LoveReportRange>('thisMonth');
  const [aiNotes, setAiNotes] = useState<Partial<Record<LoveReportRange, string>>>(
    {},
  );
  const [generatingNote, setGeneratingNote] = useState(false);
  const [notice, setNotice] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  const computed = useMemo(() => {
    if (!engine) return null;
    const person = engine.getPerson(personId);
    if (!person) return null;
    const messages = engine.getOrderedMessages(personId);
    const memories = engine.getMemories(personId);
    const report = computeLoveReport(messages, memories, range, person.name);
    return { person, report };
  }, [engine, personId, range, revision]);

  if (!engine || !computed) return null;
  const { person, report } = computed;
  const currentAiNote = aiNotes[range];

  /**
   * 复制纯文本版恋爱小报（若已生成 AI 寄语则一并附带）。
   */
  const handleCopyReport = async () => {
    try {
      const fullText = currentAiNote
        ? `${report.plainTextSummary}\n\n手帐寄语：${currentAiNote}`
        : report.plainTextSummary;
      await copyTextToClipboard(fullText);
      setNotice({
        title: '已复制恋爱小报',
        detail: '可直接粘贴到备忘录或发给对方一起回味。',
      });
    } catch (e) {
      setNotice({
        title: '复制未完成',
        detail: e instanceof Error ? e.message : '无法写入剪贴板',
      });
    }
  };

  /**
   * 按需调用已配置的 Gemini 模型，仅发送脱敏数字指标生成一段温柔的手帐寄语。
   */
  const handleGenerateAiNote = async () => {
    if (generatingNote) return;
    setGeneratingNote(true);
    try {
      const creds = new CredentialManager();
      const cfg =
        (await creds.readFeatureConfig('batch')) ??
        (await creds.readFeatureConfig('reply'));
      if (!cfg || !cfg.apiKey.trim() || !cfg.model.trim()) {
        setNotice({
          title: '尚未配置 AI 模型',
          detail: '请先在「设置」中填写 Gemini API Key 与模型名称后再生成寄语。',
        });
        return;
      }
      const ai = new AiService({
        base: cfg.base,
        model: cfg.model,
        apiKey: cfg.apiKey,
        provider: cfg.provider,
      });
      const note = await ai.generateLoveReportSummary({
        personName: person.name,
        rangeLabel: report.rangeLabel,
        totalMessages: report.totalMessages,
        activeDays: report.activeDays,
        herRatioPercent: report.herRatioPercent,
        peakPeriodLabel: `${report.peakBucket.label}（${report.peakBucket.rangeText}）`,
        savedMemoriesCount: report.savedMemoriesCount,
        completedWishesCount: report.wishesDone,
        sampleLikes: report.sampleLikes,
      });
      setAiNotes((prev) => ({ ...prev, [range]: note }));
    } catch (e) {
      setNotice({
        title: '生成寄语未完成',
        detail: e instanceof Error ? e.message : '请检查网络与模型设置后重试。',
      });
    } finally {
      setGeneratingNote(false);
    }
  };

  const wishPercent =
    report.wishesTotal > 0
      ? Math.round((report.wishesDone / report.wishesTotal) * 100)
      : 0;

  return (
    <AppScreen>
      <SubPageHeader
        title={`${person.name}的恋爱小报`}
        onBack={() => navigation.goBack()}
        right={
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="复制恋爱小报"
            hitSlop={8}
            onPress={handleCopyReport}
            style={[
              styles.headerCopyBtn,
              { backgroundColor: colors.surfaceSoft },
            ]}
          >
            <Copy size={14} color={colors.accent} />
            <Text style={[typography.micro, { color: colors.accent }]}>
              复制
            </Text>
          </Pressable>
        }
      />

      <PageScroll>
        {/* 阶段切换胶囊条 */}
        <View
          style={[
            styles.rangeSwitch,
            { backgroundColor: colors.surfaceSoft, borderColor: colors.border },
          ]}
        >
          {RANGE_TABS.map((tab) => {
            const active = range === tab.key;
            return (
              <Pressable
                key={tab.key}
                accessibilityRole="tab"
                accessibilityState={{ selected: active }}
                onPress={() => setRange(tab.key)}
                style={[
                  styles.rangeTab,
                  active && { backgroundColor: colors.surface },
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
                  {tab.label}
                </Text>
              </Pressable>
            );
          })}
        </View>

        {/* 互动氛围头图卡 */}
        <View style={[styles.sectionGap, softShadow]}>
          <LinearGradient
            colors={[colors.heroGradient[0], colors.heroGradient[1]]}
            start={{ x: 0, y: 0 }}
            end={{ x: 1, y: 1 }}
            style={[styles.bannerCard, { borderColor: colors.border }]}
          >
            <View style={styles.bannerTagRow}>
              <Heart size={14} color={colors.accent} fill={colors.accent} />
              <Text
                style={[
                  typography.caption,
                  { color: colors.accent, fontWeight: '700' },
                ]}
              >
                {report.rangeLabel} · 互动小报
              </Text>
            </View>
            <Text
              style={[
                typography.sectionTitle,
                { color: colors.ink, marginTop: spacing.xs },
              ]}
            >
              {report.interactionTag}
            </Text>
          </LinearGradient>
        </View>

        {report.totalMessages === 0 ? (
          <EmptyStateCard
            title={`${report.rangeLabel}暂无聊天记录`}
            description="可以切换到「全部时光」查看历史统计，或导入新的微信 / 抖音 / 小红书聊天记录。"
            actionLabel="导入聊天记录"
            onAction={() => navigation.navigate('ImportWizard', { personId })}
          />
        ) : (
          <>
            {/* 核心 4 格 Bento 指标 */}
            <View style={[styles.kpiGrid, styles.sectionGap]}>
              <SoftCard style={styles.kpiTile}>
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  对话原话
                </Text>
                <Text style={[styles.kpiValue, { color: colors.accent }]}>
                  {report.totalMessages}
                </Text>
                <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                  条双向互动
                </Text>
              </SoftCard>

              <SoftCard style={styles.kpiTile}>
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  陪伴天数
                </Text>
                <Text style={[styles.kpiValue, { color: colors.ink }]}>
                  {report.activeDays}
                </Text>
                <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                  活跃日均 {report.avgPerActiveDay} 条
                </Text>
              </SoftCard>

              <SoftCard style={styles.kpiTile}>
                <View style={styles.inlineIconTitle}>
                  <Flame size={13} color={colors.accent} />
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    最热聊的一天
                  </Text>
                </View>
                <Text
                  style={[
                    typography.cardTitle,
                    { color: colors.ink, marginTop: 6 },
                  ]}
                >
                  {report.busiestDay?.dateLabel ?? '—'}
                </Text>
                <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                  {report.busiestDay
                    ? `当天聊了 ${report.busiestDay.count} 条`
                    : '暂无统计'}
                </Text>
              </SoftCard>

              <SoftCard style={styles.kpiTile}>
                <View style={styles.inlineIconTitle}>
                  <Clock size={13} color={colors.sage} />
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    聊天高峰时段
                  </Text>
                </View>
                <Text
                  style={[
                    typography.cardTitle,
                    { color: colors.ink, marginTop: 6 },
                  ]}
                >
                  {report.peakBucket.label}
                </Text>
                <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                  {report.peakBucket.rangeText}
                </Text>
              </SoftCard>
            </View>

            {/* 双向奔赴发言占比条 */}
            <SoftCard style={styles.sectionGap}>
              <View style={styles.cardHeaderRow}>
                <MessageSquareHeart size={16} color={colors.accent} />
                <Text style={[typography.cardTitle, { color: colors.ink }]}>
                  双向发言比例
                </Text>
              </View>

              <View
                style={[
                  styles.ratioBarTrack,
                  { backgroundColor: colors.sageSoft },
                ]}
              >
                <View
                  style={[
                    styles.ratioBarLeft,
                    {
                      width: `${Math.max(8, Math.min(92, report.herRatioPercent))}%`,
                      backgroundColor: colors.accent,
                    },
                  ]}
                />
              </View>

              <View style={styles.ratioLegendRow}>
                <View>
                  <Text
                    style={[
                      typography.caption,
                      { color: colors.accent, fontWeight: '700' },
                    ]}
                  >
                    {person.name} · {report.herRatioPercent}%
                  </Text>
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    {report.herCount} 条 · 约 {report.herChars} 字
                  </Text>
                </View>
                <View style={{ alignItems: 'flex-end' }}>
                  <Text
                    style={[
                      typography.caption,
                      { color: colors.sage, fontWeight: '700' },
                    ]}
                  >
                    我 · {report.meRatioPercent}%
                  </Text>
                  <Text style={[typography.micro, { color: colors.inkMuted }]}>
                    {report.meCount} 条 · 约 {report.meChars} 字
                  </Text>
                </View>
              </View>
            </SoftCard>

            {/* 6 时段作息活跃柱状图 */}
            <SoftCard style={styles.sectionGap}>
              <View style={styles.cardHeaderRow}>
                <Clock size={16} color={colors.accent} />
                <Text style={[typography.cardTitle, { color: colors.ink }]}>
                  聊天作息时钟
                </Text>
              </View>

              <View style={styles.chartColumnsRow}>
                {report.timeBuckets.map((b) => {
                  const isPeak =
                    b.key === report.peakBucket.key && b.count > 0;
                  const barHeight = Math.max(8, Math.round((b.percent / 100) * 88));
                  return (
                    <View key={b.key} style={styles.chartColItem}>
                      <Text
                        style={[
                          typography.micro,
                          {
                            color: isPeak ? colors.accent : colors.inkMuted,
                            fontWeight: isPeak ? '700' : '500',
                          },
                        ]}
                      >
                        {b.count}
                      </Text>
                      <View style={styles.barSlot}>
                        <View
                          style={[
                            styles.barFill,
                            {
                              height: barHeight,
                              backgroundColor: isPeak
                                ? colors.accent
                                : colors.accentSoft,
                            },
                          ]}
                        />
                      </View>
                      <Text
                        style={[
                          typography.micro,
                          {
                            color: isPeak ? colors.ink : colors.inkSecondary,
                            fontWeight: isPeak ? '700' : '500',
                          },
                        ]}
                      >
                        {b.label}
                      </Text>
                    </View>
                  );
                })}
              </View>
            </SoftCard>

            {/* 跨平台来源分布 */}
            {report.platforms.length > 0 ? (
              <SoftCard style={styles.sectionGap}>
                <Text
                  style={[
                    typography.cardTitle,
                    { color: colors.ink, marginBottom: spacing.sm },
                  ]}
                >
                  互动平台分布
                </Text>
                <View style={{ gap: spacing.sm }}>
                  {report.platforms.map((p) => (
                    <View key={p.platform} style={styles.platformRow}>
                      <Text
                        style={[
                          typography.caption,
                          { color: colors.ink, width: 52 },
                        ]}
                      >
                        {p.platform}
                      </Text>
                      <View
                        style={[
                          styles.platformTrack,
                          { backgroundColor: colors.surfaceSoft },
                        ]}
                      >
                        <View
                          style={[
                            styles.platformFill,
                            {
                              width: `${Math.max(4, p.percent)}%`,
                              backgroundColor: colors.accent,
                            },
                          ]}
                        />
                      </View>
                      <Text
                        style={[
                          typography.micro,
                          {
                            color: colors.inkSecondary,
                            width: 68,
                            textAlign: 'right',
                          },
                        ]}
                      >
                        {p.count} 条 ({p.percent}%)
                      </Text>
                    </View>
                  ))}
                </View>
              </SoftCard>
            ) : null}
          </>
        )}

        {/* 手帐档案与心愿成长卡片 */}
        <SoftCard style={styles.sectionGap}>
          <View style={styles.cardHeaderRow}>
            <CheckCircle2 size={16} color={colors.sage} />
            <Text style={[typography.cardTitle, { color: colors.ink }]}>
              手帐成长足迹
            </Text>
          </View>

          <View style={styles.growthStatsRow}>
            <View
              style={[
                styles.growthPill,
                { backgroundColor: colors.surfaceSoft },
              ]}
            >
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                已记档案
              </Text>
              <Text style={[typography.cardTitle, { color: colors.ink }]}>
                {report.savedMemoriesCount} 条
              </Text>
            </View>
            <View
              style={[
                styles.growthPill,
                { backgroundColor: colors.sageSoft },
              ]}
            >
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                心愿达成
              </Text>
              <Text style={[typography.cardTitle, { color: colors.sage }]}>
                {report.wishesDone} / {report.wishesTotal} ({wishPercent}%)
              </Text>
            </View>
            <View
              style={[
                styles.growthPill,
                { backgroundColor: colors.accentSoft },
              ]}
            >
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                承诺改进
              </Text>
              <Text style={[typography.cardTitle, { color: colors.accent }]}>
                {report.todosDone} / {report.todosTotal}
              </Text>
            </View>
          </View>

          {report.completedWishSummaries.length > 0 ? (
            <View
              style={[
                styles.completedWishBox,
                { borderTopColor: colors.border },
              ]}
            >
              <Text
                style={[
                  typography.micro,
                  { color: colors.inkMuted, marginBottom: 4 },
                ]}
              >
                已一起实现的心愿
              </Text>
              {report.completedWishSummaries.slice(0, 5).map((w, idx) => (
                <Text
                  key={`${w}-${idx}`}
                  style={[typography.caption, { color: colors.inkSecondary }]}
                >
                  • {w}
                </Text>
              ))}
            </View>
          ) : null}
        </SoftCard>

        {/* 按需 AI 浪漫手帐寄语卡片 */}
        <SoftCard style={styles.sectionGap}>
          <View style={styles.cardHeaderRow}>
            <Sparkles size={16} color={colors.accent} />
            <Text style={[typography.cardTitle, { color: colors.ink }]}>
              AI 阶段手帐寄语
            </Text>
          </View>

          {currentAiNote ? (
            <View
              style={[
                styles.aiNoteBox,
                {
                  backgroundColor: colors.surfaceSoft,
                  borderColor: colors.border,
                },
              ]}
            >
              <Text style={[typography.body, { color: colors.ink }]}>
                {currentAiNote}
              </Text>
            </View>
          ) : (
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginTop: spacing.xs },
              ]}
            >
              仅基于上方脱敏数字指标，为你写一段温柔的阶段小日记（按需触发，平时不耗额度）。
            </Text>
          )}

          <PillButton
            label={currentAiNote ? '重新写一段寄语' : '生成本阶段手帐寄语'}
            variant="soft"
            loading={generatingNote}
            icon={<Sparkles size={15} color={colors.accent} />}
            fullWidth
            onPress={handleGenerateAiNote}
            style={{ marginTop: spacing.md }}
          />
        </SoftCard>
      </PageScroll>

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
  headerCopyBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  rangeSwitch: {
    flexDirection: 'row',
    borderRadius: radii.pill,
    borderWidth: 1,
    padding: 4,
    marginBottom: spacing.md,
  },
  rangeTab: {
    flex: 1,
    minHeight: 34,
    borderRadius: radii.pill,
    alignItems: 'center',
    justifyContent: 'center',
  },
  sectionGap: {
    marginBottom: spacing.md,
  },
  bannerCard: {
    borderRadius: radii.lg,
    borderWidth: 1,
    padding: spacing.lg,
  },
  bannerTagRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  kpiGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  kpiTile: {
    flexGrow: 1,
    flexBasis: '46%',
  },
  kpiValue: {
    fontSize: 28,
    lineHeight: 34,
    fontWeight: '800',
    marginVertical: 2,
  },
  inlineIconTitle: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
  },
  cardHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.xs,
    marginBottom: spacing.sm,
  },
  ratioBarTrack: {
    height: 12,
    borderRadius: radii.pill,
    overflow: 'hidden',
  },
  ratioBarLeft: {
    height: '100%',
    borderRadius: radii.pill,
  },
  ratioLegendRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginTop: spacing.sm,
  },
  chartColumnsRow: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    justifyContent: 'space-between',
    gap: spacing.xs,
    paddingTop: spacing.sm,
  },
  chartColItem: {
    flex: 1,
    alignItems: 'center',
    gap: 5,
  },
  barSlot: {
    height: 92,
    width: '100%',
    alignItems: 'center',
    justifyContent: 'flex-end',
  },
  barFill: {
    width: 24,
    borderRadius: radii.sm,
  },
  platformRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  platformTrack: {
    flex: 1,
    height: 10,
    borderRadius: radii.pill,
    overflow: 'hidden',
  },
  platformFill: {
    height: '100%',
    borderRadius: radii.pill,
  },
  growthStatsRow: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  growthPill: {
    flex: 1,
    borderRadius: radii.md,
    paddingVertical: 10,
    paddingHorizontal: 10,
    alignItems: 'center',
    gap: 3,
  },
  completedWishBox: {
    marginTop: spacing.md,
    paddingTop: spacing.sm,
    borderTopWidth: StyleSheet.hairlineWidth,
    gap: 3,
  },
  aiNoteBox: {
    marginTop: spacing.xs,
    padding: spacing.md,
    borderRadius: radii.md,
    borderWidth: 1,
  },
});
