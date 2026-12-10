import React, { useMemo, useState } from 'react';
import {
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  ArrowLeft,
  MessageCircle,
  Pencil,
  Sparkles,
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
  composeDateSummary,
  DatePickerField,
  getZodiacSign,
  splitDateAndNote,
} from '@/components/ui/DatePickerField';
import { ActionSheetModal, ConfirmModal, NoticeModal } from '@/components/ui/FeedbackModals';
import { useJournalStore } from '@/data/journalStore';
import { useStealthStore } from '@/data/stealthStore';
import { compareEvidence } from '@/domain/memoryExecutor';
import { EXTRACTABLE_SECTION_KEYS, getSectionDef } from '@/domain/sections';
import { ChatMessage, ProfileSectionKey } from '@/domain/types';
import { formatDateTimeLabel } from '@/domain/utils';
import { RootStackParamList } from '@/navigation/types';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

/**
 * 顶部子页面通用导航头，保留 >= 44pt 返回触控热区。
 */
export function SubPageHeader({
  title,
  onBack,
  right,
}: {
  title: string;
  onBack: () => void;
  right?: React.ReactNode;
}) {
  const { colors } = useAppTheme();
  return (
    <View style={[styles.headerBar, { borderBottomColor: colors.border }]}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel="返回上一页"
        hitSlop={10}
        onPress={onBack}
        style={styles.backHit}
      >
        <ArrowLeft size={21} color={colors.ink} />
      </Pressable>
      <Text
        numberOfLines={1}
        style={[typography.cardTitle, { color: colors.ink }, styles.headerTitle]}
      >
        {title}
      </Text>
      <View style={styles.headerRight}>{right}</View>
    </View>
  );
}

/**
 * 单条档案条目详情与聊天原话上下文溯源页：
 * 支持直接阅读关联的原话气泡、展开前后对话语境、修改条目或安全删除。
 */
