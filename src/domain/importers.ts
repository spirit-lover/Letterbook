import {
  ChatMessage,
  ParsedConversation,
  PlatformName,
  Speaker,
} from './types';
import {
  encodeUtf8Bytes,
  fingerprint,
  firstUrl,
  normalizeTimeValue,
  parseJsonPreservingBigIds,
  sourceKey,
  str,
  uid,
  webUrl,
} from './utils';

const SUPPORTED_PLATFORMS: ReadonlyArray<PlatformName> = ['微信', '抖音', '小红书'];

/**
 * 匹配导出文件中内嵌的超长 Base64 图像或音视频载荷，导入前先剥离为轻量占位符以防内存暴涨。
 */
const INLINE_DATA_URI_RE =
  /data:(image|audio|video)\/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=\r\n]{64,}/g;

/**
 * 识别纯媒体占位符或系统通知行：在时间线中保留供阅读，但分幕构建时跳过纯占位符。
 */
const PURE_PLACEHOLDER_RE =
  /^(?:\[(?:图片|图片未下载|媒体|表情|动画表情|自定义表情|语音(?:\s*\d+\s*秒)?|视频(?:\s*\d+\s*秒)?|系统消息|通话成功|视频通话邀请|语音通话|撤回了一条消息|拍一拍)\]|(?:对方|你)撤回了一条消息|.*拍了拍.*)$/;

/**
 * 识别极短无信息量的纯应答寒暄，仅当整句无实质事实时作为噪音标记。
 */
const PURE_ACK_RE =
  /^(?:嗯+|哦+|噢+|好+|好的|好滴|好呀|好嘞|行|可以|ok|OK|收到|哈+|嘿+|嘻+|呜+|啊+|呀+|草|6+|牛|早|早安|早上好|晚安|午安|拜拜|再见|在吗|在不在|在干嘛|干嘛呢|来了|[?？!！.。~～…、，,\s]+)$/;

interface MutableConversation {
  platform: PlatformName;
  chatId: string;
  name: string;
  sourceFormat: string;
  accounts: Record<string, string>;
  counts: Map<string, number>;
  suggestedMe?: string;
  skipped: number;
  messages: Array<Omit<ChatMessage, 'speaker'>>;
}

type JsonMap = Record<string, unknown>;

function isMap(v: unknown): v is JsonMap {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

/**
 * 剥离 UTF-8 BOM 头与超大内嵌 Base64 媒体数据，返回干净可解析的文本。
 */
export function sanitizeExportPayload(raw: string): string {
  return raw
    .replace(/^\uFEFF/, '')
    .replace(INLINE_DATA_URI_RE, (_m, kind: string) =>
      kind === 'image' ? '[图片]' : '[媒体]',
    );
}

/**
 * 根据文件名关键字辅助推断导出平台名称。
 */
function inferPlatformFromName(
  fileName?: string,
  fallback?: PlatformName,
): PlatformName | undefined {
  const lower = str(fileName).toLowerCase();
  if (lower.includes('moect') || lower.includes('wechat') || lower.includes('微信')) {
    return '微信';
  }
  if (lower.includes('douyin') || lower.includes('抖音')) {
    return '抖音';
  }
  if (
    lower.includes('xhs') ||
    lower.includes('xiaohongshu') ||
    lower.includes('小红书')
  ) {
    return '小红书';
  }
  return fallback && SUPPORTED_PLATFORMS.includes(fallback) ? fallback : undefined;
}

/**
 * 将外部导出工具的平台字段标准化为应用三大平台名称。
 */
function normalizePlatform(
  raw: unknown,
  fallback: PlatformName = '微信',
): PlatformName {
  const v = str(raw).trim().toLowerCase();
  if (v.includes('douyin') || v.includes('tiktok') || v.includes('抖音')) {
    return '抖音';
  }
  if (
    v.includes('xiaohongshu') ||
    v.includes('xhs') ||
    v.includes('redbook') ||
    v.includes('小红书')
  ) {
    return '小红书';
  }
  if (
    v.includes('wechat') ||
    v.includes('weixin') ||
    v.includes('moect') ||
    v.includes('weflow') ||
    v.includes('微信')
  ) {
    return '微信';
  }
  return SUPPORTED_PLATFORMS.includes(fallback) ? fallback : '微信';
}

/**
 * 判断输入文本是否为每行一个独立 JSON 对象的 JSONL 流（Moect 或 ChatLab JSONL）。
 */
function looksLikeJsonLines(text: string): boolean {
  if (!text.startsWith('{')) return false;
  const nl = text.indexOf('\n');
  if (nl < 0) return false;
  const firstLine = text.slice(0, nl).trim();
  if (!firstLine.endsWith('}')) return false;
  try {
    const firstObj = parseJsonPreservingBigIds(firstLine);
    if (!isMap(firstObj)) return false;
    const restLines = text.slice(nl + 1).split(/\r?\n/);
    for (const line of restLines) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      return trimmed.startsWith('{') && trimmed.endsWith('}');
    }
    return false;
  } catch {
    return false;
  }
}

