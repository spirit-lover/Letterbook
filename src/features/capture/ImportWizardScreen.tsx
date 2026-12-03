import React, { useState } from 'react';
import {
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { NativeStackScreenProps } from '@react-navigation/native-stack';
import {
  CheckCircle2,
  ChevronDown,
  ChevronUp,
  FileUp,
  Link2,
  UserCheck,
} from 'lucide-react-native';
import {
  AppScreen,
  PageScroll,
  PillButton,
  SectionHeader,
  SoftCard,
} from '@/components/ui/Primitives';
import {
  ActionSheetModal,
  ConfirmModal,
  NoticeModal,
} from '@/components/ui/FeedbackModals';
import { useJournalStore } from '@/data/journalStore';
import {
  parseExportFile,
  resolveConversationMessages,
} from '@/domain/importers';
import { ParsedConversation } from '@/domain/types';
import { formatDateLabel, formatDateTimeLabel } from '@/domain/utils';
import { SubPageHeader } from '@/features/notebook/MemoryDetailScreen';
import { RootStackParamList } from '@/navigation/types';
import { pickChatExportFile } from '@/services/devicePickers';
import { spacing, typography, useAppTheme } from '@/theme/tokens';

/**
 * 多平台大批量历史聊天记录导入向导：
 * 原生支持微信 Moect/WeFlow、抖音 ChatLab/DouyinDataReview、小红书 JSON/TXT，幂等自动去重。
 */
export function ImportWizardScreen({
  route,
  navigation,
}: NativeStackScreenProps<RootStackParamList, 'ImportWizard'>) {
  const { personId } = route.params;
  const { colors } = useAppTheme();
  const engine = useJournalStore((s) => s.engine);

  const [showGuide, setShowGuide] = useState(false);
  const [loading, setLoading] = useState(false);
  const [committing, setCommitting] = useState(false);
  const [fileName, setFileName] = useState('');
  const [conversations, setConversations] = useState<ParsedConversation[]>([]);
  const [activeConv, setActiveConv] = useState<ParsedConversation | null>(null);
  const [selfAccount, setSelfAccount] = useState<string>('');
  const [manualLinks, setManualLinks] = useState<Record<string, string>>({});
  const [pickingSession, setPickingSession] = useState(false);
  const [pickingSelf, setPickingSelf] = useState(false);
  const [pickingLinkMsg, setPickingLinkMsg] = useState(false);
  const [pendingLinkSourceId, setPendingLinkSourceId] = useState<string | null>(
    null,
  );
  const [doneConfirm, setDoneConfirm] = useState<{
    added: number;
    skippedDup: number;
    unorgTotal: number;
    targetPersonId: string;
  } | null>(null);
  const [errNotice, setErrNotice] = useState<string | null>(null);

  if (!engine) return null;

  /**
   * 选定某个解析出的单聊会话后，自动匹配已绑定的本人账号与预计新增条数。
   */
  const selectConversation = (conv: ParsedConversation) => {
    const existingMap = engine.getSessionMapping(conv.key);
    setActiveConv(conv);
    setManualLinks({});
    setSelfAccount(existingMap?.selfAccount || conv.suggestedMe || '');
  };

  /**
   * 选择并解析本地导出的聊天记录文件。
   */
  const handlePickFile = async () => {
    setLoading(true);
    try {
      const picked = await pickChatExportFile();
      if (!picked) return;
      const parsed = parseExportFile(picked.content, { fileName: picked.name });
      setFileName(picked.name);
      setConversations(parsed);
      selectConversation(parsed[0]);
    } catch (e) {
      setErrNotice(e instanceof Error ? e.message : '无法解析所选文件');
    } finally {
      setLoading(false);
    }
  };

  /**
   * 载入内置演示 Moect JSONL 样本，方便无文件时一键体验导入与分幕提炼闭环。
   */
  const handleLoadSample = () => {
    const sampleJsonl = [
      JSON.stringify({
        metadata: {
          application: 'Moect',
          session: 'wxid_sample_her',
          name: engine.getPerson(personId)?.name ?? '小禾',
        },
      }),
      JSON.stringify({
        server_id: '200101',
        create_time: 1762000000,
        sender: '我',
        sender_wxid: 'wxid_me',
        is_sender: true,
        text: '周五晚上的餐厅我来提前订好位。',
        kind: 'text',
      }),
      JSON.stringify({
        server_id: '200102',
        create_time: 1762000120,
        sender: '她',
        sender_wxid: 'wxid_sample_her',
        is_sender: false,
        text: '好呀！我喜欢喝桂花乌龙三分糖，菜里记得不要放香菜哦。',
        kind: 'text',
      }),
      JSON.stringify({
        server_id: '200103',
        create_time: 1762000240,
        sender: '她',
        sender_wxid: 'wxid_sample_her',
        is_sender: false,
        text: '还有以后有事一定要直接跟我说，我最讨厌被隐瞒敷衍了。',
        kind: 'text',
      }),
    ].join('\n');

    const parsed = parseExportFile(sampleJsonl, {
      fileName: '微信示例_moect.jsonl',
    });
    setFileName('微信示例_moect.jsonl');
    setConversations(parsed);
    selectConversation(parsed[0]);
  };

  /**
   * 执行幂等去重入库，并在完成后提示是否立即进入分幕提炼。
   */
  const handleCommitImport = async () => {
    if (!activeConv) return;
    if (!selfAccount) {
      setErrNotice('请先点击选择哪个账号是你本人。');
      return;
    }
    setCommitting(true);
    try {
      const existingMap = engine.getSessionMapping(activeConv.key);
      const targetWho = existingMap?.personId || personId;
      const resolved = resolveConversationMessages(activeConv, selfAccount);
      const added = await engine.importMessages(targetWho, resolved, {
        manualLinks,
        mapping: {
          id: activeConv.key,
          personId: targetWho,
          selfAccount,
        },
      });
      if (targetWho !== engine.currentPersonId) {
        await engine.selectPerson(targetWho);
      }
      const unorgTotal = engine.getUnorganizedMessages(targetWho).length;
      setDoneConfirm({
        added,
        skippedDup: resolved.length - added,
        unorgTotal,
        targetPersonId: targetWho,
      });
    } catch (e) {
      setErrNotice(e instanceof Error ? e.message : '导入保存失败');
    } finally {
      setCommitting(false);
    }
  };

  // 计算当前选中会话的日期跨度、重复条数与分享统计
  const stats = (() => {
    if (!activeConv) return null;
    const mapped = engine.getSessionMapping(activeConv.key);
    const targetWho = mapped?.personId || personId;
    let earliest = '';
    let latest = '';
    let dup = 0;
    const plainMsgs = activeConv.messages.filter((m) => !m.isShare);
    const shareMsgs = activeConv.messages.filter((m) => m.isShare);

    for (const m of activeConv.messages) {
      if (m.time) {
        if (!earliest || m.time < earliest) earliest = m.time;
        if (!latest || m.time > latest) latest = m.time;
      }
      if (engine.getMessage(targetWho, m.id)) dup += 1;
    }

    return {
      targetWho,
      dateRange: earliest
        ? `${formatDateLabel(earliest)} — ${formatDateLabel(latest)}`
        : '日期未知',
      newEstimate: activeConv.messages.length - dup,
      plainMsgs,
      shareMsgs,
    };
  })();

  return (
    <AppScreen>
      <SubPageHeader
        title="导入历史聊天"
        onBack={() => navigation.goBack()}
      />

      <PageScroll>
        <Text style={[typography.sectionTitle, { color: colors.ink }]}>
          批量导入微信 / 抖音 / 小红书记录
        </Text>
        <Text
          style={[
            typography.body,
            { color: colors.inkSecondary, marginTop: spacing.xs },
          ]}
        >
          支持重复或增量导入自动去重；大体积导出文件中的内嵌 Base64 大图会自动剥离减重，完整保留文字、引用回复、合并转发与分享链接。
        </Text>

        {/* 三平台导出方式说明折叠卡 */}
        <SoftCard
          style={{ marginTop: spacing.lg }}
          padded={false}
          onPress={() => setShowGuide((v) => !v)}
        >
          <View style={styles.guideToggleHeader}>
            <View>
              <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                查看三大平台推荐导出方式
              </Text>
              <Text style={[typography.micro, { color: colors.inkMuted }]}>
                微信 Moect · 抖音 ChatLab · 小红书 JSON/TXT
              </Text>
            </View>
            {showGuide ? (
              <ChevronUp size={18} color={colors.inkMuted} />
            ) : (
              <ChevronDown size={18} color={colors.inkMuted} />
            )}
          </View>
          {showGuide ? (
            <View
              style={[styles.guideDetailBox, { borderTopColor: colors.border }]}
            >
              <Text style={[typography.caption, { color: colors.accent }]}>
                1. 微信（推荐 Moect）
              </Text>
              <Text
                style={[
                  typography.caption,
                  { color: colors.inkSecondary, marginBottom: spacing.sm },
                ]}
              >
                电脑登录微信后使用 Moect 导出单人私聊 `.jsonl`（数万条长记录首选）或 `.json`；同时兼容 WeFlow JSON。
              </Text>
              <Text style={[typography.caption, { color: colors.accent }]}>
                2. 抖音（推荐 douyin-chat-export）
              </Text>
              <Text
                style={[
                  typography.caption,
                  { color: colors.inkSecondary, marginBottom: spacing.sm },
                ]}
              >
                导出为 ChatLab v0.0.2 `.jsonl` 或 `.json`；同时兼容 DouyinDataReview 好友私聊 JSON。
              </Text>
              <Text style={[typography.caption, { color: colors.accent }]}>
                3. 小红书
              </Text>
              <Text style={[typography.caption, { color: colors.inkSecondary }]}>
                支持私信导出脚本 JSON 或带 `[YYYY-MM-DD HH:mm:ss] 昵称` 头的 `.txt` 文本。
              </Text>
            </View>
          ) : null}
        </SoftCard>

        <View style={styles.pickBtnGroup}>
          <PillButton
            label={
              loading
                ? '正在解析聊天文件…'
                : fileName
                  ? `重新选择文件（当前：${fileName}）`
                  : '选择导出文件（.jsonl / .json / .txt）'
            }
            size="lg"
            fullWidth
            loading={loading}
            icon={<FileUp size={17} color={colors.onAccent} />}
            onPress={handlePickFile}
          />
          {!activeConv ? (
            <PillButton
              label="载入示例聊天文件体验流程"
              variant="soft"
              size="sm"
              onPress={handleLoadSample}
              style={{ alignSelf: 'center', marginTop: spacing.sm }}
            />
          ) : null}
        </View>

        {/* 解析预览与身份绑定核对区 */}
        {activeConv && stats ? (
          <>
            <SectionHeader title="核对导入会话与身份" />
            <SoftCard padded={false}>
              <Pressable
                disabled={conversations.length < 2}
                onPress={() => setPickingSession(true)}
                style={[
                  styles.infoRow,
                  { borderBottomColor: colors.border, borderBottomWidth: StyleSheet.hairlineWidth },
                ]}
              >
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    {activeConv.name}
                  </Text>
                  <Text style={[typography.caption, { color: colors.inkMuted }]}>
                    {activeConv.platform}
                    {activeConv.sourceFormat ? ` (${activeConv.sourceFormat})` : ''} · 共{' '}
                    {activeConv.messages.length} 条（预计新增 {stats.newEstimate} 条）
                  </Text>
                </View>
                {conversations.length > 1 ? (
                  <Text style={[typography.caption, { color: colors.accent }]}>
                    切换会话
                  </Text>
                ) : null}
              </Pressable>

              <View
                style={[
                  styles.infoRow,
                  { borderBottomColor: colors.border, borderBottomWidth: StyleSheet.hairlineWidth },
                ]}
              >
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    归入档案：{engine.getPerson(stats.targetWho)?.name ?? ''}
                  </Text>
                  <Text style={[typography.caption, { color: colors.inkMuted }]}>
                    时间范围：{stats.dateRange}
                  </Text>
                </View>
              </View>

              <Pressable
                onPress={() => setPickingSelf(true)}
                style={styles.infoRow}
              >
                <UserCheck
                  size={18}
                  color={selfAccount ? colors.sage : colors.accent}
                />
                <View style={styles.flexOne}>
                  <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                    {selfAccount
                      ? `本人账号：${activeConv.accounts[selfAccount] ?? '未在片段发言的本人'}`
                      : '点击选择哪个账号是你本人'}
                  </Text>
                  <Text style={[typography.caption, { color: colors.inkMuted }]}>
                    另一方发言将自动标记为“她”
                  </Text>
                </View>
                <Text style={[typography.caption, { color: colors.accent }]}>
                  更改
                </Text>
              </Pressable>
            </SoftCard>

            {stats.plainMsgs.length > 0 && stats.shareMsgs.length > 0 ? (
              <PillButton
                size="sm"
                variant="outline"
                label={`手动关联分享与留言（已关联 ${Object.keys(manualLinks).length} 条）`}
                icon={<Link2 size={14} color={colors.ink} />}
                onPress={() => setPickingLinkMsg(true)}
                style={{ alignSelf: 'flex-start', marginTop: spacing.md }}
              />
            ) : null}

            <SectionHeader title="原话预览（前 4 条）" />
            <SoftCard padded={false}>
              {activeConv.messages.slice(0, 4).map((m, idx) => (
                <View
                  key={m.id}
                  style={[
                    styles.previewRow,
                    idx < Math.min(activeConv.messages.length, 4) - 1 && {
                      borderBottomWidth: StyleSheet.hairlineWidth,
                      borderBottomColor: colors.border,
                    },
                  ]}
                >
                  <Text
                    numberOfLines={2}
                    style={[typography.body, { color: colors.ink }]}
                  >
                    {m.text}
                  </Text>
                  <Text
                    style={[
                      typography.micro,
                      { color: colors.inkMuted, marginTop: 3 },
                    ]}
                  >
                    {activeConv.accounts[m.rawAccount]} ·{' '}
                    {formatDateTimeLabel(m.time)}
                  </Text>
                </View>
              ))}
            </SoftCard>

            {activeConv.skipped > 0 ? (
              <Text
                style={[
                  typography.micro,
                  { color: colors.inkMuted, marginTop: spacing.sm },
                ]}
              >
                已自动过滤 {activeConv.skipped} 条纯系统通知或空白记录。
              </Text>
            ) : null}

            <PillButton
              label={committing ? '正在幂等去重入库…' : '确认导入这批聊天记录'}
              size="lg"
              fullWidth
              loading={committing}
              disabled={!selfAccount}
              icon={<CheckCircle2 size={17} color={colors.onAccent} />}
              onPress={handleCommitImport}
              style={{ marginTop: spacing.xl }}
            />
          </>
        ) : null}
      </PageScroll>

      {/* 多会话选择抽屉 */}
      <ActionSheetModal
        visible={pickingSession}
        title="选择要导入的双人私聊"
        options={conversations.map((c) => ({
          key: c.chatId,
          label: c.name,
          subtitle: `${c.platform} · ${c.messages.length} 条消息`,
        }))}
        onClose={() => setPickingSession(false)}
        onSelect={(chatId) => {
          setPickingSession(false);
          const found = conversations.find((x) => x.chatId === chatId);
          if (found) selectConversation(found);
        }}
      />

      {/* 本人身份选择抽屉 */}
      <ActionSheetModal
        visible={pickingSelf}
        title="哪个账号是你本人？"
        options={
          activeConv
            ? [
                ...Object.entries(activeConv.accounts).map(([acc, name]) => ({
                  key: acc,
                  label: `${name}（${acc}）`,
                })),
                ...(Object.keys(activeConv.accounts).length === 1
                  ? [{ key: '@absent', label: '我没有在这段对话里发言' }]
                  : []),
              ]
            : []
        }
        onClose={() => setPickingSelf(false)}
        onSelect={(acc) => {
          setPickingSelf(false);
          setSelfAccount(acc);
        }}
      />

      {/* 手动关联留言与分享卡片 */}
      <ActionSheetModal
        visible={pickingLinkMsg}
        title="第 1 步：选择一条评论留言"
        options={(stats?.plainMsgs ?? []).slice(0, 40).map((m) => ({
          key: m.id,
          label: m.text,
          subtitle: formatDateTimeLabel(m.time),
        }))}
        onClose={() => setPickingLinkMsg(false)}
        onSelect={(msgId) => {
          setPickingLinkMsg(false);
          setPendingLinkSourceId(msgId);
        }}
      />

      <ActionSheetModal
        visible={pendingLinkSourceId !== null}
        title="第 2 步：这句话回应哪个分享？"
        options={(stats?.shareMsgs ?? []).slice(0, 40).map((s) => ({
          key: s.id,
          label: s.title || s.text,
          subtitle: formatDateTimeLabel(s.time),
        }))}
        onClose={() => setPendingLinkSourceId(null)}
        onSelect={(shareId) => {
          if (pendingLinkSourceId) {
            setManualLinks((prev) => ({ ...prev, [pendingLinkSourceId]: shareId }));
          }
          setPendingLinkSourceId(null);
        }}
      />

      {/* 导入完成引导分幕整理弹窗 */}
      <ConfirmModal
        visible={doneConfirm !== null}
        title={`成功导入 ${doneConfirm?.added ?? 0} 条新原话`}
        detail={`已自动跳过 ${doneConfirm?.skippedDup ?? 0} 条重复记录。当前共有 ${doneConfirm?.unorgTotal ?? 0} 条未整理原话，是否立即按 90 分钟对话幕提炼到她的手帐？`}
        confirmLabel="去分幕整理"
        cancelLabel="稍后再说"
        onCancel={() => {
          setDoneConfirm(null);
          navigation.goBack();
        }}
        onConfirm={() => {
          const targetId = doneConfirm?.targetPersonId ?? personId;
          setDoneConfirm(null);
          navigation.replace('OrganizeConsole', { personId: targetId });
        }}
      />

      <NoticeModal
        visible={errNotice !== null}
        title="导入未完成"
        detail={errNotice ?? ''}
        onClose={() => setErrNotice(null)}
      />
    </AppScreen>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  guideToggleHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.lg,
    paddingVertical: 14,
  },
  guideDetailBox: {
    paddingHorizontal: spacing.lg,
    paddingVertical: spacing.md,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  pickBtnGroup: {
    marginTop: spacing.lg,
  },
  infoRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.lg,
    paddingVertical: 13,
  },
  previewRow: {
    paddingHorizontal: spacing.lg,
    paddingVertical: 11,
  },
});
