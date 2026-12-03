import React, { memo, useCallback, useMemo, useState } from 'react';
import {
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { useNavigation } from '@react-navigation/native';
import { NativeStackNavigationProp } from '@react-navigation/native-stack';
import { FlashList } from '@shopify/flash-list';
import {
  Download,
  MessageCircle,
  Search,
  Sparkles,
  Wand2,
  X,
} from 'lucide-react-native';
import { EmptyStateCard, PillButton } from '@/components/ui/Primitives';
import { useJournalStore } from '@/data/journalStore';
import { useStealthStore } from '@/data/stealthStore';
import { ChatMessage, PlatformName } from '@/domain/types';
import { formatDateTimeLabel } from '@/domain/utils';
import { RootStackParamList } from '@/navigation/types';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

type NavProp = NativeStackNavigationProp<RootStackParamList>;

const PLATFORM_FILTERS: ReadonlyArray<'全部' | PlatformName> = [
  '全部',
  '微信',
  '抖音',
  '小红书',
];

/**
 * Memoized 单条原话气泡卡片：遵循 `vercel-react-native-skills` 列表虚拟化规范，稳定函数与样式引用。
 */
const MessageTimelineItem = memo(function MessageTimelineItem({
  item,
  showReplyAction,
  onOpenThread,
  onReply,
}: {
  item: ChatMessage;
  showReplyAction: boolean;
  onOpenThread: (msgId: string) => void;
  onReply: (msgId: string) => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const isMe = item.speaker === '我';

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`${item.speaker}在${item.platform}说：${item.text}`}
      onPress={() => onOpenThread(item.id)}
      style={[
        styles.rowContainer,
        isMe ? styles.alignEnd : styles.alignStart,
      ]}
    >
      <View style={styles.metaLine}>
        <Text
          style={[
            typography.micro,
            { color: isMe ? colors.inkMuted : colors.accent, fontWeight: '600' },
          ]}
        >
          {item.speaker} · {item.platform}
        </Text>
        <Text style={[typography.micro, { color: colors.inkMuted }]}>
          {formatDateTimeLabel(item.time)}
        </Text>
      </View>

      <View
        style={[
          styles.bubbleCard,
          {
            backgroundColor: isMe ? colors.bubbleMe : colors.bubbleHer,
            borderColor: colors.border,
          },
          !isMe && softShadow,
        ]}
      >
        {item.isShare && item.title ? (
          <Text
            style={[
              typography.caption,
              {
                color: isMe ? colors.bubbleMeText : colors.accent,
                fontWeight: '700',
                marginBottom: 4,
              },
            ]}
          >
            [分享] {item.title}
          </Text>
        ) : null}

        <Text
          style={[
            typography.body,
            { color: isMe ? colors.bubbleMeText : colors.ink },
          ]}
        >
          {item.text}
        </Text>

        {!isMe ? (
          <View style={styles.bubbleFooter}>
            <Pressable
              hitSlop={8}
              onPress={() => onOpenThread(item.id)}
              style={styles.inlineAction}
            >
              <MessageCircle size={12} color={colors.inkMuted} />
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                上下文
              </Text>
            </Pressable>
            {showReplyAction ? (
              <Pressable
                hitSlop={8}
                onPress={() => onReply(item.id)}
                style={[
                  styles.inlineAction,
                  styles.replyPill,
                  { backgroundColor: colors.accentSoft },
                ]}
              >
                <Sparkles size={11} color={colors.accent} />
                <Text style={[typography.micro, { color: colors.accent }]}>
                  帮我回
                </Text>
              </Pressable>
            ) : null}
          </View>
        ) : null}
      </View>
    </Pressable>
  );
});

/**
 * 「原话」高性能聊天时间线页面：
 * 基于 `FlashList` 支撑数万条微信/抖音/小红书历史原话流畅检索、按平台过滤与一键拟定回复。
 */