/**
 * 向会话缓冲区追加一条消息：保留同秒重复原话序号，过滤无作者或无任何有效正文的空行。
 */
function addMessage(
  conv: MutableConversation,
  params: {
    account: string;
    name: string;
    rawId: unknown;
    time: unknown;
    body: string;
    title: string;
    url: string;
    cover: string;
    reply: string;
    share: boolean;
    authored?: string;
  },
): void {
  const { account, name, rawId, time, body, title, url, cover, reply, share, authored } =
    params;
  if (!account || (!body.trim() && !title && !url)) {
    conv.skipped += 1;
    return;
  }
  conv.accounts[account] = name || account;
  const isoDate = normalizeTimeValue(time);
  const cleanRawId = str(rawId);
  const digest = fingerprint([account, isoDate, body, title, url]);
  const prevCount = conv.counts.get(digest) ?? -1;
  const ordinal = prevCount + 1;
  conv.counts.set(digest, ordinal);

  conv.messages.push({
    id: sourceKey(
      conv.platform,
      conv.chatId,
      cleanRawId || `fallback-${digest}-${ordinal}`,
    ),
    chatId: conv.chatId,
    platform: conv.platform,
    rawAccount: account,
    time: isoDate,
    text: body,
    ...(authored !== undefined && authored !== body ? { authored } : {}),
    title,
    url,
    cover,
    isShare: share || Boolean(url),
    replyToId: reply ? sourceKey(conv.platform, conv.chatId, reply) : '',
  });
}

function getOrCreateConversation(
  chats: Map<string, MutableConversation>,
  platform: PlatformName,
  chatId: string,
  name: string,
  sourceFormat: string,
): MutableConversation {
  const existing = chats.get(chatId);
  if (existing) return existing;
  const created: MutableConversation = {
    platform,
    chatId,
    name,
    sourceFormat,
    accounts: {},
    counts: new Map(),
    skipped: 0,
    messages: [],
  };
  chats.set(chatId, created);
  return created;
}

/**
 * 解析微信 Moect 导出的会话与消息（兼容 JSON 与 JSONL，自动锁定本人身份、分离引用与展开合并转发）。
 */
