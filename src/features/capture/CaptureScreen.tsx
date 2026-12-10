import React, { useState } from 'react';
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
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  Camera,
  Check,
  ImagePlus,
  PenTool,
  X,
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
import {
  ActionSheetModal,
  ConfirmModal,
  NoticeModal,
  PromptModal,
} from '@/components/ui/FeedbackModals';
import { CredentialManager } from '@/data/credentialStore';
import { useJournalStore } from '@/data/journalStore';
import { createManualMessage } from '@/domain/importers';
import { EXTRACTABLE_SECTION_KEYS, getSectionDef } from '@/domain/sections';
import { PlatformName, ProfileSectionKey, Speaker } from '@/domain/types';
import { SubPageHeader } from '@/features/notebook/MemoryDetailScreen';
import { RootStackParamList } from '@/navigation/types';
import { AiService } from '@/services/aiService';
import {
  pickChatScreenshots,
  PickedScreenshotItem,
} from '@/services/devicePickers';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

const PLATFORMS: ReadonlyArray<PlatformName> = ['微信', '抖音', '小红书'];

interface RecognizedLine {
  speaker: Speaker;
  text: string;
}

/**
 * 「记一条」双通道补录页：
 * 1. 聊天长截图连续识别校对（支持多张选图、逐张识图、逐句改字/翻转说话人/补录/移除、保存后可选自动跳转提炼）；
 * 2. 手写直录档案（快速点选维度标签直接锁入活文档）。
 */
