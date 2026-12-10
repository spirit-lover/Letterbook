import { useEffect, useMemo, useState } from 'react';
import {
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import {
  Calendar,
  ChevronLeft,
  ChevronRight,
  X,
} from 'lucide-react-native';
import {
  composeDateSummary,
  DateSelectionMode,
  formatIsoCalendarDate,
  formatMonthDayLabel,
  getDaysInMonth,
  getZodiacSign,
  parseSelectableDate,
  splitDateAndNote,
} from '@/domain/dateSelection';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import { PillButton } from './Primitives';

export {
  composeDateSummary,
  formatIsoCalendarDate,
  formatMonthDayLabel,
  getDaysInMonth,
  getZodiacSign,
  parseSelectableDate,
  splitDateAndNote,
};
export type { DateSelectionMode };

const WEEKDAY_LABELS = ['日', '一', '二', '三', '四', '五', '六'] as const;

/**
 * 跨平台手帐风日历选择抽屉（兼容 iOS / Android / Web，不依赖原生系统日期控件）。
 * 支持完整年月日（YYYY-MM-DD）与每年固定月日（M月D日）两种选择模式及年份快速跳转。
 */
export function DatePickerModal({
  visible,
  title = '选择日期',
  value,
  allowMonthDayToggle = false,
  defaultMode = 'full',
  clearable = true,
  onSelect,
  onClear,
  onClose,
}: {
  visible: boolean;
  title?: string;
  value: string;
  allowMonthDayToggle?: boolean;
  defaultMode?: DateSelectionMode;
  clearable?: boolean;
  onSelect: (formattedDate: string, parts: { year: number; month: number; day: number; mode: DateSelectionMode }) => void;
  onClear?: () => void;
  onClose: () => void;
}) {
  const { colors, softShadow } = useAppTheme();
  const today = useMemo(() => new Date(), []);
  const todayYear = today.getFullYear();
  const todayMonth = today.getMonth() + 1;
  const todayDay = today.getDate();

  const [mode, setMode] = useState<DateSelectionMode>(defaultMode);
  const [viewYear, setViewYear] = useState(todayYear);
  const [viewMonth, setViewMonth] = useState(todayMonth);
  const [selectedYear, setSelectedYear] = useState(todayYear);
  const [selectedMonth, setSelectedMonth] = useState(todayMonth);
  const [selectedDay, setSelectedDay] = useState(todayDay);
  const [pickingYear, setPickingYear] = useState(false);

  // 每次弹窗打开时同步外部当前值，确保默认高亮正确日期。
  useEffect(() => {
    if (!visible) return;
    const parsed = parseSelectableDate(value);
    const nextMode = parsed.matched ? parsed.mode : defaultMode;
    setMode(allowMonthDayToggle ? nextMode : defaultMode);
    setViewYear(parsed.year);
    setViewMonth(parsed.month);
    setSelectedYear(parsed.year);
    setSelectedMonth(parsed.month);
    setSelectedDay(parsed.day);
    setPickingYear(false);
  }, [visible, value, defaultMode, allowMonthDayToggle]);

  // 提供 1960 年至未来 5 年的快速年份列表，便于选择生日与纪念日。
  const yearOptions = useMemo(() => {
    const startYear = 1960;
    const endYear = todayYear + 5;
    const list: number[] = [];
    for (let y = endYear; y >= startYear; y -= 1) {
      list.push(y);
    }
    return list;
  }, [todayYear]);

  const calendarCells = useMemo(() => {
    const effectiveYear = mode === 'month-day' ? 2024 : viewYear;
    const firstWeekday = new Date(effectiveYear, viewMonth - 1, 1).getDay();
    const totalDays = getDaysInMonth(effectiveYear, viewMonth);
    const cells: Array<number | null> = [];
    for (let i = 0; i < firstWeekday; i += 1) {
      cells.push(null);
    }
    for (let d = 1; d <= totalDays; d += 1) {
      cells.push(d);
    }
    while (cells.length % 7 !== 0) {
      cells.push(null);
    }
    return cells;
  }, [mode, viewYear, viewMonth]);

  const handlePrevMonth = () => {
    if (viewMonth === 1) {
      setViewMonth(12);
      if (mode === 'full') setViewYear((y) => Math.max(1960, y - 1));
    } else {
      setViewMonth((m) => m - 1);
    }
  };

  const handleNextMonth = () => {
    if (viewMonth === 12) {
      setViewMonth(1);
      if (mode === 'full') setViewYear((y) => Math.min(todayYear + 5, y + 1));
    } else {
      setViewMonth((m) => m + 1);
    }
  };

  const handleJumpToday = () => {
    setViewYear(todayYear);
    setViewMonth(todayMonth);
    setSelectedYear(todayYear);
    setSelectedMonth(todayMonth);
    setSelectedDay(todayDay);
    setPickingYear(false);
  };

  const handlePickDay = (day: number) => {
    setSelectedYear(viewYear);
    setSelectedMonth(viewMonth);
    setSelectedDay(day);
  };

  const handleConfirm = () => {
    const effectiveYear = mode === 'month-day' ? 2024 : selectedYear;
    const maxDay = getDaysInMonth(effectiveYear, selectedMonth);
    const safeDay = Math.min(selectedDay, maxDay);
    const formatted =
      mode === 'month-day'
        ? formatMonthDayLabel(selectedMonth, safeDay)
        : formatIsoCalendarDate(selectedYear, selectedMonth, safeDay);
    onSelect(formatted, {
      year: selectedYear,
      month: selectedMonth,
      day: safeDay,
      mode,
    });
  };

  const previewLabel =
    mode === 'month-day'
      ? formatMonthDayLabel(selectedMonth, selectedDay)
      : formatIsoCalendarDate(selectedYear, selectedMonth, selectedDay);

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

          <View style={styles.headerRow}>
            <Text style={[typography.cardTitle, { color: colors.ink }]}>
              {title}
            </Text>
            <Text style={[typography.caption, { color: colors.accent, fontWeight: '600' }]}>
              {previewLabel}
            </Text>
          </View>

          {allowMonthDayToggle ? (
            <View
              style={[
                styles.modeBar,
                { backgroundColor: colors.surfaceSoft, borderColor: colors.border },
              ]}
            >
              <Pressable
                onPress={() => {
                  setMode('full');
                  setPickingYear(false);
                }}
                style={[
                  styles.modeTab,
                  mode === 'full' && { backgroundColor: colors.surface },
                ]}
              >
                <Text
                  style={[
                    typography.caption,
                    {
                      color: mode === 'full' ? colors.accent : colors.inkSecondary,
                      fontWeight: '600',
                    },
                  ]}
                >
                  完整年月日
                </Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  setMode('month-day');
                  setPickingYear(false);
                }}
                style={[
                  styles.modeTab,
                  mode === 'month-day' && { backgroundColor: colors.surface },
                ]}
              >
                <Text
                  style={[
                    typography.caption,
                    {
                      color:
                        mode === 'month-day' ? colors.accent : colors.inkSecondary,
                      fontWeight: '600',
                    },
                  ]}
                >
                  仅选月日（每年）
                </Text>
              </Pressable>
            </View>
          ) : null}

          {/* 年月导航栏 */}
          <View style={styles.monthNavRow}>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="上个月"
              hitSlop={8}
              onPress={handlePrevMonth}
              style={[styles.navArrowBtn, { backgroundColor: colors.surfaceSoft }]}
            >
              <ChevronLeft size={18} color={colors.ink} />
            </Pressable>

            <Pressable
              disabled={mode === 'month-day'}
              onPress={() => setPickingYear((v) => !v)}
              style={[
                styles.monthTitleBtn,
                pickingYear && { backgroundColor: colors.accentSoft },
              ]}
            >
              <Text style={[typography.bodyMedium, { color: colors.ink }]}>
                {mode === 'month-day'
                  ? `${viewMonth}月`
                  : `${viewYear}年 ${viewMonth}月`}
              </Text>
              {mode === 'full' ? (
                <Text style={[typography.micro, { color: colors.accent }]}>
                  {pickingYear ? '返回日历' : '切换年份'}
                </Text>
              ) : null}
            </Pressable>

            <Pressable
              accessibilityRole="button"
              accessibilityLabel="下个月"
              hitSlop={8}
              onPress={handleNextMonth}
              style={[styles.navArrowBtn, { backgroundColor: colors.surfaceSoft }]}
            >
              <ChevronRight size={18} color={colors.ink} />
            </Pressable>
          </View>

          {pickingYear && mode === 'full' ? (
            <ScrollView style={styles.yearGridScroll}>
              <View style={styles.yearGrid}>
                {yearOptions.map((y) => {
                  const active = y === viewYear;
                  return (
                    <Pressable
                      key={y}
                      onPress={() => {
                        setViewYear(y);
                        setSelectedYear(y);
                        setPickingYear(false);
                      }}
                      style={[
                        styles.yearCell,
                        {
                          backgroundColor: active
                            ? colors.accent
                            : colors.surfaceSoft,
                        },
                      ]}
                    >
                      <Text
                        style={[
                          typography.caption,
                          {
                            color: active ? colors.onAccent : colors.ink,
                            fontWeight: active ? '700' : '500',
                          },
                        ]}
                      >
                        {y}
                      </Text>
                    </Pressable>
                  );
                })}
              </View>
            </ScrollView>
          ) : (
            <View>
              {/* 星期标题行 */}
              <View style={styles.weekHeaderRow}>
                {WEEKDAY_LABELS.map((w) => (
                  <Text
                    key={w}
                    style={[
                      typography.micro,
                      styles.weekLabel,
                      { color: colors.inkMuted },
                    ]}
                  >
                    {w}
                  </Text>
                ))}
              </View>

              {/* 日期网格 */}
              <View style={styles.dayGrid}>
                {calendarCells.map((day, idx) => {
                  if (day === null) {
                    return <View key={`empty-${idx}`} style={styles.dayCellWrap} />;
                  }
                  const isSelected =
                    (mode === 'month-day' || selectedYear === viewYear) &&
                    selectedMonth === viewMonth &&
                    selectedDay === day;
                  const isToday =
                    mode === 'full' &&
                    viewYear === todayYear &&
                    viewMonth === todayMonth &&
                    day === todayDay;

                  return (
                    <View key={`day-${viewYear}-${viewMonth}-${day}`} style={styles.dayCellWrap}>
                      <Pressable
                        accessibilityRole="button"
                        accessibilityLabel={`${viewMonth}月${day}日`}
                        onPress={() => handlePickDay(day)}
                        style={[
                          styles.dayCircle,
                          isToday &&
                            !isSelected && {
                              backgroundColor: colors.accentSoft,
                              borderWidth: 1,
                              borderColor: colors.accent,
                            },
                          isSelected && {
                            backgroundColor: colors.accent,
                          },
                        ]}
                      >
                        <Text
                          style={[
                            typography.caption,
                            {
                              color: isSelected
                                ? colors.onAccent
                                : isToday
                                  ? colors.accent
                                  : colors.ink,
                              fontWeight: isSelected || isToday ? '700' : '500',
                            },
                          ]}
                        >
                          {day}
                        </Text>
                      </Pressable>
                    </View>
                  );
                })}
              </View>
            </View>
          )}

          {/* 快捷动作栏 */}
          <View style={styles.quickRow}>
            <Pressable hitSlop={8} onPress={handleJumpToday}>
              <Text style={[typography.caption, { color: colors.accent }]}>
                回到今天
              </Text>
            </Pressable>
            {clearable && value && onClear ? (
              <Pressable
                hitSlop={8}
                onPress={() => {
                  onClear();
                  onClose();
                }}
              >
                <Text style={[typography.caption, { color: colors.danger }]}>
                  清除已选日期
                </Text>
              </Pressable>
            ) : null}
          </View>

          <View style={styles.footerBtns}>
            <PillButton
              label="取消"
              variant="outline"
              onPress={onClose}
              style={styles.flexOne}
            />
            <PillButton
              label="确定"
              onPress={handleConfirm}
              style={styles.flexOne}
            />
          </View>
        </Pressable>
      </Pressable>
    </Modal>
  );
}