function consumeMoect(
  meta: JsonMap,
  rawMessages: unknown[],
  chats: Map<string, MutableConversation>,
): void {
  if (meta.forward === true) {
    throw new Error('这是合并转发的子记录文件，请选择主聊天导出文件。');
  }
  const firstMsg = isMap(rawMessages[0]) ? rawMessages[0] : undefined;
  const sessionId = str(meta.session ?? firstMsg?.session);
  const id = sessionId || 'moect-session';
  if (id.endsWith('@chatroom')) {
    throw new Error('所选文件为微信群聊记录，请导出与她的单人私聊文件。');
  }
  const name = str(meta.name) || id;
  const conv = getOrCreateConversation(chats, '微信', id, name, 'Moect');

  for (const item of rawMessages) {
    if (!isMap(item)) throw new Error('Moect 消息行格式错误。');
    const kind = str(item.kind).toLowerCase();
    if (kind === 'system' || item.type === 10000) {
      conv.skipped += 1;
      continue;
    }

    const isSender = item.is_sender === true || item.isSend === 1;
    const wxid = str(item.sender_wxid);
    const account = wxid || (isSender ? '@self' : id);
    if (isSender) conv.suggestedMe = account;

    const senderName = str(item.sender) || (isSender ? '我' : name);
    const rawText = str(item.text);
    const extra = isMap(item.extra) ? item.extra : {};
    const isShare =
      kind === 'link' ||
      kind === 'miniprogram' ||
      str(extra.url).startsWith('http');
    const url = webUrl(extra.url);
    const desc = str(extra.description).trim();

    let displayBody = rawText;
    let authored: string | undefined = rawText;

    // 合并转发消息展开前 6 条摘要供阅读，但将 authored 置空防止 AI 把转发里外人的话误算成她的发言。
    if (isMap(item.forward)) {
      const fwd = item.forward;
      const fwdTitle = str(fwd.title) || '转发的聊天记录';
      const children = Array.isArray(fwd.messages)
        ? fwd.messages
        : Array.isArray(fwd.preview)
          ? fwd.preview
          : [];
      const previewLines = [`【${fwdTitle}】`];
      for (const child of children.slice(0, 6)) {
        if (isMap(child)) {
          const who = str(child.sender);
          const body = str(child.text);
          if (body) previewLines.push(`${who}: ${body}`);
        }
      }
      displayBody = previewLines.join('\n');
      authored = '';
    } else if (isShare && desc && !displayBody.includes(desc)) {
      displayBody = displayBody ? `${displayBody}\n${desc}` : desc;
    }

    let replyRawId = '';
    if (isMap(item.quote)) {
      const q = item.quote;
      replyRawId = str(q.server_id);
      const qSender = str(q.sender);
      const qText = str(q.text).trim();
      if (qText) {
        displayBody = `${rawText}\n[引用 ${qSender ? `${qSender}: ` : ''}${qText}]`;
      }
    }

    addMessage(conv, {
      account,
      name: senderName,
      rawId: item.server_id ?? item.local_id,
      time: item.create_time ?? item.time_str,
      body: displayBody,
      title: isShare ? rawText : '',
      url: url || firstUrl(rawText),
      cover: '',
      reply: replyRawId,
      share: isShare,
      authored,
    });
  }
}

/**
 * 解析 ChatLab v0.0.2 标准格式（抖音 `douyin-chat-export` 及兼容工具导出的 JSON / JSONL）。
 */
function consumeChatLab(
  meta: JsonMap,
  memberNames: Record<string, string>,
  rawMessages: unknown[],
  chats: Map<string, MutableConversation>,
  fallbackPlatform: PlatformName,
): void {
  if (meta.type === 'group' || str(meta.groupId).length > 0) {
    throw new Error('所选 ChatLab 文件为群聊记录，请选择双人私聊导出文件。');
  }
  const platform = normalizePlatform(meta.platform, fallbackPlatform);
  const rawName = str(meta.name ?? meta.title).trim();
  const matchedPeer = /^与(.+)的对话$/.exec(rawName);
  const cleanName = matchedPeer?.[1] ?? (rawName || `${platform}私聊`);
  const ownerId = str(meta.ownerId).trim();
  const chatId = str(meta.id ?? meta.convId) || `chatlab-${cleanName}`;

  const conv = getOrCreateConversation(chats, platform, chatId, cleanName, 'ChatLab');
  if (ownerId) conv.suggestedMe = ownerId;

  // 建立消息 ID 映射表，兼容抖音引用回复带 `srv_` 前缀的情况。
  const idLookup = new Map<string, string>();
  for (const item of rawMessages) {
    if (isMap(item)) {
      const pid = str(item.platformMessageId ?? item.id);
      if (pid) {
        idLookup.set(pid, pid);
        idLookup.set(`srv_${pid}`, pid);
      }
    }
  }

  for (const item of rawMessages) {
    if (!isMap(item)) continue;
    let senderId = '';
    let senderName = '';
    if (isMap(item.sender)) {
      senderId = str(item.sender.id ?? item.sender.uid);
      senderName = str(item.sender.name ?? item.sender.nickname);
    } else {
      senderId = str(item.sender ?? item.senderId);
      senderName = str(item.accountName ?? item.senderName);
    }
    if (!senderName) senderName = memberNames[senderId] ?? senderId;
    if (ownerId && senderId === ownerId) conv.suggestedMe = senderId;

    const typeVal = item.type;
    const content = str(item.content).trim();
    if (typeVal === 'system' || content.startsWith('[系统]')) {
      conv.skipped += 1;
      continue;
    }

    let title = '';
    let url = '';
    let isShare = typeVal === 24 || typeVal === 'share';
    let authored: string | undefined;

    if (content.startsWith('[分享视频]') || content.startsWith('[分享商品]')) {
      isShare = true;
      const lines = content.split('\n');
      const header = lines[0].replace(/^\[分享(?:视频|商品)\]\s*/, '').trim();
      const parts = header.split(' | ').map((s) => s.trim());
      url = firstUrl(header);
      title = parts.filter((p) => !p.startsWith('http')).join(' · ');
      if (lines.length > 1) {
        const commentLine = lines.slice(1).join('\n').trim();
        const colonIdx = commentLine.indexOf(': ');
        authored = colonIdx >= 0 ? commentLine.slice(colonIdx + 2) : commentLine;
      } else {
        authored = '';
      }
    } else if (content.includes('\n[引用视频] ')) {
      const idx = content.indexOf('\n[引用视频] ');
      authored = content.slice(0, idx).trim();
      url = firstUrl(content.slice(idx + 1));
    }

    let rawReply = str(item.replyToMessageId);
    if (!rawReply && isMap(item.replyTo)) {
      rawReply = str(item.replyTo.replyTo);
    }
    if (!rawReply && isMap(item.metadata)) {
      rawReply = str(item.metadata.replyTo);
    }
    const mappedReply =
      idLookup.get(rawReply) ??
      (rawReply.startsWith('srv_') ? rawReply.slice(4) : rawReply);

    addMessage(conv, {
      account: senderId,
      name: senderName,
      rawId: item.platformMessageId ?? item.messageId ?? item.id,
      time: item.timestamp ?? item.time,
      body: content,
      title,
      url: url || firstUrl(content),
      cover: '',
      reply: mappedReply,
      share: isShare,
      authored,
    });
  }
}