export function CaptureScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'CaptureNote'>) {
  const { personId, initialMode, initialSection } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);

  const [mode, setMode] = useState<'screenshot' | 'direct'>(
    initialMode ?? 'screenshot',
  );

  // 手写直录状态
  const [noteSection, setNoteSection] = useState<ProfileSectionKey>(
    initialSection ?? 'profile',
  );
  const [slotText, setSlotText] = useState('');
  const [summaryText, setSummaryText] = useState('');
  const [noteDateValue, setNoteDateValue] = useState('');
  const [noteStartedOn, setNoteStartedOn] = useState('');
  const [pickingNoteSection, setPickingNoteSection] = useState(false);

  // 截图识别状态
  const [platform, setPlatform] = useState<PlatformName>('微信');
  const [images, setImages] = useState<PickedScreenshotItem[]>([]);
  const [lines, setLines] = useState<RecognizedLine[]>([]);
  const [manualTargetSec, setManualTargetSec] = useState<
    ProfileSectionKey | 'none'
  >('none');
  const [autoExtract, setAutoExtract] = useState(true);
  const [busyPhase, setBusyPhase] = useState<string | null>(null);
  const [previewUri, setPreviewUri] = useState<string | null>(null);

  // 校对与确认弹窗状态
  const [editingIndex, setEditingIndex] = useState<number | null>(null);
  const [textModal, setTextModal] = useState<{
    mode: 'edit' | 'insert';
    index: number;
    initial: string;
  } | null>(null);
  const [pickingSaveSec, setPickingSaveSec] = useState(false);
  const [confirmScanCfg, setConfirmScanCfg] = useState<{
    base: string;
    model: string;
    apiKey: string;
  } | null>(null);
  const [noticeMsg, setNoticeMsg] = useState<{
    title: string;
    detail?: string;
  } | null>(null);

  if (!engine) return null;
  const personName = engine.getPerson(personId)?.name ?? '她';
  const noteSecDef = getSectionDef(noteSection);
  const isNoteBirthdaySlot =
    noteSection === 'profile' && slotText.includes('生日');
  const idle = busyPhase === null;

  /**
   * 选择单张或多张聊天长截图。
   */
  const handleAddImages = async () => {
    if (!idle) return;
    setBusyPhase('正在读取图片…');
    try {
      const picked = await pickChatScreenshots();
      if (picked.length > 0) {
        setImages((prev) => [...prev, ...picked]);
      }
    } catch (e) {
      setNoticeMsg({
        title: '读取截图未完成',
        detail: e instanceof Error ? e.message : '无法打开选图器',
      });
    } finally {
      setBusyPhase(null);
    }
  };

  /**
   * 校验视觉模型配置并请求用户确认后逐张识别气泡。
   */
  const prepareScan = async () => {
    if (!idle || images.length === 0) return;
    const creds = new CredentialManager();
    const cfg = await creds.readFeatureConfig('screenshot');
    if (!cfg || !cfg.apiKey.trim() || !cfg.model.trim()) {
      setNoticeMsg({
        title: '请先配置「聊天截图识别」模型',
        detail: '请前往右上角「设置 → 聊天截图识别」绑定支持看图的模型（如 Gemini / GPT-4o / 通义千问 VL）与 API Key。',
      });
      return;
    }
    setConfirmScanCfg(cfg);
  };

  const executeScan = async () => {
    const cfg = confirmScanCfg;
    setConfirmScanCfg(null);
    if (!cfg || images.length === 0) return;

    const total = images.length;
    const service = new AiService(cfg);
    let remaining = [...images];
    let emptyCount = 0;

    try {
      for (let i = 0; i < total; i++) {
        setBusyPhase(`正在识别第 ${i + 1} / ${total} 张截图…`);
        const currentImg = remaining[0];
        const bubbles = await service.transcribeChatScreenshot(
          currentImg.base64,
          platform,
        );
        if (bubbles.length === 0) emptyCount += 1;
        remaining = remaining.slice(1);
        setImages(remaining);
        setLines((prev) => [...prev, ...bubbles]);
      }
      if (emptyCount > 0) {
        setNoticeMsg({
          title: '识别已完成',
          detail: `其中 ${emptyCount} 张截图未检测到清晰的文字对话气泡。`,
        });
      }
    } catch (e) {
      setNoticeMsg({
        title: '部分截图识别中断',
        detail: `${e instanceof Error ? e.message : '网络异常'}（已成功识别的气泡与剩余未识别截图均已保留，可直接重试。）`,
      });
    } finally {
      setBusyPhase(null);
    }
  };

  /**
   * 保存校对完毕的截图对话原话，按开关决定是否立即跳转分幕提炼。
   */
  const handleSaveScreenshots = async () => {
    if (!idle || lines.length === 0) return;
    setBusyPhase('正在保存到手帐…');
    try {
      const msgs = lines.map((row, idx) =>
        createManualMessage(platform, row.speaker, row.text, {
          time: new Date(Date.now() + idx * 1000).toISOString(),
        }),
      );
      await engine.importMessages(personId, msgs, {
        manualSection:
          manualTargetSec === 'none' ? undefined : manualTargetSec,
      });
      if (autoExtract && manualTargetSec === 'none') {
        navigation.replace('OrganizeConsole', {
          personId,
          importIds: msgs.map((m) => m.id),
        });
      } else {
        navigation.goBack();
      }
    } catch (e) {
      setNoticeMsg({
        title: '保存失败',
        detail: e instanceof Error ? e.message : '请稍后重试',
      });
    } finally {
      setBusyPhase(null);
    }
  };

  /**
   * 保存手写直录档案记录（日期类板块自动组合所选日期与可选备注）。
   */
  const handleSaveDirectNote = async () => {
    try {
      if (noteSection === 'dates' && !noteDateValue.trim()) {
        setNoticeMsg({
          title: '请先选择日期',
          detail: '重要日子与纪念日请通过日期选择器选定具体日期。',
        });
        return;
      }
      const finalSummary =
        noteSection === 'dates'
          ? composeDateSummary(noteDateValue, summaryText)
          : summaryText;
      await engine.upsertMemory(personId, {
        section: noteSection,
        slot: slotText,
        summary: finalSummary,
        startedOn: noteSection === 'health' ? noteStartedOn.trim() : undefined,
      });
      navigation.goBack();
    } catch (e) {
      setNoticeMsg({
        title: '请完善内容',
        detail: e instanceof Error ? e.message : '保存失败',
      });
    }
  };

  return (
    <AppScreen>
      <SubPageHeader title="记一条" onBack={() => navigation.goBack()} />

      <PageScroll>
        {/* 顶部双通道胶囊分段切换器 */}
        <View
          style={[
            styles.segmentBar,
            { backgroundColor: colors.surfaceSoft, borderColor: colors.border },
          ]}
        >
          <Pressable
            onPress={() => idle && setMode('screenshot')}
            style={[
              styles.segmentTab,
              mode === 'screenshot' && { backgroundColor: colors.surface },
            ]}
          >
            <Camera
              size={15}
              color={mode === 'screenshot' ? colors.accent : colors.inkSecondary}
            />
            <Text
              style={[
                typography.caption,
                {
                  color:
                    mode === 'screenshot' ? colors.accent : colors.inkSecondary,
                  fontWeight: '600',
                },
              ]}
            >
              聊天截图识别
            </Text>
          </Pressable>

          <Pressable
            onPress={() => idle && setMode('direct')}
            style={[
              styles.segmentTab,
              mode === 'direct' && { backgroundColor: colors.surface },
            ]}
          >
            <PenTool
              size={15}
              color={mode === 'direct' ? colors.accent : colors.inkSecondary}
            />
            <Text
              style={[
                typography.caption,
                {
                  color: mode === 'direct' ? colors.accent : colors.inkSecondary,
                  fontWeight: '600',
                },
              ]}
            >
              手写记入档案
            </Text>
          </Pressable>
        </View>

        {mode === 'direct' ? (
          /* 通道 2：手写记入档案 */
          <View style={{ marginTop: spacing.md }}>
            <SectionHeader title="记入哪个板块" />
            <SoftCard onPress={() => setPickingNoteSection(true)}>
              <View style={styles.betweenRow}>
                <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                  {noteSecDef.title}
                </Text>
                <Text style={[typography.caption, { color: colors.accent }]}>
                  点击切换
                </Text>
              </View>
            </SoftCard>

            {noteSecDef.layout !== 'checklist' ? (
              <>
                <SectionHeader title="维度名称" />
                <SoftTextField
                  value={slotText}
                  onChangeText={setSlotText}
                  placeholder={`例如：${noteSecDef.suggestedSlots.slice(0, 3).join('、')}`}
                />
                <View style={styles.chipWrap}>
                  {noteSecDef.suggestedSlots.slice(0, 8).map((s) => (
                    <Pressable
                      key={s}
                      onPress={() => setSlotText(s)}
                      style={[
                        styles.suggestChip,
                        {
                          backgroundColor:
                            slotText.trim() === s
                              ? colors.accent
                              : colors.surfaceSoft,
                        },
                      ]}
                    >
                      <Text
                        style={[
                          typography.micro,
                          {
                            color:
                              slotText.trim() === s
                                ? colors.onAccent
                                : colors.inkSecondary,
                          },
                        ]}
                      >
                        {s}
                      </Text>
                    </Pressable>
                  ))}
                </View>
              </>
            ) : null}

            {noteSection === 'health' ? (
              <>
                <SectionHeader title="开始日期（选填）" />
                <DatePickerField
                  value={noteStartedOn}
                  placeholder="点击选择开始日期"
                  modalTitle="选择开始日期"
                  onChange={(next) => setNoteStartedOn(next)}
                />
              </>
            ) : null}

            {noteSection === 'dates' ? (
              <>
                <SectionHeader title="选择日期" />
                <DatePickerField
                  value={noteDateValue}
                  placeholder="点击选择重要日子或纪念日"
                  modalTitle="选择重要日期"
                  allowMonthDayToggle
                  onChange={(next) => setNoteDateValue(next)}
                />
              </>
            ) : null}

            {isNoteBirthdaySlot ? (
              <>
                <SectionHeader title="选择生日日期（自动匹配星座）" />
                <DatePickerField
                  value={splitDateAndNote(summaryText).dateValue}
                  placeholder="点击选择生日"
                  modalTitle="选择生日日期"
                  allowMonthDayToggle
                  defaultMode="month-day"
                  onChange={(next, parts) => {
                    if (!next) {
                      setSummaryText('');
                      return;
                    }
                    const zodiac = parts
                      ? getZodiacSign(parts.month, parts.day)
                      : '';
                    setSummaryText(zodiac ? `${next} · ${zodiac}` : next);
                  }}
                />
              </>
            ) : null}

            <SectionHeader
              title={noteSection === 'dates' ? '补充说明（选填）' : '具体内容'}
            />
            <SoftTextField
              value={summaryText}
              onChangeText={setSummaryText}
              placeholder={
                noteSection === 'dates'
                  ? '例如：在一起纪念日、第一次见面的地方…'
                  : '写下她的喜好、忌口、守护红线或需要改进的沟通细节…'
              }
              multiline
              minLines={noteSection === 'dates' ? 2 : 4}
            />

            <PillButton
              label={`保存到${personName}的手帐`}
              size="lg"
              fullWidth
              icon={<Check size={17} color={colors.onAccent} />}
              onPress={handleSaveDirectNote}
              style={{ marginTop: spacing.xxl }}
            />
          </View>
        ) : (
          /* 通道 1：聊天长截图连续识别校对 */
          <View style={{ marginTop: spacing.md }}>
            <SectionHeader title="对话来自哪个平台" />
            <View style={styles.platformRow}>
              {PLATFORMS.map((p) => {
                const active = platform === p;
                return (
                  <Pressable
                    key={p}
                    onPress={() => idle && setPlatform(p)}
                    style={[
                      styles.platformPill,
                      {
                        backgroundColor: active ? colors.accent : colors.surface,
                        borderColor: active ? colors.accent : colors.border,
                      },
                    ]}
                  >
                    <Text
                      style={[
                        typography.caption,
                        {
                          color: active ? colors.onAccent : colors.inkSecondary,
                          fontWeight: '600',
                        },
                      ]}
                    >
                      {p}
                    </Text>
                  </Pressable>
                );
              })}
            </View>

            <SectionHeader
              title="聊天截图"
              badge={images.length > 0 ? `${images.length} 张待识别` : undefined}
            />

            {images.length > 0 ? (
              <ScrollView
                horizontal
                showsHorizontalScrollIndicator={false}
                style={styles.stripScroll}
              >
                {images.map((img, idx) => (
                  <View key={img.id} style={styles.thumbItem}>
                    <Pressable onPress={() => setPreviewUri(img.uri)}>
                      <Image source={{ uri: img.uri }} style={styles.thumbImg} />
                    </Pressable>
                    <Pressable
                      disabled={!idle}
                      onPress={() =>
                        setImages((prev) => prev.filter((_, i) => i !== idx))
                      }
                      style={[
                        styles.removeThumbBtn,
                        { backgroundColor: colors.dangerSoft },
                      ]}
                    >
                      <Text
                        style={[typography.micro, { color: colors.danger }]}
                      >
                        移除
                      </Text>
                    </Pressable>
                  </View>
                ))}
              </ScrollView>
            ) : null}

            <View style={styles.scanActionsRow}>
              <PillButton
                label={images.length === 0 ? '选择聊天截图（可多选）' : '继续添加截图'}
                variant="soft"
                icon={<ImagePlus size={16} color={colors.accent} />}
                disabled={!idle}
                onPress={handleAddImages}
                style={styles.flexOne}
              />
              {images.length > 0 || busyPhase ? (
                <PillButton
                  label={busyPhase ?? `识别 ${images.length} 张截图`}
                  loading={Boolean(busyPhase)}
                  disabled={!idle}
                  onPress={prepareScan}
                  style={styles.flexOne}
                />
              ) : null}
            </View>

            {lines.length > 0 ? (
              <>
                <SectionHeader
                  title={`已识别原话（${lines.length} 条）`}
                  actionLabel="清空全部"
                  onAction={idle ? () => setLines([]) : undefined}
                />
                <Text
                  style={[
                    typography.micro,
                    { color: colors.inkMuted, marginBottom: spacing.sm },
                  ]}
                >
                  轻点任意一句可修改错字、切换说话人、在下方补录或删除。
                </Text>

                <SoftCard padded={false}>
                  {lines.map((line, i) => (
                    <Pressable
                      key={`${i}-${line.text.slice(0, 10)}`}
                      disabled={!idle}
                      onPress={() => setEditingIndex(i)}
                      style={[
                        styles.recognizedLineRow,
                        i < lines.length - 1 && {
                          borderBottomWidth: StyleSheet.hairlineWidth,
                          borderBottomColor: colors.border,
                        },
                      ]}
                    >
                      <View
                        style={[
                          styles.speakerBadge,
                          {
                            backgroundColor:
                              line.speaker === '她'
                                ? colors.accentSoft
                                : colors.chipBg,
                          },
                        ]}
                      >
                        <Text
                          style={[
                            typography.micro,
                            {
                              color:
                                line.speaker === '她'
                                  ? colors.accent
                                  : colors.inkSecondary,
                              fontWeight: '600',
                            },
                          ]}
                        >
                          {line.speaker}
                        </Text>
                      </View>
                      <Text
                        style={[
                          typography.body,
                          { color: colors.ink },
                          styles.flexOne,
                        ]}
                      >
                        {line.text}
                      </Text>
                    </Pressable>
                  ))}
                </SoftCard>

                <SoftCard
                  style={{ marginTop: spacing.md }}
                  onPress={() => idle && setPickingSaveSec(true)}
                >
                  <View style={styles.betweenRow}>
                    <View>
                      <Text
                        style={[typography.bodyMedium, { color: colors.ink }]}
                      >
                        {manualTargetSec === 'none'
                          ? '保存为聊天原话'
                          : `直接入册到：${getSectionDef(manualTargetSec).title}`}
                      </Text>
                      <Text
                        style={[typography.micro, { color: colors.inkMuted }]}
                      >
                        可只存原话交由 AI 提炼，也可直接指定板块入档
                      </Text>
                    </View>
                    <Text
                      style={[typography.caption, { color: colors.accent }]}
                    >
                      更改
                    </Text>
                  </View>
                </SoftCard>

                {manualTargetSec === 'none' ? (
                  <SoftCard style={{ marginTop: spacing.sm }}>
                    <View style={styles.betweenRow}>
                      <View style={styles.flexOne}>
                        <Text
                          style={[typography.bodyMedium, { color: colors.ink }]}
                        >
                          保存后立即进入 AI 提炼
                        </Text>
                        <Text
                          style={[typography.micro, { color: colors.inkMuted }]}
                        >
                          {autoExtract
                            ? '已开启：保存原话后直接跳转提炼入档'
                            : '已关闭：先保存到原话时间线'}
                        </Text>
                      </View>
                      <Switch
                        value={autoExtract}
                        onValueChange={setAutoExtract}
                        trackColor={{
                          false: colors.border,
                          true: colors.accent,
                        }}
                      />
                    </View>
                  </SoftCard>
                ) : null}

                <PillButton
                  label={`保存到${personName}的手帐`}
                  size="lg"
                  fullWidth
                  disabled={!idle}
                  onPress={handleSaveScreenshots}
                  style={{ marginTop: spacing.xl }}
                />
              </>
            ) : null}
          </View>
        )}
      </PageScroll>

      {/* 预览原图大图弹窗 */}
      <Modal
        visible={previewUri !== null}
        transparent
        animationType="fade"
        onRequestClose={() => setPreviewUri(null)}
      >
        <View style={[styles.previewBackdrop, { backgroundColor: colors.scrim }]}>
          <Pressable
            onPress={() => setPreviewUri(null)}
            style={styles.closePreviewBtn}
          >
            <X size={24} color="#FFFFFF" />
          </Pressable>
          {previewUri ? (
            <Image
              source={{ uri: previewUri }}
              resizeMode="contain"
              style={styles.fullPreviewImg}
            />
          ) : null}
        </View>
      </Modal>

      {/* 手写板块选择 */}
      <ActionSheetModal
        visible={pickingNoteSection}
        title="选择记入的板块"
        options={EXTRACTABLE_SECTION_KEYS.map((k) => ({
          key: k,
          label: getSectionDef(k).title,
        }))}
        onClose={() => setPickingNoteSection(false)}
        onSelect={(k) => {
          setPickingNoteSection(false);
          const nextSec = k as ProfileSectionKey;
          if (nextSec !== noteSection) {
            if (noteSection === 'dates' && nextSec !== 'dates') {
              setSummaryText(composeDateSummary(noteDateValue, summaryText));
              setNoteDateValue('');
            } else if (noteSection !== 'dates' && nextSec === 'dates') {
              const parsed = splitDateAndNote(summaryText);
              setNoteDateValue(parsed.dateValue);
              setSummaryText(parsed.note);
            }
            setNoteSection(nextSec);
          }
        }}
      />

      {/* 截图直存板块选择 */}
      <ActionSheetModal
        visible={pickingSaveSec}
        title="选择保存方式"
        options={[
          { key: 'none', label: '只保存为聊天原话（推荐交由 AI 提炼）' },
          ...EXTRACTABLE_SECTION_KEYS.map((k) => ({
            key: k,
            label: `直接存入：${getSectionDef(k).title}`,
          })),
        ]}
        onClose={() => setPickingSaveSec(false)}
        onSelect={(k) => {
          setPickingSaveSec(false);
          setManualTargetSec(k as ProfileSectionKey | 'none');
        }}
      />

      {/* 单句校对菜单 */}
      <ActionSheetModal
        visible={editingIndex !== null}
        title="校对这条原话"
        options={
          editingIndex !== null && lines[editingIndex]
            ? [
                { key: 'edit', label: '修改文字内容' },
                {
                  key: 'flip',
                  label: `改为“${lines[editingIndex].speaker === '她' ? '我' : '她'}”说的`,
                },
                { key: 'insert', label: '在下方补录一条原话' },
                { key: 'delete', label: '移除此条', destructive: true },
              ]
            : []
        }
        onClose={() => setEditingIndex(null)}
        onSelect={(actKey) => {
          const idx = editingIndex;
          setEditingIndex(null);
          if (idx === null || !lines[idx]) return;
          if (actKey === 'delete') {
            setLines((prev) => prev.filter((_, i) => i !== idx));
          } else if (actKey === 'flip') {
            setLines((prev) =>
              prev.map((item, i) =>
                i === idx
                  ? { ...item, speaker: item.speaker === '她' ? '我' : '她' }
                  : item,
              ),
            );
          } else if (actKey === 'edit') {
            setTextModal({
              mode: 'edit',
              index: idx,
              initial: lines[idx].text,
            });
          } else if (actKey === 'insert') {
            setTextModal({ mode: 'insert', index: idx, initial: '' });
          }
        }}
      />

      {/* 改字或补录弹窗 */}
      <PromptModal
        visible={textModal !== null}
        title={textModal?.mode === 'insert' ? '在下方补录原话' : '修改识别原话'}
        initialValue={textModal?.initial ?? ''}
        multiline
        onCancel={() => setTextModal(null)}
        onSubmit={(val) => {
          const cur = textModal;
          setTextModal(null);
          if (!cur) return;
          if (cur.mode === 'edit') {
            setLines((prev) =>
              prev.map((item, i) =>
                i === cur.index ? { ...item, text: val } : item,
              ),
            );
          } else {
            setLines((prev) => {
              const copy = [...prev];
              copy.splice(cur.index + 1, 0, {
                speaker: prev[cur.index]?.speaker ?? '她',
                text: val,
              });
              return copy;
            });
          }
        }}
      />

      {/* 调用视觉模型二次确认 */}
      <ConfirmModal
        visible={confirmScanCfg !== null}
        title={`识别 ${images.length} 张聊天截图？`}
        detail={`将按顺序发给 ${confirmScanCfg?.model ?? ''} 提取对话气泡，识别后可在本地逐句校对。`}
        confirmLabel="开始识别"
        onCancel={() => setConfirmScanCfg(null)}
        onConfirm={executeScan}
      />

      <NoticeModal
        visible={noticeMsg !== null}
        title={noticeMsg?.title ?? ''}
        detail={noticeMsg?.detail}
        onClose={() => setNoticeMsg(null)}
      />
    </AppScreen>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  segmentBar: {
    flexDirection: 'row',
    borderRadius: radii.pill,
    borderWidth: 1,
    padding: 4,
  },
  segmentTab: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    minHeight: 38,
    borderRadius: radii.pill,
  },
  betweenRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.md,
  },
  chipWrap: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    marginTop: spacing.sm,
  },
  suggestChip: {
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  platformRow: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  platformPill: {
    flex: 1,
    minHeight: 40,
    borderRadius: radii.pill,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  stripScroll: {
    marginBottom: spacing.md,
  },
  thumbItem: {
    marginRight: spacing.sm,
    alignItems: 'center',
    gap: 6,
  },
  thumbImg: {
    width: 88,
    height: 112,
    borderRadius: radii.md,
  },
  removeThumbBtn: {
    paddingHorizontal: 10,
    paddingVertical: 3,
    borderRadius: radii.pill,
  },
  scanActionsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  recognizedLineRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: spacing.sm,
    paddingHorizontal: spacing.md,
    paddingVertical: 11,
  },
  speakerBadge: {
    paddingHorizontal: 8,
    paddingVertical: 2,
    borderRadius: radii.pill,
    marginTop: 2,
  },
  previewBackdrop: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.lg,
  },
  closePreviewBtn: {
    position: 'absolute',
    top: 52,
    right: 24,
    zIndex: 10,
    padding: 10,
  },
  fullPreviewImg: {
    width: '100%',
    height: '82%',
  },
});
