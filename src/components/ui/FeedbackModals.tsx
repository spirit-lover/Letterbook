import React, { useEffect, useState } from 'react';
import {
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import { PillButton, SoftTextField } from './Primitives';

/**
 * 统一的高可读遮罩二次确认弹窗，用于清理数据、调用外部模型识图/提炼等关键操作。
 */
export function ConfirmModal({
  visible,
  title,
  detail,
  confirmLabel = '确定',
  cancelLabel = '取消',
  destructive = false,
  onConfirm,
  onCancel,
}: {
  visible: boolean;
  title: string;
  detail: string;
  confirmLabel?: string;
  cancelLabel?: string;
  destructive?: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  return (
    <Modal
      visible={visible}
      transparent
      animationType="fade"
      onRequestClose={onCancel}
    >
      <View style={[styles.backdrop, { backgroundColor: colors.scrim }]}>
        <View
          style={[
            styles.dialogCard,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <Text style={[typography.sectionTitle, { color: colors.ink }]}>
            {title}
          </Text>
          {detail ? (
            <Text
              style={[
                typography.body,
                { color: colors.inkSecondary, marginTop: spacing.sm },
              ]}
            >
              {detail}
            </Text>
          ) : null}
          <View style={styles.dialogActions}>
            <PillButton
              label={cancelLabel}
              variant="outline"
              onPress={onCancel}
              style={styles.flexOne}
            />
            <PillButton
              label={confirmLabel}
              variant={destructive ? 'danger' : 'primary'}
              onPress={onConfirm}
              style={styles.flexOne}
            />
          </View>
        </View>
      </View>
    </Modal>
  );
}

/**
 * 单提示信息弹窗（替代生硬的系统原生 Alert，保持在 Web 与 iOS 上视觉一致）。
 */
export function NoticeModal({
  visible,
  title,
  detail,
  onClose,
}: {
  visible: boolean;
  title: string;
  detail?: string;
  onClose: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  return (
    <Modal
      visible={visible}
      transparent
      animationType="fade"
      onRequestClose={onClose}
    >
      <View style={[styles.backdrop, { backgroundColor: colors.scrim }]}>
        <View
          style={[
            styles.dialogCard,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <Text style={[typography.sectionTitle, { color: colors.ink }]}>
            {title}
          </Text>
          {detail ? (
            <Text
              style={[
                typography.body,
                { color: colors.inkSecondary, marginTop: spacing.sm },
              ]}
            >
              {detail}
            </Text>
          ) : null}
          <View style={styles.dialogActions}>
            <PillButton label="知道了" onPress={onClose} fullWidth />
          </View>
        </View>
      </View>
    </Modal>
  );
}

/**
 * 文本编辑输入弹窗，用于新建/改名人物、编辑守护心语或输入回复微调指令。
 */
export function PromptModal({
  visible,
  title,
  placeholder,
  initialValue = '',
  allowEmpty = false,
  multiline = false,
  confirmLabel = '保存',
  onSubmit,
  onCancel,
}: {
  visible: boolean;
  title: string;
  placeholder?: string;
  initialValue?: string;
  allowEmpty?: boolean;
  multiline?: boolean;
  confirmLabel?: string;
  onSubmit: (value: string) => void;
  onCancel: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const [text, setText] = useState(initialValue);

  // 每次弹窗重新打开时同步外部最新默认值，防止残留上一次取消前的草稿。
  useEffect(() => {
    if (visible) setText(initialValue);
  }, [visible, initialValue]);

  const canSave = allowEmpty || text.trim().length > 0;

  return (
    <Modal
      visible={visible}
      transparent
      animationType="fade"
      onRequestClose={onCancel}
    >
      <View style={[styles.backdrop, { backgroundColor: colors.scrim }]}>
        <View
          style={[
            styles.dialogCard,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <Text
            style={[
              typography.sectionTitle,
              { color: colors.ink, marginBottom: spacing.md },
            ]}
          >
            {title}
          </Text>
          <SoftTextField
            value={text}
            onChangeText={setText}
            placeholder={placeholder}
            multiline={multiline}
            minLines={multiline ? 3 : 1}
            autoFocus
          />
          <View style={styles.dialogActions}>
            <PillButton
              label="取消"
              variant="outline"
              onPress={onCancel}
              style={styles.flexOne}
            />
            <PillButton
              label={confirmLabel}
              disabled={!canSave}
              onPress={() => onSubmit(text.trim())}
              style={styles.flexOne}
            />
          </View>
        </View>
      </View>
    </Modal>
  );
}

export interface ActionOption {
  readonly key: string;
  readonly label: string;
  readonly subtitle?: string;
  readonly destructive?: boolean;
}

/**
 * 底部圆角动作选择抽屉（用于切换人物档案、选择板块、选择模型目录或校对气泡操作）。
 */
export function ActionSheetModal({
  visible,
  title,
  options,
  onSelect,
  onClose,
}: {
  visible: boolean;
  title: string;
  options: ReadonlyArray<ActionOption>;
  onSelect: (key: string) => void;
  onClose: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  return (
    <Modal
      visible={visible}
      transparent
      animationType="slide"
      onRequestClose={onClose}
    >
      <Pressable
        style={[styles.sheetBackdrop, { backgroundColor: colors.scrim }]}
        onPress={onClose}
      >
        <Pressable
          onPress={(e) => e.stopPropagation()}
          style={[
            styles.sheetContainer,
            { backgroundColor: colors.surface, borderColor: colors.border },
            softShadow,
          ]}
        >
          <View style={[styles.sheetHandle, { backgroundColor: colors.border }]} />
          <Text
            style={[
              typography.cardTitle,
              {
                color: colors.inkSecondary,
                textAlign: 'center',
                marginBottom: spacing.md,
              },
            ]}
          >
            {title}
          </Text>
          <ScrollView style={styles.sheetScroll}>
            {options.map((opt, idx) => (
              <Pressable
                key={opt.key}
                accessibilityRole="button"
                accessibilityLabel={opt.label}
                onPress={() => onSelect(opt.key)}
                style={({ pressed }) => [
                  styles.sheetOptionRow,
                  idx < options.length - 1 && {
                    borderBottomWidth: StyleSheet.hairlineWidth,
                    borderBottomColor: colors.border,
                  },
                  pressed && { backgroundColor: colors.surfaceSoft },
                ]}
              >
                <Text
                  style={[
                    typography.bodyMedium,
                    { color: opt.destructive ? colors.danger : colors.ink },
                  ]}
                >
                  {opt.label}
                </Text>
                {opt.subtitle ? (
                  <Text
                    style={[
                      typography.caption,
                      { color: colors.inkMuted, marginTop: 2 },
                    ]}
                  >
                    {opt.subtitle}
                  </Text>
                ) : null}
              </Pressable>
            ))}
          </ScrollView>
          <PillButton
            label="取消"
            variant="soft"
            onPress={onClose}
            fullWidth
            style={{ marginTop: spacing.md }}
          />
        </Pressable>
      </Pressable>
    </Modal>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  backdrop: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.xl,
  },
  dialogCard: {
    width: '100%',
    maxWidth: 400,
    borderRadius: radii.xl,
    borderWidth: 1,
    padding: spacing.xl,
  },
  dialogActions: {
    flexDirection: 'row',
    gap: spacing.md,
    marginTop: spacing.xl,
  },
  sheetBackdrop: {
    flex: 1,
    justifyContent: 'flex-end',
  },
  sheetContainer: {
    width: '100%',
    maxWidth: 680,
    alignSelf: 'center',
    borderTopLeftRadius: radii.xl,
    borderTopRightRadius: radii.xl,
    borderWidth: 1,
    paddingHorizontal: spacing.xl,
    paddingTop: spacing.md,
    paddingBottom: spacing.xxl,
    maxHeight: '78%',
  },
  sheetHandle: {
    width: 40,
    height: 4,
    borderRadius: 2,
    alignSelf: 'center',
    marginBottom: spacing.md,
  },
  sheetScroll: {
    maxHeight: 380,
  },
  sheetOptionRow: {
    minHeight: 50,
    justifyContent: 'center',
    paddingVertical: 12,
    paddingHorizontal: spacing.sm,
    borderRadius: radii.sm,
  },
});
