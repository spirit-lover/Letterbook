import { PlatformName } from './types';

/**
 * 生成不携带个人隐私信息的本机唯一随机 ID。
 */
export function uid(): string {
  const rand = Math.floor(Math.random() * 0x40000000).toString(36);
  const rand2 = Math.floor(Math.random() * 0x40000000).toString(36);
  return `n${Date.now().toString(36)}-${rand}${rand2}`;
}

/**
 * 安全将任意外部字段转为字符串（保留合法数字 `0`，`null`/`undefined` 转为空串）。
 * 严禁对长消息 ID 调用 `Number()`，始终以原始字符串传递。
 */
export function str(value: unknown): string {
  if (value === null || value === undefined) return '';
  if (typeof value === 'string') return value;
  if (typeof value === 'number' || typeof value === 'boolean' || typeof value === 'bigint') {
    return String(value);
  }
  return '';
}

/**
 * 保护 JSON 文本中的超长整型数字（超过 15 位、如微信 WeFlow / 抖音 64 位雪花消息 ID）：
 * 在调用 `JSON.parse` 前将其包裹为 JSON 字符串，防止 IEEE-754 双精度浮点数截断末位导致引用断链或去重碰撞！
 */
export function parseJsonPreservingBigIds(rawJson: string): unknown {
  // 仅匹配键值对或数组中未被引号包裹的 16 位及以上纯整数（跳过字符串字面量内部的内容）。
  const protectedJson = rawJson.replace(
    /("(?:\\.|[^"\\])*")|([:[,\s])(-?\d{16,})(?=[,\}\]\s]|$)/g,
    (_match, quotedString: string | undefined, prefix: string | undefined, bigDigits: string | undefined) => {
      if (quotedString !== undefined) return quotedString;
      return `${prefix ?? ''}"${bigDigits}"`;
    },
  );
  return JSON.parse(protectedJson);
}

/**
 * 纯 TypeScript 同步实现的标准 SHA-256 哈希（RFC 6234）。
 * 用于为无原始 ID 的聊天行生成跨 iOS / Web / Node 完全一致的幂等指纹，无需阻塞等待异步原生桥。
 */
export function sha256Hex(input: string): string {
  const K = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  const utf8 = encodeUtf8Bytes(input);
  const bitLen = utf8.length * 8;
  const totalBytes = Math.ceil((utf8.length + 9) / 64) * 64;
  const buf = new Uint8Array(totalBytes);
  buf.set(utf8);
  buf[utf8.length] = 0x80;

  const view = new DataView(buf.buffer);
  view.setUint32(totalBytes - 8, Math.floor(bitLen / 0x100000000), false);
  view.setUint32(totalBytes - 4, bitLen >>> 0, false);

  let h0 = 0x6a09e667;
  let h1 = 0xbb67ae85;
  let h2 = 0x3c6ef372;
  let h3 = 0xa54ff53a;
  let h4 = 0x510e527f;
  let h5 = 0x9b05688c;
  let h6 = 0x1f83d9ab;
  let h7 = 0x5be0cd19;

  const w = new Uint32Array(64);
  const rotr = (x: number, n: number) => ((x >>> n) | (x << (32 - n))) >>> 0;

  for (let offset = 0; offset < totalBytes; offset += 64) {
    for (let i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4, false);
    }
    for (let i = 16; i < 64; i++) {
      const s0 = (rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3)) >>> 0;
      const s1 = (rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10)) >>> 0;
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }

    let a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
    for (let i = 0; i < 64; i++) {
      const S1 = (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) >>> 0;
      const ch = ((e & f) ^ (~e & g)) >>> 0;
      const temp1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
      const S0 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) >>> 0;
      const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const temp2 = (S0 + maj) >>> 0;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }

    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
  }

  return [h0, h1, h2, h3, h4, h5, h6, h7]
    .map((v) => v.toString(16).padStart(8, '0'))
    .join('');
}

/**
 * 将字符串编码为 UTF-8 字节数组并可用于精确估算模型请求体积。
 */
export function encodeUtf8Bytes(strVal: string): Uint8Array {
  if (typeof TextEncoder !== 'undefined') {
    return new TextEncoder().encode(strVal);
  }
  const bytes: number[] = [];
  for (let i = 0; i < strVal.length; i++) {
    let code = strVal.charCodeAt(i);
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < strVal.length) {
      const next = strVal.charCodeAt(++i);
      code = 0x10000 + (((code & 0x3ff) << 10) | (next & 0x3ff));
      bytes.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f),
      );
    } else {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
  }
  return new Uint8Array(bytes);
}