export function MemoryDetailScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'MemoryDetail'>) {
  const { personId, memoryId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);
  const assistantUnlocked = useStealthStore((s) => s.assistantUnlocked);
  const [confirmDelete, setConfirmDelete] = useState(false);

  const memory = useMemo(
    () => engine?.getMemory(personId, memoryId),
    [engine, personId, memoryId, revision],
  );

  // 仅展示当前最新内容关联的聊天原话，并按发言时间倒序（最新记录置顶），避免历史旧原话掩盖最新内容溯源。
  const sourceMessages = useMemo(() => {
    if (!engine || !memory) return [];
    const ids = Array.from(new Set(memory.sources));
    return ids
      .map((id) => engine.getMessage(personId, id))
      .filter((m): m is ChatMessage => Boolean(m))
      .sort((a, b) => compareEvidence(b, a));
  }, [engine, personId, memory, revision]);

  if (!engine || !memory) {
    return (
      <AppScreen>
        <SubPageHeader title="档案详情" onBack={() => navigation.goBack()} />
        <PageScroll>
          <Text style={[typography.body, { color: colors.inkSecondary }]}>
            该条目已被移除或合并。
          </Text>
        </PageScroll>
      </AppScreen>
    );
  }

  const secDef = getSectionDef(memory.section);

  return (
    <AppScreen>
      <SubPageHeader
        title={secDef.title}
        onBack={() => navigation.goBack()}
        right={
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="编辑条目"
            hitSlop={8}
            onPress={() =>
              navigation.navigate('EditMemory', { personId, memoryId })
            }
            style={[styles.iconBtn, { backgroundColor: colors.surfaceSoft }]}
          >
            <Pencil size={16} color={colors.accent} />
          </Pressable>
        }
      />

      <PageScroll>
        <SoftCard>
          <View style={styles.metaBadgesRow}>
            <View
              style={[
                styles.sectionTag,
                { backgroundColor: colors.accentSoft },
              ]}
            >
              <Text style={[typography.caption, { color: colors.accent }]}>
                {secDef.title} · {memory.slot}
              </Text>
            </View>
            {memory.startedOn ? (
              <Text style={[typography.caption, { color: colors.inkMuted }]}>
                开始于 {memory.startedOn}
              </Text>
            ) : null}
          </View>

          <Text
            style={[
              typography.sectionTitle,
              { color: colors.ink, marginTop: spacing.md },
            ]}
          >
            {memory.summary}
          </Text>

          {secDef.layout === 'checklist' ? (
            <View style={{ marginTop: spacing.lg }}>
              <PillButton
                label={memory.done ? '✓ 已完成（点击标为待办）' : '标记为已完成'}
                variant={memory.done ? 'sage' : 'soft'}
                onPress={() => engine.toggleChecklist(personId, memory.id)}
              />
            </View>
          ) : null}
        </SoftCard>

        <SectionHeader
          title="聊天原话溯源"
          badge={
            sourceMessages.length > 0 ? `${sourceMessages.length} 条` : undefined
          }
        />

        {sourceMessages.length === 0 ? (
          <SoftCard>
            <Text style={[typography.body, { color: colors.inkMuted }]}>
              此条为手写或手动更新记录，未关联最新聊天原话。
            </Text>
          </SoftCard>
        ) : (
          sourceMessages.map((msg) => (
            <SoftCard key={msg.id} style={{ marginBottom: spacing.sm }}>
              <View style={styles.msgHeader}>
                <Text
                  style={[
                    typography.caption,
                    {
                      color:
                        msg.speaker === '她' ? colors.accent : colors.inkSecondary,
                      fontWeight: '600',
                    },
                  ]}
                >
                  {msg.speaker} · {msg.platform}
                </Text>
                <Text style={[typography.micro, { color: colors.inkMuted }]}>
                  {formatDateTimeLabel(msg.time)}
                </Text>
              </View>
              <Text
                style={[
                  typography.body,
                  { color: colors.ink, marginTop: spacing.xs },
                ]}
              >
                {msg.text}
              </Text>
              <View style={styles.msgActionRow}>
                <PillButton
                  size="sm"
                  variant="soft"
                  label="查看前后完整对话"
                  icon={<MessageCircle size={13} color={colors.accent} />}
                  onPress={() =>
                    navigation.navigate('MessageThread', {
                      personId,
                      anchorMessageId: msg.id,
                    })
                  }
                />
                {assistantUnlocked && msg.speaker === '她' ? (
                  <PillButton
                    size="sm"
                    variant="outline"
                    label="帮我回这句"
                    icon={<Sparkles size={13} color={colors.ink} />}
                    onPress={() =>
                      navigation.navigate('ReplyStandalone', {
                        personId,
                        sourceMessageId: msg.id,
                      })
                    }
                  />
                ) : null}
              </View>
            </SoftCard>
          ))
        )}

        <View style={styles.bottomDangerZone}>
          <PillButton
            label="编辑这条档案"
            variant="outline"
            onPress={() =>
              navigation.navigate('EditMemory', { personId, memoryId })
            }
            style={styles.flexOne}
          />
          <PillButton
            label="移除此条"
            variant="danger"
            icon={<Trash2 size={15} color={colors.danger} />}
            onPress={() => setConfirmDelete(true)}
            style={styles.flexOne}
          />
        </View>
      </PageScroll>

      <ConfirmModal
        visible={confirmDelete}
        title="移除这条档案记录？"
        detail="移除后不会删除原始聊天记录，且系统会记住本次忽略，后续重新整理时不会再次自动冒出。"
        confirmLabel="确认移除"
        destructive
        onCancel={() => setConfirmDelete(false)}
        onConfirm={async () => {
          setConfirmDelete(false);
          await engine.deleteMemory(personId, memory.id);
          navigation.goBack();
        }}
      />
    </AppScreen>
  );
}

/**
 * 新建或编辑单条活文档记录页面（支持板块切换与预设常用维度胶囊快速点选）。
 */
