import React, { useMemo, useState } from 'react';
import {
  Linking,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { useNavigation } from '@react-navigation/native';
import { NativeStackNavigationProp } from '@react-navigation/native-stack';
import {
  AlertCircle,
  CalendarHeart,
  ChevronDown,
  ChevronRight,
  ChevronUp,
  Copy,
  ExternalLink,
  HeartHandshake,
  Search,
  Sparkles,
  Stethoscope,
  Share2,
  X,
} from 'lucide-react-native';
import {
  ChecklistCardRow,
  EmptyStateCard,
  HeroMottoCard,
  PageScroll,
  PillButton,
  SectionHeader,
  SoftCard,
  TabooBannerCard,
  TwoColumnProfileTable,
} from '@/components/ui/Primitives';
import { NoticeModal, PromptModal } from '@/components/ui/FeedbackModals';
import { useJournalStore } from '@/data/journalStore';
import {
  computeCompanionSummary,
  computeCycleCare,
  pickMemoryEcho,
} from '@/domain/insights';
import { renderProfileMarkdown } from '@/domain/markdown';
import {
  getSectionDef,
  isHerValidMemory,
  PRIMARY_DOCUMENT_SECTIONS,
} from '@/domain/sections';
import { MemoryEntry, ProfileSectionKey } from '@/domain/types';
import { formatDateLabel } from '@/domain/utils';
import { RootStackParamList } from '@/navigation/types';
import { copyTextToClipboard } from '@/services/devicePickers';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import {
  CompanionDashboardCard,
  CycleCareCard,
  MemoryEchoCard,
} from './NotebookInsightsCards';

type NavProp = NativeStackNavigationProp<RootStackParamList>;

/**
 * 风格 C 手帐活文档首页：
 * 单页通读守护心语、Bento 个人简介、喜好/忌口对照、温柔红线警示横幅、带原话溯源胶囊的心愿单，以及底部折叠区。
 */
export function NotebookScreen({ personId }: { personId: string }) {
  const { colors, softShadow } = useAppTheme();
  const navigation = useNavigation<NavProp>();
  const engine = useJournalStore((s) => s.engine);
  // 订阅 revision 确保任何记忆增删改或勾选变更即时刷新视图。
  const revision = useJournalStore((s) => s.revision);

  const [searchQuery, setSearchQuery] = useState('');
  const [editingMotto, setEditingMotto] = useState(false);
  const [expandHealth, setExpandHealth] = useState(false);
  const [expandShares, setExpandShares] = useState(false);
  const [echoOffset, setEchoOffset] = useState(0);
  const [dismissEcho, setDismissEcho] = useState(false);
  const [dismissCycleCare, setDismissCycleCare] = useState(false);
  const [toastMsg, setToastMsg] = useState<{ title: string; detail?: string } | null>(
    null,
  );

  const snapshot = useMemo(() => {
    if (!engine) return null;
    const person = engine.getPerson(personId);
    if (!person) return null;
    const allMemories = engine.getMemories(personId);
    const allMessages = engine.getOrderedMessages(personId);
    const savedValid = allMemories.filter(
      (f) => f.status === 'saved' && isHerValidMemory(f),
    );
    const pendingCount = allMemories.filter((f) => f.status === 'pending').length;
    const unorgCount = engine.getUnorganizedMessages(personId).length;
    const activeJob =
      engine.organizeCheckpoint?.personId === personId
        ? engine.organizeCheckpoint
        : null;

    const grouped = new Map<ProfileSectionKey, MemoryEntry[]>();
    for (const item of savedValid) {
      const arr = grouped.get(item.section) ?? [];
      arr.push(item);
      grouped.set(item.section, arr);
    }

    const companionSummary = computeCompanionSummary(allMemories);
    const cycleCare = computeCycleCare(allMemories, (id) =>
      engine.getMessage(personId, id),
    );
    const memoryEcho = pickMemoryEcho(allMessages, { seedOffset: echoOffset });

    return {
      person,
      savedValid,
      grouped,
      pendingCount,
      unorgCount,
      activeJob,
      totalMessages: allMessages.length,
      companionSummary,
      cycleCare,
      memoryEcho,
    };
  }, [engine, personId, revision, echoOffset]);

  if (!engine || !snapshot) return null;

  const {
    person,
    savedValid,
    grouped,
    pendingCount,
    unorgCount,
    activeJob,
    totalMessages,
    companionSummary,
    cycleCare,
    memoryEcho,
  } = snapshot;
  const trimmedQuery = searchQuery.trim().toLowerCase();

  /**
   * 为某条记忆生成简洁的原话来源标签（如“来自微信聊天”），无关联原话时返回 undefined。
   */
  const resolveSourceChipLabel = (entry: MemoryEntry): string | undefined => {
    const firstId = entry.sources[0];
    if (!firstId) return undefined;
    const msg = engine.getMessage(personId, firstId);
    if (!msg) return undefined;
    return `来自${msg.platform}聊天`;
  };

  /**
   * 复制对齐《女朋友.md》全文排版的标准 Markdown 到系统剪贴板。
   */
  const handleCopyMarkdown = async () => {
    try {
      const md = renderProfileMarkdown(person, engine.getMemories(personId));
      await copyTextToClipboard(md);
      setToastMsg({
        title: '已复制整份手帐 Markdown',
        detail: `共包含 ${savedValid.filter((x) => x.section !== 'shares').length} 条档案记录，可直接粘贴备份或分享。`,
      });
    } catch (e) {
      setToastMsg({
        title: '复制未完成',
        detail: e instanceof Error ? e.message : '无法写入剪贴板',
      });
    }
  };

  const openDetail = (memoryId: string) => {
    navigation.navigate('MemoryDetail', { personId, memoryId });
  };

  const openAddInSection = (sec: ProfileSectionKey) => {
    navigation.navigate('EditMemory', { personId, initialSection: sec });
  };

  const searchHits = trimmedQuery
    ? savedValid.filter(
        (f) =>
          f.summary.toLowerCase().includes(trimmedQuery) ||
          f.slot.toLowerCase().includes(trimmedQuery) ||
          getSectionDef(f.section).title.toLowerCase().includes(trimmedQuery),
      )
    : [];

  const healthItems = grouped.get('health') ?? [];
  const shareItems = grouped.get('shares') ?? [];
  const hasAnyPrimaryItem = PRIMARY_DOCUMENT_SECTIONS.some(
    (s) => (grouped.get(s.key)?.length ?? 0) > 0,
  );

  return (
    <>
      <PageScroll>
        {/* 顶部搜索与一键导出 Markdown 工具条 */}
        <View style={styles.toolbarRow}>
          <View
            style={[
              styles.searchPill,
              { backgroundColor: colors.surface, borderColor: colors.border },
            ]}
          >
            <Search size={16} color={colors.inkMuted} />
            <Pressable style={styles.flexOne} onPress={() => undefined}>
              {/* 直接内嵌紧凑输入框便于即时检索 */}
              <SearchInlineInput
                value={searchQuery}
                onChange={setSearchQuery}
                placeholder={`在${person.name}的手帐中搜索喜好、雷点、尺寸…`}
              />
            </Pressable>
            {searchQuery.length > 0 ? (
              <Pressable
                accessibilityRole="button"
                accessibilityLabel="清空搜索"
                hitSlop={10}
                onPress={() => setSearchQuery('')}
              >
                <X size={15} color={colors.inkMuted} />
              </Pressable>
            ) : null}
          </View>

          <Pressable
            accessibilityRole="button"
            accessibilityLabel="复制全文 Markdown"
            hitSlop={6}
            onPress={handleCopyMarkdown}
            style={({ pressed }) => [
              styles.copyMdBtn,
              { backgroundColor: colors.surface, borderColor: colors.border },
              pressed && { opacity: 0.75 },
            ]}
          >
            <Copy size={16} color={colors.accent} />
          </Pressable>
        </View>

        {/* 待确认对比工作台与未整理新消息提醒横幅 */}
        {pendingCount > 0 ? (
          <Pressable
            accessibilityRole="button"
            accessibilityLabel={`查看 ${pendingCount} 条待确认记录`}
            onPress={() => navigation.navigate('PendingReview', { personId })}
            style={({ pressed }) => [
              styles.alertBanner,
              {
                backgroundColor: colors.accentSoft,
                borderColor: colors.accent,
              },
              pressed && { opacity: 0.85 },
            ]}
          >
            <AlertCircle size={18} color={colors.accent} />
            <View style={styles.flexOne}>
              <Text style={[typography.bodyMedium, { color: colors.accent }]}>
                {pendingCount} 条待确认档案记录
              </Text>
              <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                包含新旧矛盾对照或并列偏好建议，点此一键合并或裁决
              </Text>
            </View>
            <ChevronRight size={16} color={colors.accent} />
          </Pressable>
        ) : null}

        {activeJob && activeJob.phase !== 'complete' ? (
          <Pressable
            accessibilityRole="button"
            onPress={() => navigation.navigate('OrganizeConsole', { personId })}
            style={[
              styles.alertBanner,
              {
                backgroundColor: colors.sageSoft,
                borderColor: colors.sage,
              },
            ]}
          >
            <Sparkles size={18} color={colors.sage} />
            <View style={styles.flexOne}>
              <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                分幕提炼进度：{activeJob.done.length} / {activeJob.sceneCount} 幕
              </Text>
              <Text style={[typography.micro, { color: colors.inkSecondary }]}>
                点击进入整理台继续或查看详情
              </Text>
            </View>
            <ChevronRight size={16} color={colors.sage} />
          </Pressable>
        ) : unorgCount > 0 ? (
          <Pressable
            accessibilityRole="button"
            onPress={() => navigation.navigate('OrganizeConsole', { personId })}
            style={[
              styles.alertBanner,
              {
                backgroundColor: colors.surface,
                borderColor: colors.border,
              },
              softShadow,
            ]}
          >
            <Sparkles size={17} color={colors.accent} />
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary },
                styles.flexOne,
              ]}
            >
              有 {unorgCount} 条聊天原话尚未提炼入档，轻点按对话幕智能整理
            </Text>
            <ChevronRight size={15} color={colors.inkMuted} />
          </Pressable>
        ) : null}

        {/* 搜索模式结果视图 */}
        {trimmedQuery ? (
          <View style={{ marginTop: spacing.md }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: spacing.sm },
              ]}
            >
              找到 {searchHits.length} 条匹配记录
            </Text>
            {searchHits.length === 0 ? (
              <EmptyStateCard
                title="未找到匹配的档案条目"
                description="试试换个关键词，或切换到「原话」页签搜索原始聊天记录。"
              />
            ) : (
              <TwoColumnProfileTable
                items={searchHits.map((f) => ({
                  id: f.id,
                  slot: `${getSectionDef(f.section).title.split(' · ')[0]} · ${f.slot}`,
                  summary: f.summary,
                }))}
                onPressItem={openDetail}
              />
            )}
          </View>
        ) : (
          <>
            {/* 置顶核心守护心语渐变横幅 */}
            <HeroMottoCard
              motto={person.motto}
              onEdit={() => setEditingMotto(true)}
            />

            {/* 功能 1 & 7：陪伴天数、纪念日倒计时与恋爱小报入口仪表盘 */}
            <CompanionDashboardCard
              personName={person.name}
              summary={companionSummary}
              totalMessages={totalMessages}
              onPressReport={() =>
                navigation.navigate('LoveReport', { personId })
              }
              onPressDateMemory={openDetail}
              onPressAddDate={() => openAddInSection('dates')}
            />

            {/* 功能 3：经期窗口临近/进行中贴心关怀提示（常规期自动隐藏不打扰） */}
            {cycleCare &&
            (cycleCare.phase === 'active' || cycleCare.phase === 'upcoming') &&
            !dismissCycleCare ? (
              <CycleCareCard
                cycle={cycleCare}
                onPressRecord={() => openAddInSection('health')}
                onDismiss={() => setDismissCycleCare(true)}
              />
            ) : null}

            {/* 功能 5：那年今日 / 时光拾句回忆卡片 */}
            {memoryEcho && !dismissEcho ? (
              <MemoryEchoCard
                echo={memoryEcho}
                onPressMessage={(anchorMessageId) =>
                  navigation.navigate('MessageThread', {
                    personId,
                    anchorMessageId,
                  })
                }
                onShuffle={() => setEchoOffset((v) => v + 1)}
                onDismiss={() => setDismissEcho(true)}
              />
            ) : null}

            {!hasAnyPrimaryItem && healthItems.length === 0 ? (
              <EmptyStateCard
                title={`开始记录关于${person.name}的一切`}
                description="导入微信 / 抖音 / 小红书聊天记录自动分幕提炼，或随手记下她的喜好、尺码、雷点与心愿。"
                actionLabel="导入历史聊天记录"
                onAction={() => navigation.navigate('ImportWizard', { personId })}
              />
            ) : null}

            {/* 逐板块渲染风格 C 活文档 */}
            {PRIMARY_DOCUMENT_SECTIONS.map((sec) => {
              const items = grouped.get(sec.key) ?? [];
              if (items.length === 0 && !hasAnyPrimaryItem) return null;

              return (
                <View key={sec.key}>
                  <SectionHeader
                    title={sec.title}
                    badge={items.length > 0 ? String(items.length) : undefined}
                    onAction={() => openAddInSection(sec.key)}
                  />

                  {items.length === 0 ? (
                    <Pressable
                      accessibilityRole="button"
                      onPress={() => openAddInSection(sec.key)}
                      style={[
                        styles.emptySectionHint,
                        {
                          backgroundColor: colors.surfaceSoft,
                          borderColor: colors.border,
                        },
                      ]}
                    >
                      <Text
                        style={[typography.caption, { color: colors.inkMuted }]}
                      >
                        暂无记录，轻点添加第一条「{sec.suggestedSlots.slice(0, 3).join(' / ')}」
                      </Text>
                    </Pressable>
                  ) : sec.layout === 'bento_kv' ? (
                    /* 风格 C 专属 Bento 双拼圆角信息网格 */
                    <View style={styles.bentoGrid}>
                      {items.map((item) => {
                        const isWide = item.summary.length > 14;
                        return (
                          <Pressable
                            key={item.id}
                            accessibilityRole="button"
                            onPress={() => openDetail(item.id)}
                            style={({ pressed }) => [
                              styles.bentoTile,
                              isWide ? styles.bentoWide : styles.bentoHalf,
                              {
                                backgroundColor: colors.surface,
                                borderColor: colors.border,
                              },
                              softShadow,
                              pressed && { opacity: 0.86 },
                            ]}
                          >
                            <Text
                              style={[
                                typography.micro,
                                { color: colors.accent, fontWeight: '600' },
                              ]}
                            >
                              {item.slot}
                            </Text>
                            <Text
                              style={[
                                typography.bodyMedium,
                                { color: colors.ink, marginTop: 4 },
                              ]}
                            >
                              {item.summary}
                            </Text>
                          </Pressable>
                        );
                      })}
                    </View>
                  ) : sec.layout === 'taboo' ? (
                    <TabooBannerCard items={items} onPressItem={openDetail} />
                  ) : sec.layout === 'table' ? (
                    <View>
                      {/* 仅在「她的喜好」少量条目时展示顶部柔和速览胶囊；「不喜欢与忌口」统一仅以表格展示 */}
                      {sec.key === 'likes' && items.length <= 6 ? (
                        <View style={styles.pillCloudRow}>
                          {items.map((item) => (
                            <Pressable
                              key={`tag-${item.id}`}
                              onPress={() => openDetail(item.id)}
                              style={[
                                styles.quickTagPill,
                                { backgroundColor: colors.surfaceSoft },
                              ]}
                            >
                              <Text
                                style={[
                                  typography.caption,
                                  { color: colors.ink },
                                ]}
                              >
                                {item.slot && item.slot !== '食物' && item.slot !== '记录'
                                  ? `${item.slot} · ${item.summary}`
                                  : item.summary}
                              </Text>
                            </Pressable>
                          ))}
                        </View>
                      ) : null}
                      <TwoColumnProfileTable
                        items={items}
                        tone={sec.key === 'dislikes' ? 'dislike' : 'default'}
                        onPressItem={openDetail}
                      />
                    </View>
                  ) : sec.layout === 'checklist' ? (
                    <View>
                      {[
                        ...items.filter((x) => !x.done),
                        ...items.filter((x) => x.done),
                      ].map((item) => (
                        <ChecklistCardRow
                          key={item.id}
                          summary={item.summary}
                          done={Boolean(item.done)}
                          sourceLabel={resolveSourceChipLabel(item)}
                          onToggle={() =>
                            engine.toggleChecklist(personId, item.id)
                          }
                          onPressDetail={() => openDetail(item.id)}
                        />
                      ))}
                    </View>
                  ) : sec.layout === 'guide' ? (
                    <SoftCard padded={false}>
                      {items.map((item, idx) => (
                        <Pressable
                          key={item.id}
                          accessibilityRole="button"
                          onPress={() => openDetail(item.id)}
                          style={({ pressed }) => [
                            styles.guideRow,
                            idx < items.length - 1 && {
                              borderBottomWidth: StyleSheet.hairlineWidth,
                              borderBottomColor: colors.border,
                            },
                            pressed && { backgroundColor: colors.surfaceSoft },
                          ]}
                        >
                          <View style={styles.guideHeader}>
                            <HeartHandshake size={15} color={colors.accent} />
                            <Text
                              style={[
                                typography.caption,
                                { color: colors.accent, fontWeight: '600' },
                              ]}
                            >
                              {item.slot || '相处共识'}
                            </Text>
                          </View>
                          <Text
                            style={[
                              typography.body,
                              { color: colors.ink, marginTop: 4 },
                            ]}
                          >
                            {item.summary}
                          </Text>
                        </Pressable>
                      ))}
                    </SoftCard>
                  ) : null}
                </View>
              );
            })}

            {/* 底部收纳折叠区 1：健康与经期记录 */}
            <View style={{ marginTop: spacing.xl }}>
              <SoftCard padded={false}>
                <Pressable
                  accessibilityRole="button"
                  onPress={() => setExpandHealth((v) => !v)}
                  style={styles.collapseHeader}
                >
                  <View style={styles.collapseTitleGroup}>
                    <Stethoscope size={17} color={colors.accent} />
                    <Text style={[typography.cardTitle, { color: colors.ink }]}>
                      健康与经期记录
                    </Text>
                    <Text
                      style={[typography.caption, { color: colors.inkMuted }]}
                    >
                      ({healthItems.length})
                    </Text>
                    {cycleCare && cycleCare.phase === 'normal' ? (
                      <View
                        style={[
                          styles.inlineAddChip,
                          { backgroundColor: colors.accentSoft },
                        ]}
                      >
                        <Text
                          style={[typography.micro, { color: colors.accent }]}
                        >
                          经期预计 {cycleCare.daysUntilNext} 天后
                        </Text>
                      </View>
                    ) : null}
                  </View>
                  <View style={styles.collapseRight}>
                    <Pressable
                      hitSlop={8}
                      onPress={() => openAddInSection('health')}
                      style={[
                        styles.inlineAddChip,
                        { backgroundColor: colors.surfaceSoft },
                      ]}
                    >
                      <Text
                        style={[typography.micro, { color: colors.accent }]}
                      >
                        ＋ 记录
                      </Text>
                    </Pressable>
                    {expandHealth ? (
                      <ChevronUp size={17} color={colors.inkMuted} />
                    ) : (
                      <ChevronDown size={17} color={colors.inkMuted} />
                    )}
                  </View>
                </Pressable>

                {expandHealth ? (
                  <View
                    style={[
                      styles.collapseBody,
                      { borderTopColor: colors.border },
                    ]}
                  >
                    {healthItems.length === 0 ? (
                      <Text
                        style={[
                          typography.caption,
                          { color: colors.inkMuted, padding: spacing.md },
                        ]}
                      >
                        暂无经期或生病记录，提炼聊天中提到的经期/感冒/发烧时会自动归入此处。
                      </Text>
                    ) : (
                      healthItems.map((h, idx) => {
                        const firstSrc = h.sources[0]
                          ? engine.getMessage(personId, h.sources[0])
                          : undefined;
                        const dateStr =
                          h.startedOn ||
                          (firstSrc ? formatDateLabel(firstSrc.time) : '');
                        return (
                          <Pressable
                            key={h.id}
                            onPress={() => openDetail(h.id)}
                            style={[
                              styles.healthRow,
                              idx < healthItems.length - 1 && {
                                borderBottomWidth: StyleSheet.hairlineWidth,
                                borderBottomColor: colors.border,
                              },
                            ]}
                          >
                            <CalendarHeart size={16} color={colors.accent} />
                            <View style={styles.flexOne}>
                              <Text
                                style={[
                                  typography.bodyMedium,
                                  { color: colors.ink },
                                ]}
                              >
                                {h.slot}：{h.summary}
                              </Text>
                              {dateStr ? (
                                <Text
                                  style={[
                                    typography.micro,
                                    { color: colors.inkMuted },
                                  ]}
                                >
                                  {h.startedOn ? `开始于 ${h.startedOn}` : dateStr}
                                </Text>
                              ) : null}
                            </View>
                            <ChevronRight size={15} color={colors.inkMuted} />
                          </Pressable>
                        );
                      })
                    )}
                  </View>
                ) : null}
              </SoftCard>
            </View>

            {/* 底部收纳折叠区 2：分享过的链接与视频卡片 */}
            {shareItems.length > 0 ? (
              <View style={{ marginTop: spacing.md }}>
                <SoftCard padded={false}>
                  <Pressable
                    accessibilityRole="button"
                    onPress={() => setExpandShares((v) => !v)}
                    style={styles.collapseHeader}
                  >
                    <View style={styles.collapseTitleGroup}>
                      <Share2 size={17} color={colors.accent} />
                      <Text
                        style={[typography.cardTitle, { color: colors.ink }]}
                      >
                        分享过的内容
                      </Text>
                      <Text
                        style={[typography.caption, { color: colors.inkMuted }]}
                      >
                        ({shareItems.length})
                      </Text>
                    </View>
                    {expandShares ? (
                      <ChevronUp size={17} color={colors.inkMuted} />
                    ) : (
                      <ChevronDown size={17} color={colors.inkMuted} />
                    )}
                  </Pressable>

                  {expandShares ? (
                    <View
                      style={[
                        styles.collapseBody,
                        { borderTopColor: colors.border },
                      ]}
                    >
                      {shareItems.slice(0, 30).map((sh, idx) => {
                        const msg = sh.sources[0]
                          ? engine.getMessage(personId, sh.sources[0])
                          : undefined;
                        return (
                          <Pressable
                            key={sh.id}
                            onPress={() => {
                              if (msg?.url) {
                                Linking.openURL(msg.url).catch(() => undefined);
                              } else if (msg) {
                                navigation.navigate('MessageThread', {
                                  personId,
                                  anchorMessageId: msg.id,
                                });
                              }
                            }}
                            style={[
                              styles.healthRow,
                              idx < Math.min(shareItems.length, 30) - 1 && {
                                borderBottomWidth: StyleSheet.hairlineWidth,
                                borderBottomColor: colors.border,
                              },
                            ]}
                          >
                            <View style={styles.flexOne}>
                              <Text
                                numberOfLines={2}
                                style={[
                                  typography.bodyMedium,
                                  { color: colors.ink },
                                ]}
                              >
                                {sh.summary}
                              </Text>
                              {msg ? (
                                <Text
                                  style={[
                                    typography.micro,
                                    { color: colors.inkMuted, marginTop: 2 },
                                  ]}
                                >
                                  {msg.speaker}分享于 {msg.platform} ·{' '}
                                  {formatDateLabel(msg.time)}
                                </Text>
                              ) : null}
                            </View>
                            {msg?.url ? (
                              <ExternalLink size={15} color={colors.accent} />
                            ) : (
                              <ChevronRight size={15} color={colors.inkMuted} />
                            )}
                          </Pressable>
                        );
                      })}
                    </View>
                  ) : null}
                </SoftCard>
              </View>
            ) : null}

            {/* 底部快捷补充按钮区 */}
            <View style={styles.footerActions}>
              <PillButton
                label="导入聊天记录"
                variant="soft"
                onPress={() => navigation.navigate('ImportWizard', { personId })}
                style={styles.flexOne}
              />
              <PillButton
                label="智能整理档案"
                variant="outline"
                onPress={() =>
                  navigation.navigate('OrganizeConsole', { personId })
                }
                style={styles.flexOne}
              />
            </View>
          </>
        )}
      </PageScroll>

      {/* 编辑守护心语弹窗 */}
      <PromptModal
        visible={editingMotto}
        title="核心守护备忘"
        placeholder="例如：多给她笃定的安全感，有情绪先抱抱安抚再谈事情。"
        initialValue={person.motto}
        allowEmpty
        multiline
        onCancel={() => setEditingMotto(false)}
        onSubmit={async (next) => {
          setEditingMotto(false);
          await engine.updatePerson(personId, { motto: next });
        }}
      />

      <NoticeModal
        visible={toastMsg !== null}
        title={toastMsg?.title ?? ''}
        detail={toastMsg?.detail}
        onClose={() => setToastMsg(null)}
      />
    </>
  );
}