/**
 * 表单内通用的只读日期选择控件（点击弹出 `DatePickerModal` 选择，禁止手动输入日期）。
 */
export function DatePickerField({
  value,
  placeholder = '点击选择日期',
  modalTitle = '选择日期',
  allowMonthDayToggle = false,
  defaultMode = 'full',
  clearable = true,
  onChange,
}: {
  value: string;
  placeholder?: string;
  modalTitle?: string;
  allowMonthDayToggle?: boolean;
  defaultMode?: DateSelectionMode;
  clearable?: boolean;
  onChange: (nextDate: string, parts?: { year: number; month: number; day: number; mode: DateSelectionMode }) => void;
}) {
  const { colors } = useAppTheme();
  const [open, setOpen] = useState(false);

  return (
    <>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={value ? `已选日期 ${value}，点击更改` : placeholder}
        onPress={() => setOpen(true)}
        style={({ pressed }) => [
          styles.fieldBox,
          {
            backgroundColor: colors.surface,
            borderColor: colors.border,
          },
          pressed && { opacity: 0.85 },
        ]}
      >
        <Calendar size={17} color={colors.accent} />
        <Text
          numberOfLines={1}
          style={[
            typography.body,
            styles.flexOne,
            { color: value ? colors.ink : colors.inkMuted },
          ]}
        >
          {value || placeholder}
        </Text>
        {clearable && value ? (
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="清除日期"
            hitSlop={10}
            onPress={(e) => {
              e.stopPropagation();
              onChange('');
            }}
            style={[styles.clearIconBtn, { backgroundColor: colors.surfaceSoft }]}
          >
            <X size={13} color={colors.inkSecondary} />
          </Pressable>
        ) : null}
        <Text style={[typography.caption, { color: colors.accent }]}>
          {value ? '更改' : '选择'}
        </Text>
      </Pressable>

      <DatePickerModal
        visible={open}
        title={modalTitle}
        value={value}
        allowMonthDayToggle={allowMonthDayToggle}
        defaultMode={defaultMode}
        clearable={clearable}
        onSelect={(formatted, parts) => {
          setOpen(false);
          onChange(formatted, parts);
        }}
        onClear={() => onChange('')}
        onClose={() => setOpen(false)}
      />
    </>
  );
}

