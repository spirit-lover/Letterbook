import * as SQLite from 'expo-sqlite';
import * as SecureStore from 'expo-secure-store';
import {
  PersistedRecord,
  SecretStoreBackend,
  StorageBackend,
} from './storageTypes';

const SECRET_PREFIX = 'letterbook.rn.secret.';

/**
 * iPhone 原生端存储后端：基于 `expo-sqlite` 事务持久化全部人物、原话与档案数据。
 */
export async function createDefaultStorageBackend(): Promise<StorageBackend> {
  const db = await SQLite.openDatabaseAsync('letterbook_rn.sqlite');
  await db.execAsync(
    'CREATE TABLE IF NOT EXISTS records (scope TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY (scope, kind, id));',
  );

  return {
    async loadAll() {
      const rows = await db.getAllAsync<{
        scope: string;
        kind: string;
        id: string;
        data: string;
      }>('SELECT scope, kind, id, data FROM records ORDER BY rowid ASC');
      const out: PersistedRecord[] = [];
      for (const row of rows) {
        try {
          out.push({
            scope: row.scope,
            kind: row.kind,
            id: row.id,
            data: JSON.parse(row.data),
          });
        } catch {
          // 跳过个别异常行。
        }
      }
      return out;
    },
    async commitBatch({ upserts, deletes = [], replaceAll = false }) {
      await db.withTransactionAsync(async () => {
        if (replaceAll) {
          await db.runAsync('DELETE FROM records');
        }
        for (const item of upserts) {
          await db.runAsync(
            'INSERT INTO records (scope, kind, id, data) VALUES (?, ?, ?, ?) ON CONFLICT(scope, kind, id) DO UPDATE SET data = excluded.data',
            item.scope,
            item.kind,
            item.id,
            JSON.stringify(item.data),
          );
        }
        for (const rem of deletes) {
          await db.runAsync(
            'DELETE FROM records WHERE scope = ? AND kind = ? AND id = ?',
            rem.scope,
            rem.kind,
            rem.id,
          );
        }
      });
    },
    async close() {
      await db.closeAsync();
    },
  };
}

/**
 * iPhone 原生端机密凭据后端：写入 iOS 系统钥匙串（`WHEN_UNLOCKED_THIS_DEVICE_ONLY`）。
 */
export function createDefaultSecretBackend(): SecretStoreBackend {
  return {
    async getSecret(slotKey) {
      const safeKey = `${SECRET_PREFIX}${slotKey}`.replace(/[^a-zA-Z0-9._-]/g, '_');
      return SecureStore.getItemAsync(safeKey);
    },
    async setSecret(slotKey, value) {
      const safeKey = `${SECRET_PREFIX}${slotKey}`.replace(/[^a-zA-Z0-9._-]/g, '_');
      if (!value) {
        await SecureStore.deleteItemAsync(safeKey);
      } else {
        await SecureStore.setItemAsync(safeKey, value, {
          keychainAccessible: SecureStore.WHEN_UNLOCKED_THIS_DEVICE_ONLY,
        });
      }
    },
  };
}