/**
 * 兼容微信 WeFlow 单会话 JSON 导出。
 */
function consumeWeFlow(
  session: JsonMap,
  rawMessages: unknown[],
  chats: Map<string, MutableConversation>,
): void {
  const id = str(session.accountId);
  if (
    !id ||
    session.type === 'group' ||
    session.type === '群聊' ||
    id.endsWith('@chatroom')
  ) {
    throw new Error('请选择单人私聊会话的导出文件。');
  }
  const conv = getOrCreateConversation(
    chats,
    '微信',
    id,
    str(session.displayName ?? session.nickname ?? id),
    'WeFlow',
  );

  for (const m of rawMessages) {
    if (!isMap(m)) throw new Error('WeFlow 消息行格式错误。');
    const account = str(m.senderUsername)
      ? str(m.senderUsername)
      : m.isSend === 1
        ? '@self'
        : m.isSend === 0
          ? id
          : '';
    if (m.isSend === 1) conv.suggestedMe = account;
    const body = str(m.content);
    const quoteStart = body.lastIndexOf('[引用 ');
    const authored =
      (m.quotedContent !== undefined && m.quotedContent !== null ||
        m.appMsgKind === 'quote') &&
      quoteStart >= 0 &&
      body.endsWith(']')
        ? body.slice(0, quoteStart)
        : body;
    const url = webUrl(m.appMsgUrl ?? m.linkUrl ?? m.url);

    addMessage(conv, {
      account,
      name: str(m.senderDisplayName),
      rawId: m.platformMessageId,
      time: m.createTime ?? m.formattedTime,
      body,
      title: str(m.appMsgTitle ?? m.linkTitle),
      url: url || firstUrl(authored),
      cover: webUrl(m.linkThumb ?? m.appMsgThumbUrl),
      reply: str(m.replyToMessageId),
      share: m.appMsgKind === 'link',
      authored,
    });
  }
}

/**
 * 兼容抖音 DouyinDataReview 多会话导出，自动剔除群聊仅保留双人好友私聊。
 */
