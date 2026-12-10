import React, { useMemo, useState } from 'react';
import {
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  Check,
  CheckCheck,
  GitMerge,
  MessageCircle,
  RefreshCw,
  X,
} from 'lucide-react-native';
import {
  AppScreen,
  EmptyStateCard,
  PageScroll,
  PillButton,
  SoftCard,
} from '@/components/ui/Primitives';
import { NoticeModal } from '@/components/ui/FeedbackModals';
import { useJournalStore } from '@/data/journalStore';
import { isHealthMemory } from '@/domain/memoryExecutor';
import { getSectionDef, isAggregatableSection } from '@/domain/sections';
import { RootStackParamList } from '@/navigation/types';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import { SubPageHeader } from './MemoryDetailScreen';

/**
 * 待确认对比工作台：
 * 在卡片内直接对照展示「当前已存档案 vs 新提炼值」与聊天原话引文，
 * 免进二级页即可一键执行「合并追加」「替换旧值」「采用入档」或「一键采用全部无冲突项」。
 */
export function PendingReviewScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'PendingReview'>) {
  const { personId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const [multiMode, setMultiMode] = useState(false);
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [feedback, setFeedback] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  const pendingItems = useMemo(() => {
    if (!engine) return [];
    return engine
      .getMemories(personId)
      .filter((f) => f.status === 'pending');
  }, [engine, personId, revision]);

  if (!engine) return null;

  const nonConflictingCount = pendingItems.filter(
    (p) => !engine.findConflictingSavedMemory(personId, p),
  ).length;

  const toggleSelect = (id: string) => {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const handleAcceptSafe = async () => {
    try {
      const count = await engine.acceptAllNonConflictingPending(personId);
      setFeedback({
        title: count > 0 ? `已一键采用 ${count} 条无冲突记录` : '暂无可直接采用的无冲突项',
        detail:
          count > 0
            ? '剩余与现有档案存在新旧差异的条目可逐条对比选择合并或替换。'
            : undefined,
      });
    } catch (e) {
      setFeedback({
        title: '操作未完成',
        detail: e instanceof Error ? e.message : '批量采用失败',
      });
    }
  };

  const handleBatchReview = async (action: 'saved' | 'ignored') => {
    const ids = Array.from(selectedIds);
    if (ids.length === 0) return;
    try {
      await engine.reviewMemories(personId, ids, action);
      setSelectedIds(new Set());
      setMultiMode(false);
    } catch (e) {
      setFeedback({
        title: '无法同时采用互斥说法',
        detail: e instanceof Error ? e.message : '请调整勾选项后重试',
      });
    }
  };

  return (
    <AppScreen>
      <SubPageHeader
        title={`待确认（${pendingItems.length}）`}
        onBack={() => navigation.goBack()}
        right={
          pendingItems.length > 0 ? (
            <Pressable
              hitSlop={8}
              onPress={() => {
                setMultiMode((v) => !v);
                setSelectedIds(new Set());
              }}
            >
              <Text style={[typography.caption, { color: colors.accent }]}>
                {multiMode ? '完成' : '多选'}
              </Text>
            </Pressable>
          ) : undefined
        }
      />

      <PageScroll>
        {pendingItems.length === 0 ? (
          <EmptyStateCard
            title="待确认列表已全部处理完毕"
            description="所有提炼出的偏好、约定与新旧变动均已妥善归档到手帐中。"
            actionLabel="返回手帐首页"
            onAction={() => navigation.goBack()}
          />
        ) : (
          <>
            {/* 顶部快捷批处理栏 */}
            {multiMode ? (
              <SoftCard style={styles.batchBar}>
                <View style={styles.batchRow}>
                  <PillButton
                    size="sm"
                    variant="soft"
                    label={
                      selectedIds.size === pendingItems.length
                        ? '取消全选'
                        : '本页全选'
                    }
                    onPress={() => {
                      if (selectedIds.size === pendingItems.length) {
                        setSelectedIds(new Set());
                      } else {
                        setSelectedIds(new Set(pendingItems.map((x) => x.id)));
                      }
                    }}
                  />
                  <View style={styles.batchRightBtns}>
                    <PillButton
                      size="sm"
                      variant="danger"
                      label={`批量忽略 (${selectedIds.size})`}
                      disabled={selectedIds.size === 0}
                      onPress={() => handleBatchReview('ignored')}
                    />
                    <PillButton
                      size="sm"
                      variant="primary"
                      label={`批量采用 (${selectedIds.size})`}
                      disabled={selectedIds.size === 0}
                      onPress={() => handleBatchReview('saved')}
                    />
                  </View>
                </View>
              </SoftCard>
            ) : nonConflictingCount > 0 ? (
              <PillButton
                label={`一键采用全部无冲突新增项（${nonConflictingCount} 条）`}
                variant="soft"
                icon={<CheckCheck size={16} color={colors.accent} />}
                fullWidth
                onPress={handleAcceptSafe}
                style={{ marginBottom: spacing.md }}
              />
            ) : null}

            {pendingItems.map((item) => {
              const secDef = getSectionDef(item.section);
              const conflictTarget = engine.findConflictingSavedMemory(
                personId,
                item,
              );
              const healthTargets = isHealthMemory(item)
                ? engine
                    .getMemories(personId)
                    .filter(
                      (o) =>
                        o.status === 'saved' &&
                        isHealthMemory(o) &&
                        (item.targetId ? o.id === item.targetId : o.kind === item.kind),
                    )
                : [];
              const firstMsg = item.sources[0]
                ? engine.getMessage(personId, item.sources[0])
                : undefined;
              const canAppend =
                Boolean(conflictTarget) &&
                isAggregatableSection(item.section) &&
                conflictTarget?.section === item.section;
              const checked = selectedIds.has(item.id);

              return (
                <SoftCard
                  key={item.id}
                  style={{ marginBottom: spacing.md }}
                  onPress={multiMode ? () => toggleSelect(item.id) : undefined}
                >
                  <View style={styles.cardTopRow}>
                    <View
                      style={[
                        styles.secPill,
                        { backgroundColor: colors.accentSoft },
                      ]}
                    >
                      <Text
                        style={[
                          typography.micro,
                          { color: colors.accent, fontWeight: '600' },
                        ]}
                      >
                        {secDef.title} · {item.slot}
                      </Text>
                    </View>

                    {multiMode ? (
                      <View
                        style={[
                          styles.checkCircle,
                          checked
                            ? {
                                backgroundColor: colors.accent,
                                borderColor: colors.accent,
                              }
                            : { borderColor: colors.border },
                        ]}
                      >
                        {checked ? <Check size={13} color="#FFF" /> : null}
                      </View>
                    ) : conflictTarget ? (
                      <Text
                        style={[typography.micro, { color: colors.danger }]}
                      >
                        与现有档案同维度对照
                      </Text>
                    ) : null}
                  </View>

                  {/* 当前档案 vs 新提炼值对照框 */}
                  {conflictTarget ? (
                    <View style={styles.compareBoxWrap}>
                      <View
                        style={[
                          styles.compareHalf,
                          {
                            backgroundColor: colors.surfaceSoft,
                            borderColor: colors.border,
                          },
                        ]}
                      >
                        <Text
                          style={[
                            typography.micro,
                            { color: colors.inkMuted },
                          ]}
                        >
                          当前已存档案（{getSectionDef(conflictTarget.section).title}）
                        </Text>
                        <Text
                          style={[
                            typography.body,
                            { color: colors.inkSecondary, marginTop: 4 },
                          ]}
                        >
                          {conflictTarget.summary}
                        </Text>
                      </View>

                      <View
                        style={[
                          styles.compareHalf,
                          {
                            backgroundColor: colors.accentSoft,
                            borderColor: colors.accent,
                          },
                        ]}
                      >
                        <Text
                          style={[
                            typography.micro,
                            { color: colors.accent, fontWeight: '600' },
                          ]}
                        >
                          本次新提炼说法
                        </Text>
                        <Text
                          style={[
                            typography.bodyMedium,
                            { color: colors.ink, marginTop: 4 },
                          ]}
                        >
                          {item.summary}
                        </Text>
                      </View>
                    </View>
                  ) : (
                    <Text
                      style={[
                        typography.cardTitle,
                        { color: colors.ink, marginTop: spacing.sm },
                      ]}
                    >
                      {item.summary}
                    </Text>
                  )}

                  {/* 聊天原话证据引文 */}
                  {firstMsg ? (
                    <Pressable
                      onPress={() =>
                        navigation.navigate('MessageThread', {
                          personId,
                          anchorMessageId: firstMsg.id,
                        })
                      }
                      style={[
                        styles.quoteBox,
                        { backgroundColor: colors.chipBg },
                      ]}
                    >
                      <MessageCircle size={13} color={colors.inkSecondary} />
                      <Text
                        numberOfLines={2}
                        style={[
                          typography.caption,
                          { color: colors.inkSecondary },
                          styles.flexOne,
                        ]}
                      >
                        {firstMsg.speaker}：“{firstMsg.text}”
                      </Text>
                    </Pressable>
                  ) : null}

                  {/* 单卡片内联裁决按钮组 */}
                  {!multiMode ? (
                    <View style={styles.actionBtnsRow}>
                      {canAppend ? (
                        <PillButton
                          size="sm"
                          variant="sage"
                          label="合并追加"
                          icon={<GitMerge size={13} color={colors.sage} />}
                          onPress={() =>
                            engine.reviewMemories(personId, [item.id], 'append')
                          }
                        />
                      ) : null}

                      {healthTargets[0] ? (
                        <PillButton
                          size="sm"
                          variant="soft"
                          label="归为同一次事件"
                          onPress={() =>
                            engine.mergePendingHealthEvent(
                              personId,
                              item.id,
                              healthTargets[0].id,
                            )
                          }
                        />
                      ) : null}

                      <PillButton
                        size="sm"
                        variant="primary"
                        label={conflictTarget ? '替换旧值' : '采用入档'}
                        icon={
                          conflictTarget ? (
                            <RefreshCw size={13} color={colors.onAccent} />
                          ) : (
                            <Check size={14} color={colors.onAccent} />
                          )
                        }
                        onPress={() =>
                          engine.reviewMemories(personId, [item.id], 'saved')
                        }
                      />

                      <PillButton
                        size="sm"
                        variant="outline"
                        label="忽略"
                        icon={<X size={13} color={colors.inkSecondary} />}
                        onPress={() =>
                          engine.reviewMemories(personId, [item.id], 'ignored')
                        }
                      />
                    </View>
                  ) : null}
                </SoftCard>
              );
            })}
          </>
        )}
      </PageScroll>

      <NoticeModal
        visible={feedback !== null}
        title={feedback?.title ?? ''}
        detail={feedback?.detail}
        onClose={() => setFeedback(null)}
      />
    </AppScreen>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  batchBar: {
    marginBottom: spacing.md,
    padding: spacing.md,
  },
  batchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  batchRightBtns: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  cardTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  secPill: {
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  checkCircle: {
    width: 22,
    height: 22,
    borderRadius: 11,
    borderWidth: 1.5,
    alignItems: 'center',
    justifyContent: 'center',
  },
  compareBoxWrap: {
    gap: spacing.sm,
    marginTop: spacing.md,
  },
  compareHalf: {
    padding: spacing.md,
    borderRadius: radii.md,
    borderWidth: 1,
  },
  quoteBox: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingHorizontal: 12,
    paddingVertical: 9,
    borderRadius: radii.md,
    marginTop: spacing.md,
  },
  actionBtnsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginTop: spacing.md,
  },
});
