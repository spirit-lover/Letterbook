import React from 'react';
import {
  ActivityIndicator,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  ScrollView,
  StyleProp,
  StyleSheet,
  Text,
  TextInput,
  View,
  ViewStyle,
} from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { LinearGradient } from 'expo-linear-gradient';
import {
  Check,
  ChevronRight,
  Heart,
  MessageCircle,
  Pencil,
  Plus,
  ShieldAlert,
} from 'lucide-react-native';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';

/**
 * 页面级安全区与柔和背景容器，支持在大屏 Web 端自动居中约束阅读宽度以保持手帐精致感。
 */
export function AppScreen({
  children,
  edges = ['top', 'left', 'right'],
  style,
}: {
  children: React.ReactNode;
  edges?: Array<'top' | 'bottom' | 'left' | 'right'>;
  style?: StyleProp<ViewStyle>;
}) {
  const { colors } = useAppTheme();
  return (
    <SafeAreaView
      edges={edges}
      style={[styles.screenRoot, { backgroundColor: colors.background }, style]}
    >
      <KeyboardAvoidingView
        style={styles.flexOne}
        behavior={Platform.OS === 'ios' ? 'padding' : undefined}
      >
        <View style={styles.maxWidthShell}>{children}</View>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

/**
 * 风格 C 标志性的云朵大圆角卡片（20pt 圆角 + 玫瑰暖调微阴影 + 细腻边框）。
 */
export function SoftCard({
  children,
  style,
  padded = true,
  onPress,
  accessibilityLabel,
}: {
  children: React.ReactNode;
  style?: StyleProp<ViewStyle>;
  padded?: boolean;
  onPress?: () => void;
  accessibilityLabel?: string;
}) {
  const { colors, softShadow } = useAppTheme();
  const cardStyle: StyleProp<ViewStyle> = [
    styles.softCard,
    {
      backgroundColor: colors.surface,
      borderColor: colors.border,
      padding: padded ? spacing.lg : 0,
    },
    softShadow,
    style,
  ];

  if (!onPress) {
    return <View style={cardStyle}>{children}</View>;
  }

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={accessibilityLabel}
      onPress={onPress}
      style={({ pressed }) => [cardStyle, pressed ? styles.pressedCard : null]}
    >
      {children}
    </Pressable>
  );
}

/**
 * 手帐首页置顶的「核心守护备忘」暖杏柔粉渐变心语卡片（对齐风格 C 参考图顶部 Hero 卡片）。
 */
export function HeroMottoCard({
  motto,
  onEdit,
}: {
  motto: string;
  onEdit: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const isEmpty = motto.trim().length === 0;

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel="编辑核心守护备忘"
      onPress={onEdit}
      style={({ pressed }) => [
        styles.heroWrap,
        softShadow,
        pressed ? styles.pressedCard : null,
      ]}
    >
      <LinearGradient
        colors={[colors.heroGradient[0], colors.heroGradient[1]]}
        start={{ x: 0, y: 0 }}
        end={{ x: 1, y: 1 }}
        style={[styles.heroGradientBox, { borderColor: colors.border }]}
      >
        <View style={styles.heroContentRow}>
          <View style={styles.flexOne}>
            <Text
              style={[
                isEmpty ? typography.body : typography.cardTitle,
                { color: isEmpty ? colors.inkMuted : colors.ink },
              ]}
            >
              {isEmpty
                ? '写一句给自己的核心相处提醒或守护初心…'
                : motto.trim()}
            </Text>
          </View>
          <View
            style={[
              styles.heroEditBadge,
              { backgroundColor: colors.surface },
            ]}
          >
            <Pencil size={15} color={colors.accent} strokeWidth={2} />
          </View>
        </View>
      </LinearGradient>
    </Pressable>
  );
}

/**
 * 活文档章节标题栏，支持副标计数与右侧轻量「＋ 添加」胶囊热区（保证 >= 44pt 触控高度）。
 */
export function SectionHeader({
  title,
  badge,
  actionLabel = '添加',
  onAction,
}: {
  title: string;
  badge?: string;
  actionLabel?: string;
  onAction?: () => void;
}) {
  const { colors } = useAppTheme();
  return (
    <View style={styles.sectionHeaderRow}>
      <View style={styles.sectionTitleGroup}>
        <Text style={[typography.sectionTitle, { color: colors.ink }]}>
          {title}
        </Text>
        {badge ? (
          <View
            style={[
              styles.countBadge,
              { backgroundColor: colors.accentSoft },
            ]}
          >
            <Text style={[typography.micro, { color: colors.accent }]}>
              {badge}
            </Text>
          </View>
        ) : null}
      </View>
      {onAction ? (
        <Pressable
          accessibilityRole="button"
          accessibilityLabel={`${title}${actionLabel}`}
          hitSlop={8}
          onPress={onAction}
          style={({ pressed }) => [
            styles.sectionAddBtn,
            { backgroundColor: colors.surfaceSoft },
            pressed ? styles.pressedOpacity : null,
          ]}
        >
          <Plus size={14} color={colors.accent} strokeWidth={2.2} />
          <Text style={[typography.caption, { color: colors.accent }]}>
            {actionLabel}
          </Text>
        </Pressable>
      ) : null}
    </View>
  );
}

/**
 * 圆润胶囊按钮组件，覆盖主动作（primary）、柔和次动作（soft）、幽灵（ghost）与危险警示（danger）。
 */
export function PillButton({
  label,
  onPress,
  variant = 'primary',
  size = 'md',
  loading = false,
  disabled = false,
  icon,
  fullWidth = false,
  style,
}: {
  label: string;
  onPress?: () => void;
  variant?: 'primary' | 'soft' | 'outline' | 'danger' | 'sage';
  size?: 'sm' | 'md' | 'lg';
  loading?: boolean;
  disabled?: boolean;
  icon?: React.ReactNode;
  fullWidth?: boolean;
  style?: StyleProp<ViewStyle>;
}) {
  const { colors } = useAppTheme();
  const isOff = disabled || loading || !onPress;

  const palette = (() => {
    switch (variant) {
      case 'primary':
        return {
          bg: colors.accent,
          fg: colors.onAccent,
          border: colors.accent,
        };
      case 'soft':
        return {
          bg: colors.accentSoft,
          fg: colors.accent,
          border: 'transparent',
        };
      case 'sage':
        return {
          bg: colors.sageSoft,
          fg: colors.sage,
          border: 'transparent',
        };
      case 'danger':
        return {
          bg: colors.dangerSoft,
          fg: colors.danger,
          border: 'transparent',
        };
      case 'outline':
        return {
          bg: colors.surface,
          fg: colors.ink,
          border: colors.border,
        };
    }
  })();

  const height = size === 'sm' ? 36 : size === 'lg' ? 50 : 44;
  const padH = size === 'sm' ? 14 : size === 'lg' ? 22 : 18;

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled: isOff, busy: loading }}
      accessibilityLabel={label}
      disabled={isOff}
      hitSlop={size === 'sm' ? 6 : 0}
      onPress={onPress}
      style={({ pressed }) => [
        styles.pillBtn,
        {
          minHeight: height,
          paddingHorizontal: padH,
          backgroundColor: palette.bg,
          borderColor: palette.border,
          width: fullWidth ? '100%' : undefined,
          opacity: isOff ? 0.52 : pressed ? 0.84 : 1,
        },
        style,
      ]}
    >
      {loading ? (
        <ActivityIndicator size="small" color={palette.fg} />
      ) : (
        icon
      )}
      <Text
        numberOfLines={1}
        style={[
          size === 'sm' ? typography.caption : typography.bodyMedium,
          { color: palette.fg, fontWeight: '600' },
        ]}
      >
        {label}
      </Text>
    </Pressable>
  );
}