export function EditMemoryScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'EditMemory'>) {
  const { personId, memoryId, initialSection } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);

  const existing = memoryId ? engine?.getMemory(personId, memoryId) : undefined;
  const initialSec: ProfileSectionKey =
    existing?.section ?? initialSection ?? 'profile';
  const initialDateParts =
    initialSec === 'dates' && existing?.summary
      ? splitDateAndNote(existing.summary)
      : { dateValue: '', note: '' };

  const [section, setSection] = useState<ProfileSectionKey>(initialSec);
  const [slot, setSlot] = useState(existing?.slot ?? '');
  const [summary, setSummary] = useState(
    initialSec === 'dates' ? initialDateParts.note : (existing?.summary ?? ''),
  );
  const [selectedDate, setSelectedDate] = useState(initialDateParts.dateValue);
  const [startedOn, setStartedOn] = useState(existing?.startedOn ?? '');
  const [pickingSection, setPickingSection] = useState(false);
  const [errMsg, setErrMsg] = useState<string | null>(null);

  if (!engine) return null;
  const secDef = getSectionDef(section);
  const isBirthdaySlot = section === 'profile' && slot.includes('生日');

  /**
   * 切换板块时同步在 `dates` 专用日期态与通用文本态之间无损转换。
   */
  const handleChangeSection = (nextSection: ProfileSectionKey) => {
    if (nextSection === section) return;
    if (section === 'dates' && nextSection !== 'dates') {
      setSummary(composeDateSummary(selectedDate, summary));
      setSelectedDate('');
    } else if (section !== 'dates' && nextSection === 'dates') {
      const parsed = splitDateAndNote(summary);
      setSelectedDate(parsed.dateValue);
      setSummary(parsed.note);
    }
    setSection(nextSection);
  };

  /**
   * 校验并保存档案条目：日期类板块统一由日期选择器产出日期值，禁止手输日期。
   */
  const handleSave = async () => {
    try {
      const finalSummary =
        section === 'dates'
          ? composeDateSummary(selectedDate, summary)
          : summary;
      if (section === 'dates' && !selectedDate.trim()) {
        setErrMsg('请先点击选择日期。');
        return;
      }
      await engine.upsertMemory(personId, {
        id: memoryId,
        section,
        slot,
        summary: finalSummary,
        startedOn: section === 'health' ? startedOn.trim() : undefined,
      });
      navigation.goBack();
    } catch (e) {
      setErrMsg(e instanceof Error ? e.message : '保存失败');
    }
  };

  return (
    <AppScreen>
      <SubPageHeader
        title={existing ? '编辑档案条目' : '新增档案条目'}
        onBack={() => navigation.goBack()}
      />
      <PageScroll>
        <Text style={[typography.caption, { color: colors.inkSecondary }]}>
          所属档案板块
        </Text>
        <SoftCard
          style={{ marginTop: spacing.xs }}
          onPress={() => setPickingSection(true)}
          accessibilityLabel="切换所属板块"
        >
          <View style={styles.pickerRow}>
            <Text style={[typography.bodyMedium, { color: colors.ink }]}>
              {secDef.title}
            </Text>
            <Text style={[typography.caption, { color: colors.accent }]}>
              切换板块
            </Text>
          </View>
        </SoftCard>

        {secDef.layout !== 'checklist' ? (
          <View style={{ marginTop: spacing.lg }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: spacing.xs },
              ]}
            >
              维度名称（可点击下方常用词或自定义）
            </Text>
            <SoftTextField
              value={slot}
              onChangeText={setSlot}
              placeholder={`例如：${secDef.suggestedSlots.slice(0, 3).join('、')}`}
            />
            <View style={styles.slotSuggestionsWrap}>
              {secDef.suggestedSlots.slice(0, 10).map((s) => {
                const active = slot.trim() === s;
                return (
                  <Pressable
                    key={s}
                    onPress={() => setSlot(s)}
                    style={[
                      styles.slotSuggestChip,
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
                        { color: active ? colors.onAccent : colors.inkSecondary },
                      ]}
                    >
                      {s}
                    </Text>
                  </Pressable>
                );
              })}
            </View>
          </View>
        ) : null}

        {section === 'health' ? (
          <View style={{ marginTop: spacing.lg }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: spacing.xs },
              ]}
            >
              开始日期（选填）
            </Text>
            <DatePickerField
              value={startedOn}
              placeholder="点击选择开始日期"
              modalTitle="选择开始日期"
              onChange={(next) => setStartedOn(next)}
            />
          </View>
        ) : null}

        {section === 'dates' ? (
          <View style={{ marginTop: spacing.lg }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: spacing.xs },
              ]}
            >
              选择日期
            </Text>
            <DatePickerField
              value={selectedDate}
              placeholder="点击选择重要日子或纪念日"
              modalTitle="选择重要日期"
              allowMonthDayToggle
              onChange={(next) => setSelectedDate(next)}
            />
          </View>
        ) : null}

        {isBirthdaySlot ? (
          <View style={{ marginTop: spacing.lg }}>
            <Text
              style={[
                typography.caption,
                { color: colors.inkSecondary, marginBottom: spacing.xs },
              ]}
            >
              选择生日日期（自动匹配星座）
            </Text>
            <DatePickerField
              value={splitDateAndNote(summary).dateValue}
              placeholder="点击选择生日"
              modalTitle="选择生日日期"
              allowMonthDayToggle
              defaultMode="month-day"
              onChange={(next, parts) => {
                if (!next) {
                  setSummary('');
                  return;
                }
                const zodiac = parts ? getZodiacSign(parts.month, parts.day) : '';
                setSummary(zodiac ? `${next} · ${zodiac}` : next);
              }}
            />
          </View>
        ) : null}

        <View style={{ marginTop: spacing.lg }}>
          <Text
            style={[
              typography.caption,
              { color: colors.inkSecondary, marginBottom: spacing.xs },
            ]}
          >
            {section === 'dates' ? '补充说明（选填）' : '具体内容'}
          </Text>
          <SoftTextField
            value={summary}
            onChangeText={setSummary}
            placeholder={
              section === 'dates'
                ? '例如：第一次牵手、每年一起吃蛋糕…'
                : '写下她的喜好、尺码、绝对不能碰的雷点或想一起完成的事…'
            }
            multiline
            minLines={section === 'dates' ? 2 : 4}
          />
        </View>

        <PillButton
          label="保存到手帐"
          size="lg"
          fullWidth
          onPress={handleSave}
          style={{ marginTop: spacing.xxl }}
        />
      </PageScroll>

      <ActionSheetModal
        visible={pickingSection}
        title="选择归属板块"
        options={EXTRACTABLE_SECTION_KEYS.map((k) => {
          const d = getSectionDef(k);
          return {
            key: k,
            label: d.title,
            subtitle: d.suggestedSlots.slice(0, 4).join(' · '),
          };
        })}
        onClose={() => setPickingSection(false)}
        onSelect={(key) => {
          setPickingSection(false);
          handleChangeSection(key as ProfileSectionKey);
        }}
      />

      <NoticeModal
        visible={errMsg !== null}
        title="提示"
        detail={errMsg ?? ''}
        onClose={() => setErrMsg(null)}
      />
    </AppScreen>
  );
}