function consumeDouyinDataReview(
  rawConversations: unknown[],
  rawMessages: unknown[],
  chats: Map<string, MutableConversation>,
): void {
  const meta = new Map<string, JsonMap>();
  for (const c of rawConversations) {
    if (isMap(c)) meta.set(str(c.id), c);
  }

  for (const m of rawMessages) {
    if (!isMap(m)) throw new Error('DouyinDataReview 消息行格式错误。');
    const id = str(m.conversationId);
    const info = meta.get(id);
    if (!id || m.conversationType === 'group' || info?.kind === 'group') {
      continue;
    }
    const conv = getOrCreateConversation(
      chats,
      '抖音',
      id,
      str(info?.name ?? m.conversationName ?? id),
      'DouyinDataReview',
    );
    if (m.type === 'system') {
      conv.skipped += 1;
      continue;
    }
    const share = isMap(m.share) ? m.share : {};
    addMessage(conv, {
      account: str(m.senderId),
      name: str(m.senderName),
      rawId: m.id,
      time: m.sentAt,
      body: str(m.text),
      title: str(share.title),
      url: webUrl(share.url),
      cover: webUrl(share.coverUrl),
      reply: str(m.replyToMessageId),
      share: Object.keys(share).length > 0 || m.type === 'share',
    });
  }
}

/**
 * 解析小红书私信导出脚本或通用单会话 JSON 消息数组。
 */
function parseMessageArray(
  items: unknown[],
  chats: Map<string, MutableConversation>,
  fileName: string | undefined,
  platform: PlatformName,
  options?: {
    explicitChatId?: string;
    explicitChatName?: string;
    ownerId?: string;
  },
): void {
  const chatId =
    str(options?.explicitChatId) || `dm-${fileName ?? platform}`;
  const chatName =
    str(options?.explicitChatName) ||
    (fileName ? fileName.replace(/\.[^.]+$/, '') : `${platform}私信`);
  const conv = getOrCreateConversation(chats, platform, chatId, chatName, 'JSON');
  if (options?.ownerId) conv.suggestedMe = options.ownerId;

  for (const item of items) {
    if (!isMap(item)) continue;
    const isMe =
      item.isMe === true ||
      item.isSelf === true ||
      item.is_sender === true ||
      item.isSend === 1 ||
      item.direction === 'out' ||
      item.side === 'right';

    const rawSender = isMap(item.sender)
      ? str(item.sender.id ?? item.sender.name)
      : str(
          item.senderId ??
            item.userId ??
            item.sender ??
            item.nickname ??
            item.author,
        );
    const senderName = isMap(item.sender)
      ? str(item.sender.name ?? rawSender)
      : str(item.senderName ?? item.nickname ?? rawSender);
    const account = rawSender || (isMe ? '@self' : '@peer');
    if (isMe) conv.suggestedMe = account;

    const body = str(item.content ?? item.text ?? item.message);
    const url = webUrl(
      item.noteUrl ?? item.shareUrl ?? item.url ?? firstUrl(body),
    );
    const title = str(item.noteTitle ?? item.title);
    const isShare =
      item.type === 'share' ||
      item.type === 'note' ||
      Boolean(title) ||
      url.includes('xiaohongshu.com') ||
      url.includes('xhslink.com');

    addMessage(conv, {
      account,
      name: senderName || (isMe ? '我' : chatName),
      rawId: item.id ?? item.msgId ?? item.messageId,
      time: item.timestamp ?? item.time ?? item.createdAt,
      body,
      title,
      url,
      cover: webUrl(item.cover ?? item.coverUrl),
      reply: str(item.replyTo ?? item.replyToMessageId),
      share: isShare,
    });
  }
}

/**
 * 解析 JSONL 逐行流式文件（兼容微信 Moect `.jsonl` 与抖音/通用 ChatLab `.jsonl`）。
 */
