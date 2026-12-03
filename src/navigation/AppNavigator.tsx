import React, { useState } from 'react';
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
  ChevronDown,
  Download,
  Heart,
  MessageCircleHeart,
  MessageSquareQuote,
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
import { ActionSheetModal, PromptModal } from '@/components/ui/FeedbackModals';
import { seedDemoArchive, useJournalStore } from '@/data/journalStore';
import {
  ContextPickerScreen,
  ReplyStandaloneScreen,
  ReplyWorkbench,
} from '@/features/assistant/ReplyScreen';
import { CaptureScreen } from '@/features/capture/CaptureScreen';
import { ImportWizardScreen } from '@/features/capture/ImportWizardScreen';
import { OrganizeScreen } from '@/features/capture/OrganizeScreen';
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
 * 风格 C 主工作台容器：
 * 顶部呈现「小禾的专属手帐 ▾」+ 爱心星芒微徽标 + 豆沙玫瑰粉「＋ 记一条」胶囊按钮；
 * 底部呈现悬浮大圆角胶囊导航栏（手帐 / 原话 / 回复）。
 */
function MainWorkspaceScreen() {
  const { colors, softShadow } = useAppTheme();
  const navigation =
    useNavigation<NativeStackNavigationProp<RootStackParamList>>();
  const engine = useJournalStore((s) => s.engine);
  const revision = useJournalStore((s) => s.revision);

  const [activeTab, setActiveTab] = useState<TabIndex>(0);
  const [showPersonSheet, setShowPersonSheet] = useState(false);
  const [personPrompt, setPersonPrompt] = useState<'create' | 'rename' | null>(
    null,
  );

  // 显式读取 revision 以响应人物新增、删除或切换。
  void revision;
  if (!engine) return null;

  const people = engine.getPeople();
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
            title="开启你的第一份专属恋爱手帐"
            description="本机加密保存关于她的喜好、尺码、守护红线、纪念日与心愿，支持导入微信 / 抖音 / 小红书聊天记录自动分幕提炼。"
            actionLabel="＋ 新建她的人物档案"
            onAction={() => setPersonPrompt('create')}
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
          visible={personPrompt === 'create'}
          title="为谁建立专属手帐？"
          placeholder="输入她的名字或亲密昵称（如：小禾 / 楠宝）"
          confirmLabel="建立手帐"
          onCancel={() => setPersonPrompt(null)}
          onSubmit={async (name) => {
            setPersonPrompt(null);
            await engine.addPerson(name);
          }}
        />
      </AppScreen>
    );
  }

  return (
    <AppScreen>
      {/* 风格 C 定制顶栏：小禾的专属手帐 ▾ + 爱心星芒 + 玫瑰胶囊「+ 记一条」 + 设置 */}
      <View style={styles.topHeader}>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="切换或管理人物手帐"
          onPress={() => setShowPersonSheet(true)}
          style={({ pressed }) => [
            styles.personTitleBtn,
            pressed && { opacity: 0.75 },
          ]}
        >
          <Text
            numberOfLines={1}
            style={[typography.heroTitle, { color: colors.ink, flexShrink: 1 }]}
          >
            {currentPerson.name}的专属手帐
          </Text>
          <View style={styles.heartSparkleWrap}>
            <Heart
              size={14}
              color={colors.accent}
              fill={colors.accent}
              style={{ marginBottom: 8 }}
            />
            <ChevronDown size={16} color={colors.inkSecondary} />
          </View>
        </Pressable>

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

      {/* 主体三页签视图（保持 ReplyWorkbench 挂载防瞬时状态丢失） */}
      <View style={styles.bodyContent}>
        {activeTab === 0 ? <NotebookScreen personId={currentPerson.id} /> : null}
        {activeTab === 1 ? <SourcesScreen personId={currentPerson.id} /> : null}
        {activeTab === 2 ? <ReplyWorkbench personId={currentPerson.id} /> : null}
      </View>

      {/* 风格 C 悬浮大圆角胶囊底栏 */}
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
              [2, '回复', MessageCircleHeart],
            ] as const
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

      {/* 人物档案切换与管理菜单 */}
      <ActionSheetModal
        visible={showPersonSheet}
        title="人物手帐档案"
        options={[
          ...people.map((p) => ({
            key: `select:${p.id}`,
            label: p.id === currentPerson.id ? `✓ ${p.name}` : p.name,
          })),
          { key: 'rename', label: '修改当前人物称呼' },
          { key: 'create', label: '＋ 新建另一个人物档案' },
        ]}
        onClose={() => setShowPersonSheet(false)}
        onSelect={async (key) => {
          setShowPersonSheet(false);
          if (key === 'create') {
            setPersonPrompt('create');
          } else if (key === 'rename') {
            setPersonPrompt('rename');
          } else if (key.startsWith('select:')) {
            await engine.selectPerson(key.slice(7));
            setActiveTab(0);
          }
        }}
      />

      <PromptModal
        visible={personPrompt !== null}
        title={
          personPrompt === 'rename' ? '修改档案称呼' : '新建人物专属手帐'
        }
        placeholder="输入名字或昵称（如：小禾）"
        initialValue={personPrompt === 'rename' ? currentPerson.name : ''}
        onCancel={() => setPersonPrompt(null)}
        onSubmit={async (val) => {
          const mode = personPrompt;
          setPersonPrompt(null);
          if (mode === 'rename') {
            await engine.updatePerson(currentPerson.id, { name: val });
          } else {
            await engine.addPerson(val);
            setActiveTab(0);
          }
        }}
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
    gap: 4,
    minHeight: 44,
  },
  heartSparkleWrap: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 2,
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
