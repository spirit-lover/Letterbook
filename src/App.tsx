import React from 'react';
import { StatusBar } from 'expo-status-bar';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { AppNavigator } from '@/navigation/AppNavigator';
import { useAppTheme } from '@/theme/tokens';

/**
 * 根据当前日/夜主题自动切换系统状态栏文字与图标前景色。
 */
function ThemedStatusBar() {
  const { isDark } = useAppTheme();
  return <StatusBar style={isDark ? 'light' : 'dark'} />;
}

/**
 * 《记得 · Letterbook》React Native 根应用组件。
 */
export default function App() {
  return (
    <SafeAreaProvider>
      <ThemedStatusBar />
      <AppNavigator />
    </SafeAreaProvider>
  );
}
