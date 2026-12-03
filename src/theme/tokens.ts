import { Platform, useColorScheme } from 'react-native';
import { create } from 'zustand';

/**
 * 主题外观偏好模式：`system` 跟随操作系统，`light` 强制暖杏日间，`dark` 强制可可夜读。
 */
export type ThemePreference = 'system' | 'light' | 'dark';

/**
 * 风格 C（Soft Romantic Space · 柔和温暖情侣私密空间风）语义化色板定义。
 * 所有业务组件仅消费语义 Token，严禁在页面中硬编码十六进制颜色。
 */
export interface ThemeColors {
  readonly isDark: boolean;
  readonly background: string;
  readonly surface: string;
  readonly surfaceSoft: string;
  readonly surfaceElevated: string;
  readonly heroGradient: readonly [string, string];
  readonly accent: string;
  readonly accentSoft: string;
  readonly onAccent: string;
  readonly ink: string;
  readonly inkSecondary: string;
  readonly inkMuted: string;
  readonly sage: string;
  readonly sageSoft: string;
  readonly tabooBg: string;
  readonly tabooSoft: string;
  readonly tabooText: string;
  readonly danger: string;
  readonly dangerSoft: string;
  readonly border: string;
  readonly chipBg: string;
  readonly tabBarBg: string;
  readonly scrim: string;
  readonly bubbleHer: string;
  readonly bubbleMe: string;
  readonly bubbleMeText: string;
}

/**
 * 浅色模式色板：奶油柔粉氛围底 + 云朵纯白大圆角卡片 + 豆沙玫瑰粉主色 + 鼠尾草绿完成态。
 */
export const lightColors: ThemeColors = {
  isDark: false,
  background: '#FFF8F6',
  surface: '#FFFFFF',
  surfaceSoft: '#FDF1EE',
  surfaceElevated: '#FFFFFF',
  heroGradient: ['#FDEBE5', '#FFF6F2'],
  accent: '#CF677B',
  accentSoft: '#FBE6EA',
  onAccent: '#FFFFFF',
  ink: '#352829',
  inkSecondary: '#6E5C5E',
  inkMuted: '#9E8B8E',
  sage: '#7FA88E',
  sageSoft: '#EAF4EE',
  tabooBg: '#C86274',
  tabooSoft: '#FCECEF',
  tabooText: '#FFFFFF',
  danger: '#D1495E',
  dangerSoft: '#FDE8EC',
  border: '#F2E2DF',
  chipBg: '#F5ECEA',
  tabBarBg: 'rgba(255, 251, 250, 0.94)',
  scrim: 'rgba(42, 28, 30, 0.48)',
  bubbleHer: '#FFFFFF',
  bubbleMe: '#CF677B',
  bubbleMeText: '#FFFFFF',
};

/**
 * 深色模式色板：温暖可可夜读底 + 柔粉微光点缀，确保正文对比度 >= 7:1、副文本 >= 4.5:1。
 */
export const darkColors: ThemeColors = {
  isDark: true,
  background: '#1C1618',
  surface: '#271F22',
  surfaceSoft: '#33282C',
  surfaceElevated: '#30262A',
  heroGradient: ['#3A262D', '#291F23'],
  accent: '#E6879A',
  accentSoft: '#422931',
  onAccent: '#231417',
  ink: '#F8EFF1',
  inkSecondary: '#CCB9BC',
  inkMuted: '#968286',
  sage: '#8EC0A0',
  sageSoft: '#23362B',
  tabooBg: '#994353',
  tabooSoft: '#3D2228',
  tabooText: '#FFF5F7',
  danger: '#F27487',
  dangerSoft: '#422229',
  border: '#3C3034',
  chipBg: '#362B2F',
  tabBarBg: 'rgba(39, 31, 34, 0.95)',
  scrim: 'rgba(10, 6, 8, 0.65)',
  bubbleHer: '#2B2226',
  bubbleMe: '#B85468',
  bubbleMeText: '#FFF8F9',
};

/**
 * 统一的 4/8pt 间距阶梯，保持组件内部、卡片间距与页面留白节奏一致。
 */
export const spacing = {
  xs: 4,
  sm: 8,
  md: 12,
  lg: 16,
  xl: 20,
  xxl: 24,
  xxxl: 32,
} as const;

/**
 * 风格 C 圆润亲密感圆角规范（云朵卡片 20pt，胶囊按钮与悬浮底栏 999pt）。
 */
export const radii = {
  sm: 10,
  md: 14,
  lg: 20,
  xl: 26,
  pill: 999,
} as const;

/**
 * 响应式字阶与舒适中文阅读行高规范。
 */
export const typography = {
  heroTitle: { fontSize: 26, lineHeight: 34, fontWeight: '700' as const },
  sectionTitle: { fontSize: 19, lineHeight: 26, fontWeight: '700' as const },
  cardTitle: { fontSize: 16, lineHeight: 23, fontWeight: '600' as const },
  body: { fontSize: 15.5, lineHeight: 23, fontWeight: '400' as const },
  bodyMedium: { fontSize: 15.5, lineHeight: 22, fontWeight: '500' as const },
  caption: { fontSize: 13, lineHeight: 18, fontWeight: '500' as const },
  micro: { fontSize: 12, lineHeight: 16, fontWeight: '500' as const },
} as const;

/**
 * 生成跨平台柔和弥散阴影（避免生硬黑影，使用玫瑰可可暖调微阴影）。
 */
export function createSoftShadow(isDark: boolean) {
  if (Platform.OS === 'web') {
    return {
      boxShadow: isDark
        ? '0 6px 20px rgba(0, 0, 0, 0.28)'
        : '0 6px 22px rgba(175, 110, 120, 0.08)',
    };
  }
  return {
    shadowColor: isDark ? '#000000' : '#A86470',
    shadowOffset: { width: 0, height: 4 },
    shadowOpacity: isDark ? 0.28 : 0.07,
    shadowRadius: 14,
    elevation: 2,
  };
}

interface ThemeStoreState {
  preference: ThemePreference;
  /** 更新用户手动选择的主题外观模式 */
  setPreference: (pref: ThemePreference) => void;
}

/**
 * 全局轻量主题偏好状态，支持在设置页即时切换日间/夜间/跟随系统。
 */
export const useThemeStore = create<ThemeStoreState>((set) => ({
  preference: 'system',
  setPreference: (preference) => set({ preference }),
}));

/**
 * 解析当前生效的风格 C 语义化色板与阴影样式。
 */
export function useAppTheme() {
  const systemScheme = useColorScheme();
  const preference = useThemeStore((s) => s.preference);
  const isDark =
    preference === 'dark' || (preference === 'system' && systemScheme === 'dark');
  const colors = isDark ? darkColors : lightColors;
  return {
    colors,
    isDark,
    preference,
    spacing,
    radii,
    typography,
    softShadow: createSoftShadow(isDark),
  };
}