/**
 * 计算结构化字段数组的稳定内容指纹，保证无 ID 文本消息多次重复导入幂等去重。
 */
export function fingerprint(values: ReadonlyArray<unknown>): string {
  return sha256Hex(JSON.stringify(values));
}

/**
 * 生成无碰撞的跨平台稳定来源主键 `[platform, chatId, rawId]`。
 */
export function sourceKey(platform: PlatformName | string, chatId: string, rawId: string): string {
  return JSON.stringify([platform, chatId, rawId]);
}

/**
 * 校验并规范化可由系统浏览器安全打开的 HTTP/HTTPS 链接。
 */
export function webUrl(value: unknown): string {
  const raw = str(value).trim();
  if (!raw) return '';
  try {
    const parsed = new URL(raw);
    if ((parsed.protocol === 'http:' || parsed.protocol === 'https:') && parsed.hostname) {
      return parsed.toString();
    }
  } catch {
    // 非法 URL 静默返回空串，避免打断批量消息导入。
  }
  return '';
}

/**
 * 从分享文案或聊天正文中提取首个有效的 HTTP/HTTPS 链接。
 */
export function firstUrl(text: string): string {
  const match = text.match(/https?:\/\/[^\s<>“”"「」，。！？；）\]]+/);
  return match ? webUrl(match[0]) : '';
}

/**
 * 解析秒/毫秒/微秒时间戳或无时区北京时间字符串为标准 UTC ISO-8601 字符串；缺失或非法时间返回空串。
 */
export function normalizeTimeValue(value: unknown, defaultOffsetHours = 8): string {
  const raw = str(value).trim();
  if (!raw) return '';

  if (/^\d+$/.test(raw)) {
    const num = Number(raw);
    if (Number.isFinite(num) && num > 0 && num < 9_000_000_000_000_000) {
      const ms =
        num < 100_000_000_000
          ? num * 1000
          : num > 100_000_000_000_000
            ? Math.floor(num / 1000)
            : num;
      const d = new Date(ms);
      return Number.isNaN(d.getTime()) ? '' : d.toISOString();
    }
  }

  let normalized = raw.replace(/\//g, '-');
  const localMatch = normalized.match(
    /^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?$/,
  );
  if (localMatch) {
    const [, y, m, d, hh, mm, ss] = localMatch;
    const sign = defaultOffsetHours >= 0 ? '+' : '-';
    const absOff = String(Math.abs(defaultOffsetHours)).padStart(2, '0');
    normalized = `${y}-${m.padStart(2, '0')}-${d.padStart(2, '0')}T${hh.padStart(2, '0')}:${mm}:${(ss ?? '00').padStart(2, '0')}${sign}${absOff}:00`;
  }

  const parsed = new Date(normalized);
  return Number.isNaN(parsed.getTime()) ? '' : parsed.toISOString();
}

/**
 * 校验严格的 YYYY-MM-DD 自然日（拒绝 2026-02-30 这类会被 Date 自动进位的假日期）。
 */
export function isValidCalendarDate(value: unknown): value is string {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const [y, m, d] = value.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  return (
    dt.getUTCFullYear() === y &&
    dt.getUTCMonth() === m - 1 &&
    dt.getUTCDate() === d
  );
}

/**
 * 将 ISO 时间格式化为设备本地日期标签 `YYYY.MM.DD`。
 */
export function formatDateLabel(isoTime: unknown): string {
  const raw = str(isoTime);
  if (!raw) return '日期未知';
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) return '日期未知';
  const yyyy = d.getFullYear();
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${yyyy}.${mm}.${dd}`;
}

/**
 * 将 ISO 时间格式化为带时分的紧凑本地时间标签 `YYYY.MM.DD HH:mm`。
 */
export function formatDateTimeLabel(isoTime: unknown): string {
  const raw = str(isoTime);
  if (!raw) return '时间未知';
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) return '时间未知';
  const hh = String(d.getHours()).padStart(2, '0');
  const mm = String(d.getMinutes()).padStart(2, '0');
  return `${formatDateLabel(raw)} ${hh}:${mm}`;
}