/**
 * 风格 C「温柔红线 · 绝对雷点」高辨识度玫瑰色守护横幅卡片（带盾牌心形矢量标识）。
 */
export function TabooBannerCard({
  items,
  onPressItem,
}: {
  items: ReadonlyArray<{ id: string; slot: string; summary: string }>;
  onPressItem: (id: string) => void;
}) {
  const { colors, softShadow } = useAppTheme();
  if (items.length === 0) return null;

  return (
    <View style={styles.tabooStack}>
      {items.map((item) => (
        <Pressable
          key={item.id}
          accessibilityRole="button"
          accessibilityLabel={`守护红线 ${item.slot}：${item.summary}`}
          onPress={() => onPressItem(item.id)}
          style={({ pressed }) => [
            styles.tabooCard,
            { backgroundColor: colors.tabooBg },
            softShadow,
            pressed ? styles.pressedCard : null,
          ]}
        >
          <View style={styles.tabooIconWrap}>
            <ShieldAlert size={19} color={colors.tabooText} strokeWidth={2} />
          </View>
          <View style={styles.flexOne}>
            <Text style={[typography.bodyMedium, { color: colors.tabooText }]}>
              {item.slot && item.slot !== '手记'
                ? `温柔红线 · ${item.slot}：${item.summary}`
                : `温柔红线 · ${item.summary}`}
            </Text>
          </View>
          <ChevronRight
            size={16}
            color={colors.tabooText}
            style={{ opacity: 0.8 }}
          />
        </Pressable>
      ))}
    </View>
  );
}

