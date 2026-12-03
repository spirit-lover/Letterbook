import { Platform } from 'react-native';

export interface PickedExportPayload {
  readonly name: string;
  readonly content: string;
}

export interface PickedScreenshotItem {
  readonly id: string;
  readonly uri: string;
  readonly base64: string;
}

/**
 * 跨平台读取聊天记录导出文件（支持 `.json` / `.jsonl` / `.txt`），取消时返回 `null`。
 */
export async function pickChatExportFile(): Promise<PickedExportPayload | null> {
  if (Platform.OS === 'web') {
    return new Promise<PickedExportPayload | null>((resolve) => {
      if (typeof document === 'undefined') {
        resolve(null);
        return;
      }
      const input = document.createElement('input');
      input.type = 'file';
      input.multiple = false;
      input.accept = '.json,.jsonl,.txt,application/json,text/plain';
      input.onchange = async () => {
        const file = input.files?.[0];
        if (!file) {
          resolve(null);
          return;
        }
        try {
          const text = await file.text();
          resolve({ name: file.name, content: text });
        } catch {
          resolve(null);
        }
      };
      input.oncancel = () => resolve(null);
      input.click();
    });
  }

  const DocumentPicker = await import('expo-document-picker');
  const FileSystem = await import('expo-file-system');
  const res = await DocumentPicker.getDocumentAsync({
    type: ['application/json', 'text/plain', '*/*'],
    copyToCacheDirectory: true,
    multiple: false,
  });

  if (res.canceled || !res.assets || res.assets.length === 0) {
    return null;
  }
  const asset = res.assets[0];
  const content = await FileSystem.readAsStringAsync(asset.uri, {
    encoding: FileSystem.EncodingType.UTF8,
  });
  return { name: asset.name, content };
}

/**
 * 跨平台多选聊天长截图并在本机压缩为最大边 <= 3200px 的 JPEG Base64，避免内存峰值溢出。
 */
export async function pickChatScreenshots(): Promise<PickedScreenshotItem[]> {
  if (Platform.OS === 'web') {
    return new Promise<PickedScreenshotItem[]>((resolve) => {
      if (typeof document === 'undefined') {
        resolve([]);
        return;
      }
      const input = document.createElement('input');
      input.type = 'file';
      input.multiple = true;
      input.accept = 'image/jpeg,image/png,image/webp';
      input.onchange = async () => {
        const files = input.files ? Array.from(input.files) : [];
        const items: PickedScreenshotItem[] = [];
        for (const file of files) {
          try {
            const converted = await compressWebImageToJpeg(file);
            items.push(converted);
          } catch {
            // 跳过损坏的图片文件。
          }
        }
        resolve(items);
      };
      input.oncancel = () => resolve([]);
      input.click();
    });
  }

  const ImagePicker = await import('expo-image-picker');
  const ImageManipulator = await import('expo-image-manipulator');

  const perm = await ImagePicker.requestMediaLibraryPermissionsAsync();
  if (!perm.granted) {
    throw new Error('需要相册访问权限以选择聊天截图。');
  }

  const result = await ImagePicker.launchImageLibraryAsync({
    mediaTypes: ['images'],
    allowsMultipleSelection: true,
    orderedSelection: true,
    quality: 0.92,
  });

  if (result.canceled || !result.assets?.length) {
    return [];
  }

  const out: PickedScreenshotItem[] = [];
  for (let i = 0; i < result.assets.length; i++) {
    const asset = result.assets[i];
    const maxDim = Math.max(asset.width || 1, asset.height || 1);
    const actions =
      maxDim > 3200
        ? [
            asset.width >= asset.height
              ? { resize: { width: 3200 } }
              : { resize: { height: 3200 } },
          ]
        : [];
    const manipulated = await ImageManipulator.manipulateAsync(
      asset.uri,
      actions,
      {
        compress: 0.9,
        format: ImageManipulator.SaveFormat.JPEG,
        base64: true,
      },
    );
    if (manipulated.base64) {
      out.push({
        id: `${Date.now()}-${i}`,
        uri: manipulated.uri,
        base64: manipulated.base64,
      });
    }
  }
  return out;
}

/**
 * 在浏览器端通过离线 Canvas 将原图等比缩放（最大边 <= 3200px）并编码为 JPEG Base64。
 */
async function compressWebImageToJpeg(file: File): Promise<PickedScreenshotItem> {
  const bitmap = await createImageBitmap(file);
  try {
    const scale = Math.min(1, 3200 / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(bitmap.width * scale));
    canvas.height = Math.max(1, Math.round(bitmap.height * scale));
    const ctx = canvas.getContext('2d');
    if (!ctx) throw new Error('无法创建画布上下文');
    ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    const dataUrl = canvas.toDataURL('image/jpeg', 0.92);
    const comma = dataUrl.indexOf(',');
    const base64 = comma >= 0 ? dataUrl.slice(comma + 1) : dataUrl;
    return {
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      uri: dataUrl,
      base64,
    };
  } finally {
    bitmap.close();
  }
}

/**
 * 复制文本到系统剪贴板（兼容 iOS 原生与本地 Web）。
 */
export async function copyTextToClipboard(text: string): Promise<void> {
  if (
    Platform.OS === 'web' &&
    typeof navigator !== 'undefined' &&
    navigator.clipboard
  ) {
    await navigator.clipboard.writeText(text);
    return;
  }
  const Clipboard = await import('expo-clipboard');
  await Clipboard.setStringAsync(text);
}
