import {
  createMemorySecretBackend,
  createMemoryStorageBackend,
  SecretStoreBackend,
  StorageBackend,
} from './storageTypes';

/**
 * TypeScript 与 Node 测试环境默认回退入口（Metro 打包 iOS 时自动解析 `.native.ts`，打包 Web 时自动解析 `.web.ts`）。
 */
export async function createDefaultStorageBackend(): Promise<StorageBackend> {
  return createMemoryStorageBackend();
}

/**
 * TypeScript 与 Node 测试环境默认安全凭据入口。
 */
export function createDefaultSecretBackend(): SecretStoreBackend {
  return createMemorySecretBackend();
}
