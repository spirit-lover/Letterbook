import React, { useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import {
  DefaultTheme,
  NavigationContainer,
  useNavigation,
} from '@react-navigation/native';
import {
  createNativeStackNavigator,
  NativeStackNavigationProp,
} from '@react-navigation/native-stack';
import {
  BookHeart,
  Download,
  Heart,
  MessageCircleHeart,
  MessageSquareQuote,
  Pencil,
  Plus,
  Settings,
  Sparkles,
} from 'lucide-react-native';
import {
  AppScreen,
  EmptyStateCard,
  PageScroll,
  PillButton,
} from '@/components/ui/Primitives';
import { NoticeModal, PromptModal } from '@/components/ui/FeedbackModals';
import { seedDemoArchive, useJournalStore } from '@/data/journalStore';
import { useStealthStore } from '@/data/stealthStore';
import {
  ContextPickerScreen,
  ReplyStandaloneScreen,
  ReplyWorkbench,
} from '@/features/assistant/ReplyScreen';
import { CaptureScreen } from '@/features/capture/CaptureScreen';
import { ImportWizardScreen } from '@/features/capture/ImportWizardScreen';
import { OrganizeScreen } from '@/features/capture/OrganizeScreen';
import { LoveReportScreen } from '@/features/notebook/LoveReportScreen';
import {
  EditMemoryScreen,
  MemoryDetailScreen,
  MessageThreadScreen,
} from '@/features/notebook/MemoryDetailScreen';
import { NotebookScreen } from '@/features/notebook/NotebookScreen';
import { PendingReviewScreen } from '@/features/notebook/PendingReviewScreen';
import { SettingsScreen } from '@/features/settings/SettingsScreen';
import { SourcesScreen } from '@/features/sources/SourcesScreen';
import { radii, spacing, typography, useAppTheme } from '@/theme/tokens';
import { RootStackParamList } from './types';

const Stack = createNativeStackNavigator<RootStackParamList>();

type TabIndex = 0 | 1 | 2;

/**
 * 风格 C 主工作台容器（唯一单人专属模式）：
 * 仅围绕唯一一位女主角保存信息，支持修改她的称呼，不提供新增或切换其他人的入口。
 */
function MainWorkspaceScreen() {
  const { colors, softShadow } = useAppTheme();
  const navigation =
    useNavigation<NativeStackNavigationProp<RootStackParamList>>();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const [activeTab, setActiveTab] = useState<TabIndex>(0);
  const [editingName, setEditingName] = useState(false);
  const [showPasscodeModal, setShowPasscodeModal] = useState(false);
  const [passcodeError, setPasscodeError] = useState(false);

  const assistantUnlocked = useStealthStore((s) => s.assistantUnlocked);
  const verifyAndUnlock = useStealthStore((s) => s.verifyAndUnlock);
  const lockAssistant = useStealthStore((s) => s.lockAssistant);
  const loadPasscode = useStealthStore((s) => s.loadPasscode);

  // 记录顶栏装饰小爱心的连续点击时间戳，2.5 秒内连点 5 次触发隐蔽解锁口令弹窗。
  const secretTapsRef = useRef<number[]>([]);

  useEffect(() => {
    loadPasscode();
  }, [loadPasscode]);

  // 若回复模块被重新隐藏且当前停留在回复页签，立即切回手帐首页。
  useEffect(() => {
    if (!assistantUnlocked && activeTab === 2) {
      setActiveTab(0);
    }
  }, [assistantUnlocked, activeTab]);

  /**
   * 隐蔽机关：2.5 秒内连续轻点顶栏小爱心 5 次；未解锁时弹出口令验证，已解锁时直接重新隐藏。
   */
  const handleSecretHeartTap = () => {
    const now = Date.now();
    const recent = [...secretTapsRef.current.filter((t) => now - t <= 2500), now];
    secretTapsRef.current = recent;
    if (recent.length >= 5) {
      secretTapsRef.current = [];
      if (assistantUnlocked) {
        lockAssistant();
        setActiveTab(0);
      } else {
        setShowPasscodeModal(true);
      }
    }
  };

  // 显式读取 revision 以响应档案初始化、改名或清空重置。
  void revision;
  if (!engine) return null;

  const currentId = engine.currentPersonId;
  const currentPerson = currentId ? engine.getPerson(currentId) : undefined;

  if (!currentPerson) {
    return (
      <AppScreen edges={['top', 'bottom', 'left', 'right']}>
        <PageScroll bottomInset={40}>
          <View style={styles.onboardingTopRow}>
            <Text style={[typography.sectionTitle, { color: colors.accent }]}>
              记得 · Letterbook
            </Text>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="打开设置"
              hitSlop={10}
              onPress={() => navigation.navigate('SettingsCenter')}
              style={[
                styles.gearCircle,
                { backgroundColor: colors.surface, borderColor: colors.border },
              ]}
            >
              <Settings size={18} color={colors.inkSecondary} />
            </Pressable>
          </View>

          <EmptyStateCard
            title="开启她的专属恋爱手帐"
            description="本机只保存关于她一个人的喜好、尺码、守护红线、纪念日与心愿，支持导入微信 / 抖音 / 小红书聊天记录自动分幕提炼。"
            actionLabel="＋ 建立她的专属档案"
            onAction={() => setEditingName(true)}
          />

          <PillButton
            label="一键载入「小禾」示例手帐预览风格"
            variant="soft"
            icon={<Sparkles size={15} color={colors.accent} />}
            onPress={() => seedDemoArchive(engine)}
            style={{ alignSelf: 'center', marginTop: spacing.lg }}
          />
        </PageScroll>

        <PromptModal
          visible={editingName}
          title="她的名字或昵称是？"
          placeholder="输入你对她的称呼（如：小禾 / 晚晚）"
          confirmLabel="开启手帐"
          onCancel={() => setEditingName(false)}
          onSubmit={async (name) => {
            setEditingName(false);
            await engine.addPerson(name);
          }}
        />
      </AppScreen>
    );
  }

  return (
    <AppScreen>
      {/* 风格 C 定制顶栏：点击文字修改称呼，旁边小爱心连点 5 下触发隐蔽解锁机关 */}
      <View style={styles.topHeader}>
        <View style={styles.personTitleBtn}>
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="修改她的称呼"
            onPress={() => setEditingName(true)}
            style={({ pressed }) => [
              styles.titleTextHit,
              pressed && { opacity: 0.75 },
            ]}
          >
            <Text
              numberOfLines={1}
              style={[
                typography.heroTitle,
                { color: colors.ink, flexShrink: 1 },
              ]}
            >
              {currentPerson.name}的专属手帐
            </Text>
            <Pencil
              size={14}
              color={colors.inkMuted}
              style={{ marginLeft: 4 }}
            />
          </Pressable>

          <Pressable
            accessibilityLabel="手帐心形徽标"
            hitSlop={10}
            onPress={handleSecretHeartTap}
            style={styles.secretHeartHit}
          >
            <Heart
              size={15}
              color={colors.accent}
              fill={colors.accent}
            />
          </Pressable>
        </View>

        <View style={styles.topRightActions}>
          <PillButton
            size="sm"
            label={activeTab === 1 ? '导入' : '记一条'}
            icon={
              activeTab === 1 ? (
                <Download size={14} color={colors.onAccent} />
              ) : (
                <Plus size={15} color={colors.onAccent} strokeWidth={2.5} />
              )
            }
            onPress={() => {
              if (activeTab === 1) {
                navigation.navigate('ImportWizard', { personId: currentPerson.id });
              } else {
                navigation.navigate('CaptureNote', { personId: currentPerson.id });
              }
            }}
          />

          <Pressable
            accessibilityRole="button"
            accessibilityLabel="设置"
            hitSlop={8}
            onPress={() => navigation.navigate('SettingsCenter')}
            style={[
              styles.gearCircle,
              { backgroundColor: colors.surface, borderColor: colors.border },
            ]}
          >
            <Settings size={18} color={colors.inkSecondary} />
          </Pressable>
        </View>
      </View>

      {/* 主体页签视图（未解锁时不挂载回复模块） */}
      <View style={styles.bodyContent}>
        {activeTab === 0 ? <NotebookScreen personId={currentPerson.id} /> : null}
        {activeTab === 1 ? <SourcesScreen personId={currentPerson.id} /> : null}
        {assistantUnlocked && activeTab === 2 ? (
          <ReplyWorkbench personId={currentPerson.id} />
        ) : null}
      </View>

      {/* 风格 C 悬浮大圆角胶囊底栏：默认仅展示「手帐 / 原话」，解锁后才出现「回复」 */}
      <View pointerEvents="box-none" style={styles.floatingBarOuter}>
        <View
          style={[
            styles.floatingTabPill,
            {
              backgroundColor: colors.tabBarBg,
              borderColor: colors.border,
            },
            softShadow,
          ]}
        >
          {(
            [
              [0, '手帐', BookHeart],
              [1, '原话', MessageSquareQuote],
              ...(assistantUnlocked
                ? ([[2, '回复', MessageCircleHeart]] as const)
                : []),
            ] as ReadonlyArray<readonly [TabIndex, string, typeof BookHeart]>
          ).map(([idx, label, IconComp]) => {
            const active = activeTab === idx;
            return (
              <Pressable
                key={label}
                accessibilityRole="tab"
                accessibilityState={{ selected: active }}
                accessibilityLabel={label}
                onPress={() => setActiveTab(idx)}
                style={styles.tabItemBtn}
              >
                <View
                  style={[
                    styles.tabIconBadge,
                    active && { backgroundColor: colors.accentSoft },
                  ]}
                >
                  <IconComp
                    size={20}
                    color={active ? colors.accent : colors.inkMuted}
                    strokeWidth={active ? 2.3 : 1.9}
                  />
                </View>
                <Text
                  style={[
                    typography.micro,
                    {
                      color: active ? colors.accent : colors.inkMuted,
                      fontWeight: active ? '700' : '500',
                    },
                  ]}
                >
                  {label}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <PromptModal
        visible={editingName}
        title="修改她的称呼"
        placeholder="输入你对她的称呼（如：小禾）"
        initialValue={currentPerson.name}
        onCancel={() => setEditingName(false)}
        onSubmit={async (val) => {
          setEditingName(false);
          await engine.updatePerson(currentPerson.id, { name: val });
        }}
      />

      {/* 低调口令验证弹窗（文案刻意不出现任何敏感词） */}
      <PromptModal
        visible={showPasscodeModal}
        title="验证手帐口令"
        placeholder="请输入口令"
        confirmLabel="验证"
        onCancel={() => setShowPasscodeModal(false)}
        onSubmit={async (val) => {
          setShowPasscodeModal(false);
          const ok = await verifyAndUnlock(val);
          if (ok) {
            setActiveTab(2);
          } else {
            setPasscodeError(true);
          }
        }}
      />

      <NoticeModal
        visible={passcodeError}
        title="口令未匹配"
        detail="未执行任何更改。"
        onClose={() => setPasscodeError(false)}
      />
    </AppScreen>
  );
}

/**
 * 根导航容器，负责启动加载本机存储、注入自适应主题并挂载完整强类型路由栈。
 */
export function AppNavigator() {
  const { colors, isDark } = useAppTheme();
  const boot = useJournalStore((s) => s.boot);
  const loading = useJournalStore((s) => s.loading);
  const error = useJournalStore((s) => s.error);

  React.useEffect(() => {
    boot();
  }, [boot]);

  if (loading) {
    return (
      <View
        style={[
          styles.bootScreen,
          { backgroundColor: colors.background },
        ]}
      >
        <ActivityIndicator size="large" color={colors.accent} />
      </View>
    );
  }

  if (error) {
    return (
      <View
        style={[
          styles.bootScreen,
          { backgroundColor: colors.background, padding: spacing.xl },
        ]}
      >
        <Text style={[typography.sectionTitle, { color: colors.ink }]}>
          手帐存储打开失败
        </Text>
        <Text
          style={[
            typography.body,
            { color: colors.inkSecondary, marginVertical: spacing.md },
          ]}
        >
          {error}
        </Text>
        <PillButton label="轻点重试" onPress={boot} />
      </View>
    );
  }

  const navTheme = {
    ...DefaultTheme,
    dark: isDark,
    colors: {
      ...DefaultTheme.colors,
      primary: colors.accent,
      background: colors.background,
      card: colors.surface,
      text: colors.ink,
      border: colors.border,
      notification: colors.accent,
    },
  };

  return (
    <NavigationContainer theme={navTheme}>
      <Stack.Navigator screenOptions={{ headerShown: false }}>
        <Stack.Screen name="MainTabs" component={MainWorkspaceScreen} />
        <Stack.Screen name="MemoryDetail" component={MemoryDetailScreen} />
        <Stack.Screen name="EditMemory" component={EditMemoryScreen} />
        <Stack.Screen name="PendingReview" component={PendingReviewScreen} />
        <Stack.Screen name="MessageThread" component={MessageThreadScreen} />
        <Stack.Screen name="ImportWizard" component={ImportWizardScreen} />
        <Stack.Screen name="CaptureNote" component={CaptureScreen} />
        <Stack.Screen name="OrganizeConsole" component={OrganizeScreen} />
        <Stack.Screen
          name="ReplyStandalone"
          component={ReplyStandaloneScreen}
        />
        <Stack.Screen name="ContextPicker" component={ContextPickerScreen} />
        <Stack.Screen name="LoveReport" component={LoveReportScreen} />
        <Stack.Screen name="SettingsCenter" component={SettingsScreen} />
      </Stack.Navigator>
    </NavigationContainer>
  );
}

const styles = StyleSheet.create({
  bootScreen: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  onboardingTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: spacing.md,
    marginBottom: spacing.lg,
  },
  topHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.lg,
    paddingTop: spacing.xs,
    paddingBottom: spacing.sm,
    gap: spacing.sm,
  },
  personTitleBtn: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 2,
    minHeight: 44,
  },
  titleTextHit: {
    flexDirection: 'row',
    alignItems: 'center',
    flexShrink: 1,
    minHeight: 44,
  },
  secretHeartHit: {
    width: 34,
    height: 34,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 6,
  },
  topRightActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  gearCircle: {
    width: 38,
    height: 38,
    borderRadius: 19,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  bodyContent: {
    flex: 1,
  },
  floatingBarOuter: {
    position: 'absolute',
    left: spacing.lg,
    right: spacing.lg,
    bottom: spacing.lg,
    alignItems: 'center',
  },
  floatingTabPill: {
    flexDirection: 'row',
    width: '100%',
    maxWidth: 420,
    borderRadius: radii.pill,
    borderWidth: 1,
    paddingVertical: 6,
    paddingHorizontal: spacing.md,
  },
  tabItemBtn: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    minHeight: 48,
    gap: 2,
  },
  tabIconBadge: {
    paddingHorizontal: 14,
    paddingVertical: 3,
    borderRadius: radii.pill,
  },
});