export function SourcesScreen({ personId }: { personId: string }) {
  const { colors } = useAppTheme();
  const navigation = useNavigation<NavProp>();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);
  const assistantUnlocked = useStealthStore((s) => s.assistantUnlocked);

  const [platformFilter, setPlatformFilter] = useState<'全部' | PlatformName>('全部');
  const [query, setQuery] = useState('');

  const { filtered, totalCount, unorgCount } = useMemo(() => {
    if (!engine) {
      return {
        filtered: [] as ChatMessage[],
        totalCount: 0,
        unorgCount: 0,
      };
    }
    const all = engine.getOrderedMessages(personId);
    const unorg = engine.getUnorganizedMessages(personId).length;
    const needle = query.trim().toLowerCase();

    // 默认按时间倒序（最新消息在最上方）方便查阅最近对话。
    const list: ChatMessage[] = [];
    for (let i = all.length - 1; i >= 0; i--) {
      const m = all[i];
      if (platformFilter !== '全部' && m.platform !== platformFilter) continue;
      if (
        needle &&
        !m.text.toLowerCase().includes(needle) &&
        !m.title.toLowerCase().includes(needle)
      ) {
        continue;
      }
      list.push(m);
    }

    return {
      filtered: list,
      totalCount: all.length,
      unorgCount: unorg,
    };
  }, [engine, personId, platformFilter, query, revision]);

  const handleOpenThread = useCallback(
    (msgId: string) => {
      navigation.navigate('MessageThread', {
        personId,
        anchorMessageId: msgId,
      });
    },
    [navigation, personId],
  );

  const handleReply = useCallback(
    (msgId: string) => {
      navigation.navigate('ReplyStandalone', {
        personId,
        sourceMessageId: msgId,
      });
    },
    [navigation, personId],
  );

  const renderItem = useCallback(
    ({ item }: { item: ChatMessage }) => (
      <MessageTimelineItem
        item={item}
        showReplyAction={assistantUnlocked}
        onOpenThread={handleOpenThread}
        onReply={handleReply}
      />
    ),
    [assistantUnlocked, handleOpenThread, handleReply],
  );

  const keyExtractor = useCallback((item: ChatMessage) => item.id, []);

  return (
    <View style={styles.container}>
      {/* 顶部搜索与分幕提炼快捷栏 */}
      <View style={styles.topControls}>
        <View style={styles.searchAndActionsRow}>
          <View
            style={[
              styles.searchBox,
              { backgroundColor: colors.surface, borderColor: colors.border },
            ]}
          >
            <Search size={15} color={colors.inkMuted} />
            <TextInput
              value={query}
              onChangeText={setQuery}
              placeholder={`搜索 ${totalCount} 条聊天原话…`}
              placeholderTextColor={colors.inkMuted}
              style={[typography.caption, { color: colors.ink }, styles.inputFlex]}
            />
            {query ? (
              <Pressable hitSlop={8} onPress={() => setQuery('')}>
                <X size={15} color={colors.inkMuted} />
              </Pressable>
            ) : null}
          </View>

          <PillButton
            size="sm"
            variant="soft"
            label={unorgCount > 0 ? `提炼 (${unorgCount})` : '整理台'}
            icon={<Wand2 size={14} color={colors.accent} />}
            onPress={() => navigation.navigate('OrganizeConsole', { personId })}
          />
        </View>

        {/* 平台筛选胶囊条 */}
        <View style={styles.filterPillsRow}>
          {PLATFORM_FILTERS.map((p) => {
            const active = platformFilter === p;
            return (
              <Pressable
                key={p}
                accessibilityRole="button"
                onPress={() => setPlatformFilter(p)}
                style={[
                  styles.filterChip,
                  {
                    backgroundColor: active ? colors.accent : colors.surface,
                    borderColor: active ? colors.accent : colors.border,
                  },
                ]}
              >
                <Text
                  style={[
                    typography.micro,
                    { color: active ? colors.onAccent : colors.inkSecondary },
                  ]}
                >
                  {p}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      {/* 虚拟列表主体 */}
      {filtered.length === 0 ? (
        <View style={styles.emptyWrap}>
          <EmptyStateCard
            title={totalCount === 0 ? '还没有导入聊天原话' : '没有匹配的原话记录'}
            description={
              totalCount === 0
                ? '支持批量导入微信 Moect/WeFlow、抖音 ChatLab、小红书私信导出文件，或通过「记一条」识别长截图。'
                : '请尝试更换搜索词或切换平台筛选标签。'
            }
            actionLabel={totalCount === 0 ? '批量导入聊天记录' : undefined}
            onAction={
              totalCount === 0
                ? () => navigation.navigate('ImportWizard', { personId })
                : undefined
            }
          />
          {totalCount === 0 ? (
            <PillButton
              label="或用「记一条」识别聊天截图"
              variant="outline"
              icon={<Download size={15} color={colors.ink} />}
              onPress={() => navigation.navigate('CaptureNote', { personId })}
              style={{ alignSelf: 'center', marginTop: spacing.md }}
            />
          ) : null}
        </View>
      ) : (
        <FlashList
          data={filtered}
          renderItem={renderItem}
          keyExtractor={keyExtractor}
          estimatedItemSize={94}
          contentContainerStyle={styles.listContent}
          showsVerticalScrollIndicator={false}
        />
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  topControls: {
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.xs,
    paddingBottom: spacing.sm,
    gap: spacing.sm,
  },
  searchAndActionsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  searchBox: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    minHeight: 40,
    paddingHorizontal: 13,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  inputFlex: {
    flex: 1,
    paddingVertical: 5,
  },
  filterPillsRow: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  filterChip: {
    paddingHorizontal: 13,
    paddingVertical: 6,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  emptyWrap: {
    paddingHorizontal: spacing.lg,
  },
  listContent: {
    paddingHorizontal: spacing.lg,
    paddingBottom: 110,
  },
  rowContainer: {
    marginBottom: spacing.md,
    maxWidth: '88%',
  },
  alignStart: {
    alignSelf: 'flex-start',
    alignItems: 'flex-start',
  },
  alignEnd: {
    alignSelf: 'flex-end',
    alignItems: 'flex-end',
  },
  metaLine: {
    flexDirection: 'row',
    gap: spacing.sm,
    marginBottom: 3,
    paddingHorizontal: 4,
  },
  bubbleCard: {
    borderRadius: radii.lg,
    borderWidth: 1,
    paddingHorizontal: 14,
    paddingVertical: 10,
  },
  bubbleFooter: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'flex-end',
    gap: spacing.md,
    marginTop: spacing.sm,
  },
  inlineAction: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingVertical: 3,
  },
  replyPill: {
    paddingHorizontal: 9,
    borderRadius: radii.pill,
  },
});
