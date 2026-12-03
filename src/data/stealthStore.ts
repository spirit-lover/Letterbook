import { create } from 'zustand';
import {
  createDefaultSecretBackend,
  SecretStoreBackend,
} from './storageBackend';

const PASSCODE_SLOT = 'stealth.assistant.passcode';

/**
 * 回复模块默认初始解锁口令（解锁后可在设置页随时修改为自定义暗语）。
 */
export const DEFAULT_STEALTH_PASSCODE = '520';

interface StealthStoreState {
  /** 回复模块当前是否已解锁可见；仅驻留内存，重启或刷新应用后默认自动恢复隐藏 */
  assistantUnlocked: boolean;
  /** 已加载的专属解锁口令 */
  passcode: string;
  /** 从本机安全存储读取自定义解锁口令 */
  loadPasscode: (backend?: SecretStoreBackend) => Promise<string>;
  /** 校验用户输入的口令，匹配则解锁展示回复模块 */
  verifyAndUnlock: (
    candidate: string,
    backend?: SecretStoreBackend,
  ) => Promise<boolean>;
  /** 立即重新隐藏回复模块及所有关联入口 */
  lockAssistant: () => void;
  /** 更新并持久化自定义解锁口令 */
  updatePasscode: (
    nextPasscode: string,
    backend?: SecretStoreBackend,
  ) => Promise<void>;
}

/**
 * 回复模块隐蔽访问状态仓库：
 * 默认彻底隐藏底栏「回复」页签、原话「帮我回」入口及设置页中的回复模型/人设配置，
 * 必须通过隐蔽连击手势 + 口令校验后方可展示，并支持一键重新隐藏。
 */
export const useStealthStore = create<StealthStoreState>((set, get) => ({
  assistantUnlocked: false,
  passcode: DEFAULT_STEALTH_PASSCODE,

  loadPasscode: async (customBackend) => {
    const backend = customBackend ?? createDefaultSecretBackend();
    const saved = await backend.getSecret(PASSCODE_SLOT);
    const effective = saved && saved.trim() ? saved.trim() : DEFAULT_STEALTH_PASSCODE;
    set({ passcode: effective });
    return effective;
  },

  verifyAndUnlock: async (candidate, customBackend) => {
    const cleanInput = candidate.trim();
    if (!cleanInput) return false;
    const expected = await get().loadPasscode(customBackend);
    if (cleanInput === expected) {
      set({ assistantUnlocked: true });
      return true;
    }
    return false;
  },

  lockAssistant: () => {
    set({ assistantUnlocked: false });
  },

  updatePasscode: async (nextPasscode, customBackend) => {
    const clean = nextPasscode.trim();
    if (!clean) {
      throw new Error('解锁口令不能为空。');
    }
    const backend = customBackend ?? createDefaultSecretBackend();
    await backend.setSecret(PASSCODE_SLOT, clean);
    set({ passcode: clean });
  },
}));
