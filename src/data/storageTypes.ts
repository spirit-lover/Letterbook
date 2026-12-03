/**
 * 单条持久化记录三元组，与 SQLite 复合主键 `(scope, kind, id)` 一一对应。
 */
export interface PersistedRecord {
  readonly scope: string;
  readonly kind: string;
  readonly id: string;
  readonly data: unknown;
}

/**
 * 跨平台存储后端契约：iOS 真机走 SQLite，本地 Web 走 localStorage，单元测试走纯内存实例。
 */
export interface StorageBackend {
  /** 启动时一次性加载全部已持久化的业务记录 */
  loadAll(): Promise<PersistedRecord[]>;
  /** 在单一原子事务中批量写入/更新记录并删除指定记录；`replaceAll` 为真时先清空全库 */
  commitBatch(params: {
    upserts: ReadonlyArray<PersistedRecord>;
    deletes?: ReadonlyArray<{ scope: string; kind: string; id: string }>;
    replaceAll?: boolean;
  }): Promise<void>;
  /** 关闭底层数据库连接（仅测试或销毁时调用） */
  close?(): Promise<void>;
}

/**
 * 跨平台机密凭据存储契约：iOS 真机走系统 Keychain，本地 Web 走 localStorage。
 */
export interface SecretStoreBackend {
  getSecret(slotKey: string): Promise<string | null>;
  setSecret(slotKey: string, value: string): Promise<void>;
}

/**
 * 创建纯内存存储后端，用于高速单元测试与隔离验证。
 */
export function createMemoryStorageBackend(
  initial: ReadonlyArray<PersistedRecord> = [],
): StorageBackend {
  const table = new Map<string, PersistedRecord>();
  const keyOf = (s: string, k: string, id: string) => `${s}\u0000${k}\u0000${id}`;
  for (const r of initial) {
    table.set(keyOf(r.scope, r.kind, r.id), r);
  }

  return {
    async loadAll() {
      return Array.from(table.values());
    },
    async commitBatch({ upserts, deletes = [], replaceAll = false }) {
      if (replaceAll) table.clear();
      for (const u of upserts) {
        table.set(keyOf(u.scope, u.kind, u.id), u);
      }
      for (const d of deletes) {
        table.delete(keyOf(d.scope, d.kind, d.id));
      }
    },
  };
}

/**
 * 创建纯内存机密凭据存储后端，用于单元测试隔离验证。
 */
export function createMemorySecretBackend(): SecretStoreBackend {
  const map = new Map<string, string>();
  return {
    async getSecret(slotKey) {
      return map.get(slotKey) ?? null;
    },
    async setSecret(slotKey, value) {
      if (!value) {
        map.delete(slotKey);
      } else {
        map.set(slotKey, value);
      }
    },
  };
}