/**
 * 还原《女朋友.md》双栏结构化对照表（支持柔和胶囊化左栏与多行完整自适应右栏）。
 */
export function TwoColumnProfileTable({
  items,
  onPressItem,
  tone = 'default',
}: {
  items: ReadonlyArray<{
    id: string;
    slot: string;
    summary: string;
    sourceCount?: number;
  }>;
  onPressItem: (id: string) => void;
  tone?: 'default' | 'dislike';
}) {
  const { colors } = useAppTheme();
  if (items.length === 0) return null;

  return (
    <SoftCard padded={false}>
      {items.map((item, idx) => {
        const isLast = idx === items.length - 1;
        return (
          <Pressable
            key={item.id}
            accessibilityRole="button"
            accessibilityLabel={`${item.slot}：${item.summary}`}
            onPress={() => onPressItem(item.id)}
            style={({ pressed }) => [
              styles.tableRow,
              !isLast && {
                borderBottomWidth: StyleSheet.hairlineWidth,
                borderBottomColor: colors.border,
              },
              pressed && { backgroundColor: colors.surfaceSoft },
            ]}
          >
            <View
              style={[
                styles.tableSlotCell,
                { borderRightColor: colors.border },
              ]}
            >
              <View
                style={[
                  styles.slotPill,
                  {
                    backgroundColor:
                      tone === 'dislike' ? colors.dangerSoft : colors.surfaceSoft,
                  },
                ]}
              >
                <Text
                  style={[
                    typography.caption,
                    {
                      color:
                        tone === 'dislike' ? colors.danger : colors.accent,
                      fontWeight: '600',
                    },
                  ]}
                >
                  {item.slot || '记录'}
                </Text>
              </View>
            </View>
            <View style={styles.tableValueCell}>
              <Text style={[typography.body, { color: colors.ink }]}>
                {item.summary}
              </Text>
            </View>
            <ChevronRight size={15} color={colors.inkMuted} />
          </Pressable>
        );
      })}
    </SoftCard>
  );
}

/**
 * 风格 C 特色可勾选心愿/待改进卡片行：左侧独立鼠尾草绿圆圈打勾热区，右侧附带「来自微信聊天 >」原话溯源胶囊。
 */