function parseJsonLines(
  text: string,
  chats: Map<string, MutableConversation>,
  fallbackPlatform?: PlatformName,
): void {
  let moectMeta: JsonMap | undefined;
  let chatlabMeta: JsonMap | undefined;
  const memberNames: Record<string, string> = {};
  const pendingRows: JsonMap[] = [];

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    let decoded: unknown;
    try {
      decoded = parseJsonPreservingBigIds(line);
    } catch {
      continue;
    }
    if (!isMap(decoded)) continue;

    if (isMap(decoded.metadata) && Object.keys(decoded).length === 1) {
      moectMeta = decoded.metadata;
      continue;
    }
    if (decoded._type === 'header' || isMap(decoded.chatlab)) {
      if (isMap(decoded.meta)) chatlabMeta = decoded.meta;
      continue;
    }
    if (decoded._type === 'member') {
      const pid = str(decoded.platformId ?? decoded.id);
      const pname = str(decoded.accountName ?? decoded.name);
      if (pid && pname) memberNames[pid] = pname;
      continue;
    }
    pendingRows.push(decoded);
  }

  if (
    moectMeta !== undefined ||
    pendingRows.some((r) => 'is_sender' in r || 'sender_wxid' in r)
  ) {
    consumeMoect(moectMeta ?? {}, pendingRows, chats);
    return;
  }
  if (
    chatlabMeta !== undefined ||
    pendingRows.some((r) => r._type === 'message' || 'platformMessageId' in r)
  ) {
    consumeChatLab(
      chatlabMeta ?? {},
      memberNames,
      pendingRows,
      chats,
      fallbackPlatform ?? '抖音',
    );
    return;
  }
  parseMessageArray(pendingRows, chats, undefined, fallbackPlatform ?? '小红书');
}

/**
 * 按顶层结构分发各类 JSON 对象（Moect、ChatLab、WeFlow、DouyinDataReview、小红书脚本）。
 */
function parseJsonObject(
  root: JsonMap,
  chats: Map<string, MutableConversation>,
  fileName?: string,
  fallbackPlatform?: PlatformName,
): void {
  if (isMap(root.metadata) && Array.isArray(root.messages)) {
    const meta = root.metadata;
    if (
      str(meta.application).toLowerCase().includes('moect') ||
      root.messages.some(
        (m) => isMap(m) && ('is_sender' in m || 'sender_wxid' in m),
      )
    ) {
      consumeMoect(meta, root.messages, chats);
      return;
    }
  }

  if (isMap(root.chatlab)) {
    const sessionBlock = isMap(root.session) ? root.session : undefined;
    const meta = isMap(root.meta) ? root.meta : (sessionBlock ?? {});
    const rawMembers = Array.isArray(root.members)
      ? root.members
      : Array.isArray(sessionBlock?.members)
        ? sessionBlock.members
        : [];
    const memberNames: Record<string, string> = {};
    for (const m of rawMembers) {
      if (isMap(m)) {
        const pid = str(m.platformId ?? m.id);
        if (pid) memberNames[pid] = str(m.accountName ?? m.name);
      }
    }
    const msgs = Array.isArray(root.messages)
      ? root.messages
      : Array.isArray(sessionBlock?.messages)
        ? sessionBlock.messages
        : [];
    consumeChatLab(
      meta,
      memberNames,
      msgs,
      chats,
      fallbackPlatform ?? '抖音',
    );
    return;
  }

  if (isMap(root.session) && Array.isArray(root.messages)) {
    consumeWeFlow(root.session, root.messages, chats);
    return;
  }

  if (Array.isArray(root.chatMessages) && Array.isArray(root.chatConversations)) {
    consumeDouyinDataReview(root.chatConversations, root.chatMessages, chats);
    return;
  }

  const listCandidate = root.messages ?? root.items ?? root.records;
  if (Array.isArray(listCandidate)) {
    const platform = normalizePlatform(
      root.platform ?? root.app ?? root.source,
      fallbackPlatform ?? '小红书',
    );
    const contact = isMap(root.contact) ? root.contact : {};
    const chatId = str(
      root.conversationId ??
        root.chatId ??
        contact.id ??
        contact.userId ??
        fileName ??
        'dm',
    );
    const chatName = str(
      root.conversationName ??
        root.title ??
        contact.nickname ??
        contact.name ??
        chatId,
    );
    parseMessageArray(listCandidate, chats, fileName, platform, {
      explicitChatId: chatId,
      explicitChatName: chatName,
      ownerId: str(root.ownerId ?? root.selfId),
    });
    return;
  }

  throw new Error(
    '暂未识别该 JSON 结构。请使用微信 Moect / WeFlow、抖音 douyin-chat-export / DouyinDataReview 或小红书私信导出文件。',
  );
}

/**
 * 解析带日期时间头的标准聊天记录 TXT（支持 `[YYYY-MM-DD HH:mm:ss] 昵称\n正文` 及 `YYYY-MM-DD HH:mm 昵称: 正文`）。
 */
