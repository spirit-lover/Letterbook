export const Platform = {
  OS: 'ios',
  select: <T>(obj: Record<string, T>) => obj.ios ?? obj.default,
};
export const useColorScheme = () => 'light';
export const StyleSheet = {
  create: <T>(styles: T) => styles,
  hairlineWidth: 0.5,
};
export const Linking = {
  openURL: async () => true,
};