export function ChecklistCardRow({
  summary,
  done,
  sourceLabel,
  onToggle,
  onPressDetail,
}: {
  summary: string;
  done: boolean;
  sourceLabel?: string;
  onToggle: () => void;
  onPressDetail: () => void;
}) {
  const { colors, softShadow } = useAppTheme();

  return (
    <View
      style={[
        styles.wishCard,
        {
          backgroundColor: colors.surface,
          borderColor: colors.border,
        },
        softShadow,
      ]}
    >
      <Pressable
        accessibilityRole="checkbox"
        accessibilityState={{ checked: done }}
        accessibilityLabel={done ? `标记未完成：${summary}` : `标记已完成：${summary}`}
        hitSlop={8}
        onPress={onToggle}
        style={styles.wishCheckHitArea}
      >
        <View
          style={[
            styles.wishCircle,
            done
              ? { backgroundColor: colors.sage, borderColor: colors.sage }
              : { backgroundColor: 'transparent', borderColor: colors.border },
          ]}
        >
          {done ? <Check size={14} color="#FFFFFF" strokeWidth={2.6} /> : null}
        </View>
      </Pressable>

      <Pressable
        accessibilityRole="button"
        accessibilityLabel={`查看详情：${summary}`}
        onPress={onPressDetail}
        style={({ pressed }) => [
          styles.wishContentArea,
          pressed ? styles.pressedOpacity : null,
        ]}
      >
        <Text
          style={[
            typography.bodyMedium,
            {
              color: done ? colors.inkMuted : colors.ink,
              textDecorationLine: done ? 'line-through' : 'none',
            },
            styles.flexOne,
          ]}
        >
          {summary}
        </Text>
        {sourceLabel ? (
          <View style={[styles.sourceChip, { backgroundColor: colors.chipBg }]}>
            <MessageCircle size={11} color={colors.inkSecondary} />
            <Text style={[typography.micro, { color: colors.inkSecondary }]}>
              {sourceLabel}
            </Text>
            <ChevronRight size={11} color={colors.inkMuted} />
          </View>
        ) : (
          <ChevronRight size={15} color={colors.inkMuted} />
        )}
      </Pressable>
    </View>
  );
}

/**
 * 柔和圆角输入框，统一处理占位色、多行自适应、密码遮罩与边框聚焦风格。
 */
export function SoftTextField({
  value,
  onChangeText,
  placeholder,
  multiline = false,
  minLines = 1,
  secureTextEntry = false,
  autoFocus = false,
  style,
}: {
  value: string;
  onChangeText: (text: string) => void;
  placeholder?: string;
  multiline?: boolean;
  minLines?: number;
  secureTextEntry?: boolean;
  autoFocus?: boolean;
  style?: StyleProp<ViewStyle>;
}) {
  const { colors } = useAppTheme();
  return (
    <View
      style={[
        styles.inputBox,
        {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          minHeight: multiline ? Math.max(48, minLines * 26 + 20) : 48,
        },
        style,
      ]}
    >
      <TextInput
        value={value}
        onChangeText={onChangeText}
        placeholder={placeholder}
        placeholderTextColor={colors.inkMuted}
        multiline={multiline}
        secureTextEntry={secureTextEntry}
        autoFocus={autoFocus}
        autoCapitalize="none"
        autoCorrect={!secureTextEntry}
        textAlignVertical={multiline ? 'top' : 'center'}
        style={[
          typography.body,
          {
            color: colors.ink,
            minHeight: multiline ? minLines * 24 : 24,
            paddingVertical: Platform.OS === 'web' ? 6 : 2,
          },
          Platform.OS === 'web' ? ({ outlineStyle: 'none' } as never) : null,
        ]}
      />
    </View>
  );
}

/**
 * 温柔空状态引导卡，避免空白页面让用户不知所措。
 */
export function EmptyStateCard({
  title,
  description,
  actionLabel,
  onAction,
}: {
  title: string;
  description: string;
  actionLabel?: string;
  onAction?: () => void;
}) {
  const { colors } = useAppTheme();
  return (
    <SoftCard style={styles.emptyCard}>
      <View
        style={[
          styles.emptyIconCircle,
          { backgroundColor: colors.accentSoft },
        ]}
      >
        <Heart size={24} color={colors.accent} strokeWidth={2} />
      </View>
      <Text
        style={[
          typography.sectionTitle,
          { color: colors.ink, textAlign: 'center', marginTop: spacing.md },
        ]}
      >
        {title}
      </Text>
      <Text
        style={[
          typography.body,
          {
            color: colors.inkSecondary,
            textAlign: 'center',
            marginTop: spacing.sm,
          },
        ]}
      >
        {description}
      </Text>
      {actionLabel && onAction ? (
        <PillButton
          label={actionLabel}
          onPress={onAction}
          style={{ marginTop: spacing.xl }}
        />
      ) : null}
    </SoftCard>
  );
}

/**
 * 标准可滚动内容包裹容器，底部自动预留足够内边距以防被悬浮胶囊底栏遮挡。
 */