function parseStructuredText(
  text: string,
  chats: Map<string, MutableConversation>,
  fileName?: string,
  fallbackPlatform?: PlatformName,
): void {
  const headerBracket =
    /^\[(\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{2}(?::\d{2})?)\]\s+(.+?)(?:[:：]\s*(.*))?$/;
  const headerPlain =
    /^(\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{2}(?::\d{2})?)\s+([^:：\s]{1,32})(?:[:：]\s*(.*))?$/;

  let platform: PlatformName = fallbackPlatform ?? '小红书';
  const headSample = text.slice(0, 200);
  if (headSample.includes('由 Moect 导出') || headSample.includes('微信')) {
    platform = '微信';
  } else if (headSample.includes('抖音')) {
    platform = '抖音';
  } else if (headSample.includes('小红书')) {
    platform = '小红书';
  }

  const cleanTitle = fileName ? fileName.replace(/\.[^.]+$/, '').trim() : '';
  const chatName = cleanTitle || `${platform}聊天记录`;
  const chatId = `txt-${chatName}`;
  const conv = getOrCreateConversation(chats, platform, chatId, chatName, 'TXT');

  let curSender: string | null = null;
  let curTime: string | null = null;
  const curLines: string[] = [];

  const flush = () => {
    if (curSender === null) return;
    const body = curLines.join('\n').trim();
    if (body) {
      if (curSender === '我' || curSender === '本人') {
        conv.suggestedMe = curSender;
      }
      const url = firstUrl(body);
      addMessage(conv, {
        account: curSender,
        name: curSender,
        rawId: null,
        time: curTime,
        body,
        title: '',
        url,
        cover: '',
        reply: '',
        share: Boolean(url),
      });
    }
    curLines.length = 0;
  };

  for (const rawLine of text.split(/\r?\n/)) {
    const trimmedRight = rawLine.replace(/\s+$/, '');
    const match =
      headerBracket.exec(trimmedRight) ?? headerPlain.exec(trimmedRight);
    if (match) {
      flush();
      curTime = match[1];
      curSender = match[2].trim();
      const inlineBody = match[3]?.trim() ?? '';
      if (inlineBody) curLines.push(inlineBody);
    } else if (curSender !== null) {
      curLines.push(rawLine);
    }
  }
  flush();

  if (conv.messages.length === 0) {
    throw new Error(
      '未能识别文本中的聊天记录格式。建议使用 JSON / JSONL 导出，或确保每条记录包含日期时间与发送人。',
    );
  }
}

/**
 * 统一入口：识别并解析微信、抖音、小红书各类导出记录文件，仅保留有效的双人私聊会话。
 */
export function parseExportFile(
  input: string,
  options?: {
    fileName?: string;
    fallbackPlatform?: PlatformName;
  },
): ParsedConversation[] {
  const cleaned = sanitizeExportPayload(input).trim();
  if (!cleaned) {
    throw new Error('所选文件为空，请检查导出文件是否完整。');
  }

  const inferredPlatform = inferPlatformFromName(
    options?.fileName,
    options?.fallbackPlatform,
  );
  const chats = new Map<string, MutableConversation>();

  if (looksLikeJsonLines(cleaned)) {
    parseJsonLines(cleaned, chats, inferredPlatform);
  } else if (cleaned.startsWith('{') || cleaned.startsWith('[')) {
    let root: unknown;
    try {
      root = parseJsonPreservingBigIds(cleaned);
    } catch {
      throw new Error('JSON 文件语法不完整，请确认导出任务已正常结束。');
    }
    if (isMap(root)) {
      parseJsonObject(root, chats, options?.fileName, inferredPlatform);
    } else if (Array.isArray(root)) {
      parseMessageArray(
        root,
        chats,
        options?.fileName,
        inferredPlatform ?? '小红书',
      );
    } else {
      throw new Error('文件顶层应为 JSON 对象、数组或 JSONL 行。');
    }
  } else {
    parseStructuredText(cleaned, chats, options?.fileName, inferredPlatform);
  }

  const usable: ParsedConversation[] = [];
  for (const c of chats.values()) {
    if (c.messages.length > 0 && Object.keys(c.accounts).length <= 2) {
      usable.push({
        key: sourceKey(c.platform, c.chatId, 'mapping'),
        platform: c.platform,
        chatId: c.chatId,
        name: c.name,
        sourceFormat: c.sourceFormat,
        accounts: { ...c.accounts },
        suggestedMe: c.suggestedMe,
        skipped: c.skipped,
        messages: c.messages,
      });
    }
  }

  if (usable.length === 0) {
    throw new Error('文件中没有可识别的双人私聊正文（群聊或空记录已跳过）。');
  }
  return usable;
}