/**
 * 聊天原话上下文气泡溯源视图（前后各取 8 条同会话消息，高亮锚点原话气泡）。
 */
export function MessageThreadScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'MessageThread'>) {
  const { personId, anchorMessageId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);

  const windowMessages = useMemo(() => {
    if (!engine) return [];
    const anchor = engine.getMessage(personId, anchorMessageId);
    if (!anchor) return [];
    const sameChat = engine
      .getOrderedMessages(personId)
      .filter(
        (m) => m.platform === anchor.platform && m.chatId === anchor.chatId,
      );
    const idx = sameChat.findIndex((m) => m.id === anchorMessageId);
    if (idx < 0) return [anchor];
    const start = Math.max(0, idx - 8);
    const end = Math.min(sameChat.length, idx + 9);
    return sameChat.slice(start, end);
  }, [engine, personId, anchorMessageId]);

  return (
    <AppScreen>
      <SubPageHeader title="对话上下文溯源" onBack={() => navigation.goBack()} />
      <PageScroll>
        {windowMessages.map((m) => {
          const isMe = m.speaker === '我';
          const isAnchor = m.id === anchorMessageId;
          return (
            <View
              key={m.id}
              style={[
                styles.bubbleWrap,
                isMe ? styles.bubbleRight : styles.bubbleLeft,
              ]}
            >
              <Text
                style={[
                  typography.micro,
                  { color: colors.inkMuted, marginBottom: 3 },
                ]}
              >
                {m.speaker} · {m.platform} · {formatDateTimeLabel(m.time)}
              </Text>
              <View
                style={[
                  styles.chatBubble,
                  {
                    backgroundColor: isMe ? colors.bubbleMe : colors.bubbleHer,
                    borderColor: isAnchor ? colors.accent : colors.border,
                    borderWidth: isAnchor ? 2 : 1,
                  },
                ]}
              >
                <Text
                  style={[
                    typography.body,
                    { color: isMe ? colors.bubbleMeText : colors.ink },
                  ]}
                >
                  {m.text}
                </Text>
              </View>
            </View>
          );
        })}
      </PageScroll>
    </AppScreen>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  headerBar: {
    flexDirection: 'row',
    alignItems: 'center',
    minHeight: 52,
    paddingHorizontal: spacing.md,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  backHit: {
    width: 44,
    height: 44,
    alignItems: 'center',
    justifyContent: 'center',
  },
  headerTitle: {
    flex: 1,
    textAlign: 'center',
  },
  headerRight: {
    minWidth: 44,
    alignItems: 'flex-end',
    justifyContent: 'center',
  },
  iconBtn: {
    width: 36,
    height: 36,
    borderRadius: 18,
    alignItems: 'center',
    justifyContent: 'center',
  },
  metaBadgesRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  sectionTag: {
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  msgHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  msgActionRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginTop: spacing.md,
  },
  bottomDangerZone: {
    flexDirection: 'row',
    gap: spacing.md,
    marginTop: spacing.xxl,
  },
  pickerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  slotSuggestionsWrap: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginTop: spacing.sm,
  },
  slotSuggestChip: {
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  bubbleWrap: {
    marginBottom: spacing.md,
    maxWidth: '86%',
  },
  bubbleLeft: {
    alignSelf: 'flex-start',
    alignItems: 'flex-start',
  },
  bubbleRight: {
    alignSelf: 'flex-end',
    alignItems: 'flex-end',
  },
  chatBubble: {
    paddingHorizontal: 14,
    paddingVertical: 10,
    borderRadius: radii.lg,
  },
});