export function PageScroll({
  children,
  bottomInset = 110,
}: {
  children: React.ReactNode;
  bottomInset?: number;
}) {
  return (
    <ScrollView
      keyboardShouldPersistTaps="handled"
      keyboardDismissMode="on-drag"
      showsVerticalScrollIndicator={false}
      contentContainerStyle={[
        styles.scrollContent,
        { paddingBottom: bottomInset },
      ]}
    >
      {children}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  screenRoot: {
    flex: 1,
  },
  flexOne: {
    flex: 1,
  },
  maxWidthShell: {
    flex: 1,
    width: '100%',
    maxWidth: 680,
    alignSelf: 'center',
  },
  scrollContent: {
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.sm,
  },
  softCard: {
    borderRadius: radii.lg,
    borderWidth: 1,
    overflow: 'hidden',
  },
  pressedCard: {
    opacity: 0.9,
  },
  pressedOpacity: {
    opacity: 0.72,
  },
  heroWrap: {
    borderRadius: radii.lg,
    marginTop: spacing.sm,
    marginBottom: spacing.xs,
  },
  heroGradientBox: {
    borderRadius: radii.lg,
    borderWidth: 1,
    paddingHorizontal: spacing.lg,
    paddingVertical: spacing.lg,
  },
  heroContentRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
  },
  heroEditBadge: {
    width: 34,
    height: 34,
    borderRadius: radii.pill,
    alignItems: 'center',
    justifyContent: 'center',
  },
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: spacing.xl,
    marginBottom: spacing.sm,
  },
  sectionTitleGroup: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    flexShrink: 1,
  },
  countBadge: {
    paddingHorizontal: 8,
    paddingVertical: 2,
    borderRadius: radii.pill,
  },
  sectionAddBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    minHeight: 34,
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  pillBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    borderRadius: radii.pill,
    borderWidth: 1,
  },
  tabooStack: {
    gap: spacing.sm,
  },
  tabooCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    borderRadius: radii.lg,
    paddingHorizontal: spacing.lg,
    paddingVertical: 14,
  },
  tabooIconWrap: {
    width: 30,
    height: 30,
    borderRadius: radii.pill,
    backgroundColor: 'rgba(255, 255, 255, 0.18)',
    alignItems: 'center',
    justifyContent: 'center',
  },
  tableRow: {
    flexDirection: 'row',
    alignItems: 'center',
    minHeight: 48,
    paddingRight: spacing.md,
  },
  tableSlotCell: {
    width: 108,
    paddingHorizontal: spacing.md,
    paddingVertical: 11,
    borderRightWidth: StyleSheet.hairlineWidth,
    justifyContent: 'center',
    alignItems: 'flex-start',
  },
  slotPill: {
    paddingHorizontal: 9,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  tableValueCell: {
    flex: 1,
    paddingHorizontal: spacing.md,
    paddingVertical: 11,
  },
  wishCard: {
    flexDirection: 'row',
    alignItems: 'center',
    borderRadius: radii.lg,
    borderWidth: 1,
    minHeight: 54,
    paddingRight: spacing.md,
    marginBottom: spacing.sm,
  },
  wishCheckHitArea: {
    minWidth: 48,
    minHeight: 48,
    alignItems: 'center',
    justifyContent: 'center',
    paddingLeft: spacing.sm,
  },
  wishCircle: {
    width: 24,
    height: 24,
    borderRadius: 12,
    borderWidth: 1.8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  wishContentArea: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingVertical: 12,
  },
  sourceChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 9,
    paddingVertical: 4,
    borderRadius: radii.pill,
  },
  inputBox: {
    borderRadius: radii.md,
    borderWidth: 1,
    paddingHorizontal: 14,
    paddingVertical: 10,
    justifyContent: 'center',
  },
  emptyCard: {
    alignItems: 'center',
    paddingVertical: spacing.xxxl,
    paddingHorizontal: spacing.xl,
    marginTop: spacing.lg,
  },
  emptyIconCircle: {
    width: 56,
    height: 56,
    borderRadius: 28,
    alignItems: 'center',
    justifyContent: 'center',
  },
});