/**
 * 根据用户确认的本人账号，将预览会话解析为带有准确 `speaker`（`我` / `她`）的标准消息列表。
 */
export function resolveConversationMessages(
  conv: ParsedConversation,
  selfAccount: string,
): ChatMessage[] {
  return conv.messages.map((m) => ({
    ...m,
    speaker: m.rawAccount === selfAccount ? '我' : '她',
  }));
}

/**
 * 构造手动录入或聊天长截图识别产生的单条原话记录。
 */
export function createManualMessage(
  platform: PlatformName,
  speaker: Speaker,
  text: string,
  extra?: {
    title?: string;
    url?: string;
    time?: string;
    replyToId?: string;
  },
): ChatMessage {
  const cleanTitle = extra?.title ?? '';
  const cleanUrl = extra?.url ?? firstUrl(text);
  return {
    id: uid(),
    platform,
    chatId: 'manual',
    speaker,
    rawAccount: speaker,
    time: extra?.time !== undefined ? extra.time : new Date().toISOString(),
    text,
    title: cleanTitle,
    url: cleanUrl,
    cover: '',
    isShare: Boolean(cleanUrl || cleanTitle),
    replyToId: extra?.replyToId ?? '',
  };
}

/**
 * 判断单条消息是否为无需单独消耗大模型 Token 提取的占位符、纯分享或极短寒暄。
 */
export function isNoiseForExtraction(
  message: Pick<ChatMessage, 'isShare' | 'authored' | 'text'>,
): boolean {
  if (message.isShare) return true;
  const raw = (message.authored ?? message.text).trim();
  if (!raw) return true;
  if (PURE_PLACEHOLDER_RE.test(raw)) return true;
  if (raw.length <= 6 && PURE_ACK_RE.test(raw)) return true;
  return false;
}

/**
 * 将按时间正序排列的聊天原话切分为连贯「对话幕」：
 * - 默认相邻发言间隔 > 90 分钟切分新幕，每幕最多 50 条或约 10KB 文本；
 * - 若整幕全部为纯表情/寒暄/瞬时报备噪音，自动跳过整幕以节省模型额度；
 * - 若幕内含有实质信息，则保留同幕中的寒暄或瞬时报备作为完整对话上下文。
 */
export function buildSceneWindows(
  orderedMessages: ReadonlyArray<ChatMessage>,
  options?: {
    maxMessages?: number;
    maxBytes?: number;
    maxGapMinutes?: number;
  },
): ChatMessage[][] {
  const maxMessages = options?.maxMessages ?? 50;
  const maxBytes = options?.maxBytes ?? 10240;
  const maxGapMs = (options?.maxGapMinutes ?? 90) * 60 * 1000;

  const scenes: ChatMessage[][] = [];
  let current: ChatMessage[] = [];
  let currentBytes = 0;
  let lastTimeMs: number | null = null;

  const flush = () => {
    if (current.length === 0) return;
    if (current.some((m) => !isNoiseForExtraction(m))) {
      scenes.push([...current]);
    }
    current = [];
    currentBytes = 0;
    lastTimeMs = null;
  };

  for (const m of orderedMessages) {
    const text = (m.authored ?? m.text).trim();
    if (PURE_PLACEHOLDER_RE.test(text)) continue;

    const parsedMs = m.time ? Date.parse(m.time) : Number.NaN;
    const hasValidTime = !Number.isNaN(parsedMs);
    const estimatedBytes = encodeUtf8Bytes(text).length + 48;

    const timeBreak =
      hasValidTime &&
      lastTimeMs !== null &&
      Math.abs(parsedMs - lastTimeMs) > maxGapMs;
    const sizeBreak =
      current.length > 0 &&
      (current.length >= maxMessages || currentBytes + estimatedBytes > maxBytes);

    if (timeBreak || sizeBreak) {
      flush();
    }

    current.push(m);
    currentBytes += estimatedBytes;
    if (hasValidTime) lastTimeMs = parsedMs;
  }

  flush();
  return scenes;
}