const styles = StyleSheet.create({
  flexOne: {
    flex: 1,
  },
  fieldBox: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    minHeight: 48,
    paddingHorizontal: spacing.md,
    borderRadius: radii.md,
    borderWidth: 1,
  },
  clearIconBtn: {
    width: 24,
    height: 24,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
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
  },
  sheetHandle: {
    width: 40,
    height: 4,
    borderRadius: 2,
    alignSelf: 'center',
    marginBottom: spacing.md,
  },
  headerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginBottom: spacing.md,
  },
  modeBar: {
    flexDirection: 'row',
    borderRadius: radii.pill,
    borderWidth: 1,
    padding: 3,
    marginBottom: spacing.md,
  },
  modeTab: {
    flex: 1,
    minHeight: 34,
    borderRadius: radii.pill,
    alignItems: 'center',
    justifyContent: 'center',
  },
  monthNavRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginBottom: spacing.md,
  },
  navArrowBtn: {
    width: 36,
    height: 36,
    borderRadius: 18,
    alignItems: 'center',
    justifyContent: 'center',
  },
  monthTitleBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingHorizontal: spacing.md,
    paddingVertical: 6,
    borderRadius: radii.pill,
  },
  weekHeaderRow: {
    flexDirection: 'row',
    marginBottom: spacing.xs,
  },
  weekLabel: {
    width: '14.2857%',
    textAlign: 'center',
  },
  dayGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
  },
  dayCellWrap: {
    width: '14.2857%',
    alignItems: 'center',
    justifyContent: 'center',
    paddingVertical: 3,
  },
  dayCircle: {
    width: 36,
    height: 36,
    borderRadius: 18,
    alignItems: 'center',
    justifyContent: 'center',
  },
  yearGridScroll: {
    maxHeight: 240,
  },
  yearGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
    paddingVertical: spacing.xs,
  },
  yearCell: {
    width: '22.5%',
    minHeight: 38,
    borderRadius: radii.sm,
    alignItems: 'center',
    justifyContent: 'center',
  },
  quickRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: spacing.md,
    marginBottom: spacing.lg,
  },
  footerBtns: {
    flexDirection: 'row',
    gap: spacing.md,
  },
});
