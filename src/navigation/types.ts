import { ProfileSectionKey } from '@/domain/types';

/**
 * 底部三大核心工作台页签路由参数表。
 */
export type MainTabParamList = {
  NotebookTab: undefined;
  SourcesTab: undefined;
  ReplyTab: undefined;
};

/**
 * 全局原生导航栈强类型路由参数定义（严禁无类型裸跳路由）。
 */
export type RootStackParamList = {
  MainTabs: undefined;
  MemoryDetail: {
    personId: string;
    memoryId: string;
  };
  EditMemory: {
    personId: string;
    memoryId?: string;
    initialSection?: ProfileSectionKey;
  };
  PendingReview: {
    personId: string;
  };
  MessageThread: {
    personId: string;
    anchorMessageId: string;
  };
  ImportWizard: {
    personId: string;
  };
  CaptureNote: {
    personId: string;
    initialMode?: 'screenshot' | 'direct';
    initialSection?: ProfileSectionKey;
  };
  OrganizeConsole: {
    personId: string;
    importIds?: string[];
    singleMessageId?: string;
  };
  ReplyStandalone: {
    personId: string;
    sourceMessageId?: string;
  };
  ContextPicker: {
    personId: string;
    sourceMessageId?: string;
  };
  LoveReport: {
    personId: string;
  };
  SettingsCenter: undefined;
};