/**
 * 轻量内联无边框搜索输入控件。
 */
function SearchInlineInput({
  value,
  onChange,
  placeholder,
}: {
  value: string;
  onChange: (v: string) => void;
  placeholder: string;
}) {
  const { colors } = useAppTheme();
  return (
    <TextInput
      value={value}
      onChangeText={onChange}
      placeholder={placeholder}
      placeholderTextColor={colors.inkMuted}
      style={[
        typography.caption,
        {
          color: colors.ink,
          flex: 1,
          paddingVertical: 6,
        },
      ]}
    />
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  toolbarRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    marginBottom: spacing.sm,
  },
  searchPill: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    minHeight: 42,
    paddingHorizontal: 14,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  copyMdBtn: {
    width: 42,
    height: 42,
    borderRadius: 21,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  alertBanner: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.lg,
    paddingVertical: 12,
    borderRadius: radii.lg,
    borderWidth: 1,
    marginBottom: spacing.sm,
  },
  emptySectionHint: {
    borderRadius: radii.md,
    borderWidth: 1,
    borderStyle: 'dashed',
    paddingHorizontal: spacing.lg,
    paddingVertical: 12,
  },
  bentoGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  bentoTile: {
    borderRadius: radii.lg,
    borderWidth: 1,
    paddingHorizontal: spacing.lg,
    paddingVertical: 13,
  },
  bentoHalf: {
    flexGrow: 1,
    flexBasis: '46%',
  },
  bentoWide: {
    width: '100%',
  },
  pillCloudRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginBottom: spacing.sm,
  },
  quickTagPill: {
    paddingHorizontal: 13,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  guideRow: {
    paddingHorizontal: spacing.lg,
    paddingVertical: 13,
  },
  guideHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  collapseHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.lg,
    paddingVertical: 14,
    minHeight: 52,
  },
  collapseTitleGroup: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  collapseRight: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  inlineAddChip: {
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  collapseBody: {
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  healthRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.lg,
    paddingVertical: 12,
  },
  footerActions: {
    flexDirection: 'row',
    gap: spacing.md,
    marginTop: spacing.xxl,
  },
});
