import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { LinearGradient } from 'expo-linear-gradient';
import {
  BarChart3,
  CalendarHeart,
  ChevronRight,
  Clock,
  Droplets,
  Heart,
  MessageCircleHeart,
  Plus,
  Quote,
  RefreshCw,
  X,
} from 'lucide-react-native';
import { SoftCard } from '@/components/ui/Primitives';
import {
  CompanionSummary,
  CycleCareSummary,
  MemoryEchoResult,
} from '@/domain/insights';
import { formatDateLabel } from '@/domain/utils';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

/**
 * 顶部陪伴天数、纪念日倒计时与「恋爱小报」入口仪表盘卡片（功能 1 + 功能 7 入口）。
 */
export function CompanionDashboardCard({
  personName,
  summary,
  totalMessages,
  onPressReport,
  onPressDateMemory,
  onPressAddDate,
}: {
  personName: string;
  summary: CompanionSummary;
  totalMessages: number;
  onPressReport: () => void;
  onPressDateMemory: (memoryId: string) => void;
  onPressAddDate: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const { together, upcomingDates } = summary;

  return (
    <View style={[styles.cardSpacing, softShadow]}>
      <LinearGradient
        colors={[colors.surface, colors.surfaceSoft]}
        start={{ x: 0, y: 0 }}
        end={{ x: 1, y: 1 }}
        style={[
          styles.companionWrap,
          { borderColor: colors.border },
        ]}
      >
        <View style={styles.companionTopRow}>
          {together ? (
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={`和${personName}在一起第 ${together.days} 天`}
              onPress={() => onPressDateMemory(together.memoryId)}
              style={({ pressed }) => [
                styles.togetherBlock,
                pressed && { opacity: 0.8 },
              ]}
            >
              <View style={styles.togetherLabelRow}>
                <Heart size={13} color={colors.accent} fill={colors.accent} />
                <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                  和{personName}在一起
                </Text>
              </View>
              <View style={styles.togetherNumRow}>
                <Text style={[styles.bigDayNum, { color: colors.accent }]}>
                  {together.days}
                </Text>
                <Text
                  style={[
                    typography.caption,
                    { color: colors.inkSecondary, marginBottom: 4 },
                  ]}
                >
                  天
                </Text>
                <Text
                  style={[
                    typography.micro,
                    { color: colors.inkMuted, marginBottom: 4, marginLeft: 4 },
                  ]}
                >
                  · 始于 {together.sinceDate}
                </Text>
              </View>
            </Pressable>
          ) : (
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="记录在一起纪念日"
              onPress={onPressAddDate}
              style={({ pressed }) => [
                styles.togetherEmptyBtn,
                pressed && { opacity: 0.78 },
              ]}
            >
              <View
                style={[
                  styles.emptyIconCircle,
                  { backgroundColor: colors.accentSoft },
                ]}
              >
                <CalendarHeart size={16} color={colors.accent} />
              </View>
              <View style={styles.flexOne}>
                <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                  记下你们的纪念日
                </Text>
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  点此添加纪念日或生日，自动开启倒计时
                </Text>
              </View>
            </Pressable>
          )}

          {/* 恋爱小报入口胶囊 */}
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="查看恋爱小报"
            onPress={onPressReport}
            style={({ pressed }) => [
              styles.reportChip,
              {
                backgroundColor: colors.accentSoft,
                borderColor: colors.border,
              },
              pressed && { opacity: 0.82 },
            ]}
          >
            <BarChart3 size={14} color={colors.accent} />
            <Text
              style={[
                typography.caption,
                { color: colors.accent, fontWeight: '600' },
              ]}
            >
              恋爱小报
            </Text>
            {totalMessages > 0 ? (
              <ChevronRight size={13} color={colors.accent} />
            ) : null}
          </Pressable>
        </View>

        {/* 近期纪念日 / 生日倒计时条 */}
        {upcomingDates.length > 0 ? (
          <View
            style={[
              styles.countdownList,
              { borderTopColor: colors.border },
            ]}
          >
            {upcomingDates.slice(0, 2).map((item) => (
              <Pressable
                key={`${item.memoryId}-${item.dateLabel}`}
                accessibilityRole="button"
                onPress={() => onPressDateMemory(item.memoryId)}
                style={({ pressed }) => [
                  styles.countdownPill,
                  {
                    backgroundColor: item.isSoon
                      ? colors.accentSoft
                      : colors.surface,
                    borderColor: item.isSoon ? colors.accent : colors.border,
                  },
                  pressed && { opacity: 0.84 },
                ]}
              >
                <Clock
                  size={13}
                  color={item.isSoon ? colors.accent : colors.inkMuted}
                />
                <Text
                  numberOfLines={1}
                  style={[
                    typography.caption,
                    { color: colors.ink, flexShrink: 1 },
                  ]}
                >
                  {item.label}
                </Text>
                <Text
                  style={[
                    typography.micro,
                    { color: colors.inkMuted },
                  ]}
                >
                  {item.dateLabel}
                </Text>
                <View
                  style={[
                    styles.daysBadge,
                    {
                      backgroundColor: item.isToday
                        ? colors.accent
                        : item.isSoon
                          ? colors.surface
                          : colors.surfaceSoft,
                    },
                  ]}
                >
                  <Text
                    style={[
                      typography.micro,
                      {
                        color: item.isToday ? colors.onAccent : colors.accent,
                        fontWeight: '700',
                      },
                    ]}
                  >
                    {item.isToday ? '就是今天' : `还有 ${item.daysLeft} 天`}
                  </Text>
                </View>
              </Pressable>
            ))}
          </View>
        ) : together ? (
          <Pressable
            accessibilityRole="button"
            onPress={onPressAddDate}
            style={[
              styles.addMoreDateRow,
              { borderTopColor: colors.border },
            ]}
          >
            <Plus size={13} color={colors.accent} />
            <Text style={[typography.micro, { color: colors.accent }]}>
              补充她的生日或重要约定，提前提醒不遗漏
            </Text>
          </Pressable>
        ) : null}
      </LinearGradient>
    </View>
  );
}

/**
 * 经期关怀临近/进行中贴心提示卡（功能 3）：
 * 仅在生理期窗口内温和出现，并联动展示她的喜好与忌口备忘。
 */
export function CycleCareCard({
  cycle,
  onPressRecord,
  onDismiss,
}: {
  cycle: CycleCareSummary;
  onPressRecord: () => void;
  onDismiss: () => void;
}) {
  const { colors } = useAppTheme();
  const isActive = cycle.phase === 'active';

  return (
    <SoftCard
      style={[
        styles.cardSpacing,
        {
          backgroundColor: isActive ? colors.accentSoft : colors.surface,
          borderColor: isActive ? colors.accent : colors.border,
        },
      ]}
    >
      <View style={styles.careHeaderRow}>
        <View style={styles.careTitleGroup}>
          <View
            style={[
              styles.careIconBadge,
              { backgroundColor: isActive ? colors.surface : colors.accentSoft },
            ]}
          >
            <Droplets size={15} color={colors.accent} />
          </View>
          <Text
            style={[
              typography.caption,
              { color: colors.accent, fontWeight: '700' },
            ]}
          >
            {isActive ? '生理期温柔关怀' : '经期临近小提醒'}
          </Text>
        </View>

        <View style={styles.careRightActions}>
          <Pressable
            accessibilityRole="button"
            hitSlop={8}
            onPress={onPressRecord}
            style={[
              styles.smallActionChip,
              { backgroundColor: colors.surface },
            ]}
          >
            <Text style={[typography.micro, { color: colors.accent }]}>
              记一次
            </Text>
          </Pressable>
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="暂时收起经期关怀提示"
            hitSlop={8}
            onPress={onDismiss}
          >
            <X size={15} color={colors.inkMuted} />
          </Pressable>
        </View>
      </View>

      <Text
        style={[
          typography.bodyMedium,
          { color: colors.ink, marginTop: spacing.sm },
        ]}
      >
        {cycle.headline}
      </Text>
      <Text
        style={[
          typography.micro,
          { color: colors.inkSecondary, marginTop: 3 },
        ]}
      >
        {cycle.subtext}
      </Text>

      {cycle.likesHint.length > 0 || cycle.dislikesHint.length > 0 ? (
        <View
          style={[
            styles.careHintBox,
            {
              backgroundColor: colors.surface,
              borderColor: colors.border,
            },
          ]}
        >
          {cycle.likesHint.length > 0 ? (
            <Text
              numberOfLines={2}
              style={[typography.micro, { color: colors.ink }]}
            >
              投其所好：{cycle.likesHint.join(' · ')}
            </Text>
          ) : null}
          {cycle.dislikesHint.length > 0 ? (
            <Text
              numberOfLines={1}
              style={[
                typography.micro,
                { color: colors.danger, marginTop: cycle.likesHint.length > 0 ? 3 : 0 },
              ]}
            >
              记得避开：{cycle.dislikesHint.join('、')}
            </Text>
          ) : null}
        </View>
      ) : null}
    </SoftCard>
  );
}

/**
 * 「那年今日 / 时光拾句」回忆卡片（功能 5）：
 * 盘活历史聊天原话，支持换一句、今日收起与点击直达对话上下文溯源。
 */
export function MemoryEchoCard({
  echo,
  onPressMessage,
  onShuffle,
  onDismiss,
}: {
  echo: MemoryEchoResult;
  onPressMessage: (messageId: string) => void;
  onShuffle: () => void;
  onDismiss: () => void;
}) {
  const { colors } = useAppTheme();
  const displayText = (echo.message.authored ?? echo.message.text).trim();

  return (
    <SoftCard
      style={styles.cardSpacing}
      onPress={() => onPressMessage(echo.message.id)}
      accessibilityLabel={`查看${echo.badgeLabel}对话上下文`}
    >
      <View style={styles.echoTopRow}>
        <View
          style={[
            styles.echoBadge,
            {
              backgroundColor:
                echo.mode === 'onThisDay' ? colors.accentSoft : colors.sageSoft,
            },
          ]}
        >
          <Quote
            size={12}
            color={echo.mode === 'onThisDay' ? colors.accent : colors.sage}
          />
          <Text
            style={[
              typography.micro,
              {
                color: echo.mode === 'onThisDay' ? colors.accent : colors.sage,
                fontWeight: '600',
              },
            ]}
          >
            {echo.badgeLabel}
          </Text>
        </View>

        <View style={styles.echoActions}>
          {echo.totalPoolSize > 1 ? (
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="换一句回忆"
              hitSlop={8}
              onPress={onShuffle}
              style={({ pressed }) => [
                styles.echoActionBtn,
                { backgroundColor: colors.surfaceSoft },
                pressed && { opacity: 0.72 },
              ]}
            >
              <RefreshCw size={12} color={colors.inkSecondary} />
              <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                换一句
              </Text>
            </Pressable>
          ) : null}
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="收起回忆卡片"
            hitSlop={8}
            onPress={onDismiss}
          >
            <X size={15} color={colors.inkMuted} />
          </Pressable>
        </View>
      </View>

      <Text
        numberOfLines={3}
        style={[
          typography.body,
          { color: colors.ink, marginTop: spacing.sm },
        ]}
      >
        “{displayText}”
      </Text>

      <View style={styles.echoFooterRow}>
        <View style={styles.echoMetaLeft}>
          <MessageCircleHeart size={12} color={colors.inkMuted} />
          <Text style={[typography.micro, { color: colors.inkMuted }]}>
            {echo.message.speaker} · {echo.message.platform} ·{' '}
            {formatDateLabel(echo.message.time)}
          </Text>
        </View>
        <View style={styles.echoJumpRow}>
          <Text style={[typography.micro, { color: colors.accent }]}>
            回看上下文
          </Text>
          <ChevronRight size={13} color={colors.accent} />
        </View>
      </View>
    </SoftCard>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  cardSpacing: {
    marginBottom: spacing.md,
  },
  companionWrap: {
    borderRadius: radii.lg,
    borderWidth: 1,
    padding: spacing.lg,
  },
  companionTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  togetherBlock: {
    flex: 1,
  },
  togetherLabelRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
  },
  togetherNumRow: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    gap: 4,
    marginTop: 2,
  },
  bigDayNum: {
    fontSize: 30,
    lineHeight: 34,
    fontWeight: '800',
  },
  togetherEmptyBtn: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  emptyIconCircle: {
    width: 34,
    height: 34,
    borderRadius: 17,
    alignItems: 'center',
    justifyContent: 'center',
  },
  reportChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 11,
    paddingVertical: 7,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  countdownList: {
    marginTop: spacing.md,
    paddingTop: spacing.sm,
    borderTopWidth: StyleSheet.hairlineWidth,
    gap: spacing.xs,
  },
  countdownPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingHorizontal: 11,
    paddingVertical: 8,
    borderRadius: radii.md,
    borderWidth: 1,
  },
  daysBadge: {
    marginLeft: 'auto',
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radii.pill,
  },
  addMoreDateRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    marginTop: spacing.md,
    paddingTop: spacing.sm,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  careHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  careTitleGroup: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.xs,
  },
  careIconBadge: {
    width: 26,
    height: 26,
    borderRadius: 13,
    alignItems: 'center',
    justifyContent: 'center',
  },
  careRightActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  smallActionChip: {
    paddingHorizontal: 9,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  careHintBox: {
    marginTop: spacing.sm,
    paddingHorizontal: 12,
    paddingVertical: 9,
    borderRadius: radii.md,
    borderWidth: 1,
  },
  echoTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  echoBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  echoActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  echoActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 9,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  echoFooterRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: spacing.md,
  },
  echoMetaLeft: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
  },
  echoJumpRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 2,
  },
});
