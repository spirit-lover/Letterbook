import {
  PersistedRecord,
  SecretStoreBackend,
  StorageBackend,
} from './storageTypes';

const WEB_SNAPSHOT_KEY = 'letterbook.rn.journal.v1';
const SECRET_PREFIX = 'letterbook.rn.secret.';

/**
 * 本地网页端（Web）存储后端：使用 `window.localStorage` 持久化真实手帐数据，不依赖任何原生模块或云端中转。
 */
export async function createDefaultStorageBackend(): Promise<StorageBackend> {
  const table = new Map<string, PersistedRecord>();
  const keyOf = (s: string, k: string, id: string) => `${s}\u0000${k}\u0000${id}`;

  const persistSnapshot = () => {
    try {
      if (typeof window !== 'undefined' && window.localStorage) {
        window.localStorage.setItem(
          WEB_SNAPSHOT_KEY,
          JSON.stringify(Array.from(table.values())),
        );
      }
    } catch {
      // 超出浏览器单域存储配额时保留内存态继续可用。
    }
  };

  return {
    async loadAll() {
      table.clear();
      try {
        if (typeof window !== 'undefined' && window.localStorage) {
          const raw = window.localStorage.getItem(WEB_SNAPSHOT_KEY);
          if (raw) {
            const parsed: unknown = JSON.parse(raw);
            if (Array.isArray(parsed)) {
              for (const item of parsed) {
                if (
                  typeof item === 'object' &&
                  item !== null &&
                  'scope' in item &&
                  'kind' in item &&
                  'id' in item &&
                  'data' in item
                ) {
                  const rec = item as PersistedRecord;
                  table.set(keyOf(rec.scope, rec.kind, rec.id), rec);
                }
              }
            }
          }
        }
      } catch {
        // 本地快照损坏时以空库安全启动。
      }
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
      persistSnapshot();
    },
  };
}

/**
 * 本地网页端机密凭据后端：保存在当前浏览器域名的 `localStorage` 中。
 */
export function createDefaultSecretBackend(): SecretStoreBackend {
  return {
    async getSecret(slotKey) {
      try {
        return typeof window !== 'undefined'
          ? window.localStorage.getItem(`${SECRET_PREFIX}${slotKey}`)
          : null;
      } catch {
        return null;
      }
    },
    async setSecret(slotKey, value) {
      try {
        if (typeof window === 'undefined') return;
        if (!value) {
          window.localStorage.removeItem(`${SECRET_PREFIX}${slotKey}`);
        } else {
          window.localStorage.setItem(`${SECRET_PREFIX}${slotKey}`, value);
        }
      } catch {
        // 忽略无痕窗口限制。
      }
    },
  };
}
