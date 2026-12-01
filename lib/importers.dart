import 'dart:convert';
import 'domain.dart';

/// 剥离导出文件中可能内嵌的超大 Base64 图像或音视频载荷，防止数万条历史导入撑爆内存。
final _inlineDataUri = RegExp(
  r'data:(image|audio|video)/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=\r\n]{64,}',
);

/// 识别纯占位符或系统提示，保留在聊天上下文中阅读，但不单独耗费模型 Token 提取。
final _purePlaceholder = RegExp(
  r'^(?:\[(?:图片|图片未下载|表情|动画表情|自定义表情|语音(?:\s*\d+\s*秒)?|视频(?:\s*\d+\s*秒)?|'
  r'系统消息|通话成功|视频通话邀请|语音通话|撤回了一条消息|拍一拍)\]|'
  r'(?:对方|你)撤回了一条消息|.*拍了拍.*)$',
);

/// 识别极短无信息量的纯应答寒暄，仅当整句无实质事实时作为噪音标记。
final _pureAck = RegExp(
  r'^(?:嗯+|哦+|噢+|好+|好的|好滴|好呀|好嘞|行|可以|ok|OK|收到|'
  r'哈+|嘿+|嘻+|呜+|啊+|呀+|草|6+|牛|'
  r'早|早安|早上好|晚安|午安|拜拜|再见|在吗|在不在|在干嘛|干嘛呢|来了|'
  r'[?？!！.。~～…、，,\s]+)$',
);

/// 一个导出会话保留原始账号，确认人物与本人账号后解析“我／她”。
class Conversation {
  Conversation(this.platform, this.chat, this.name, {this.sourceFormat = ''});
  final String platform, chat, name, sourceFormat;
  final messages = <Doc>[], accounts = <String, String>{};
  final counts = <String, int>{};
  String? suggestedMe;
  int skipped = 0;

  /// 会话绑定主键，跨重导保持稳定。
  String get key => sourceKey(platform, chat, 'mapping');

  /// 账号映射只应用于这段会话，不按昵称猜测身份。
  List<Doc> resolve(String self) => [
    for (final m in messages)
      {...m, 'speaker': m['account'] == self ? me : her},
  ];
}

/// 将原始文件文本中的大块内嵌媒体替换为可读占位符。
String sanitizeExportPayload(String raw) => raw
    .replaceFirst('\uFEFF', '')
    .replaceAllMapped(_inlineDataUri, (m) => m[1] == 'image' ? '[图片]' : '[媒体]');

/// 识别微信（Moect / WeFlow）、抖音（ChatLab / DouyinDataReview）、小红书（JSON / TXT）导出记录。
List<Conversation> parseExport(
  String input, {
  String? fileName,
  String? fallbackPlatform,
}) {
  final cleaned = sanitizeExportPayload(input).trim();
  if (cleaned.isEmpty) {
    throw const FormatException('所选文件为空，请检查导出文件是否完整。');
  }
  final inferredPlatform = _inferPlatformFromName(fileName, fallbackPlatform);
  final chats = <String, Conversation>{};

  if (_looksLikeJsonLines(cleaned)) {
    _parseJsonLines(cleaned, chats, inferredPlatform);
  } else if (cleaned.startsWith('{') || cleaned.startsWith('[')) {
    final Object? root;
    try {
      root = jsonDecode(cleaned);
    } on FormatException {
      throw const FormatException('JSON 文件语法不完整，请确认导出任务已正常结束。');
    }
    if (root is Map) {
      _parseJsonObject(root, chats, fileName, inferredPlatform);
    } else if (root is List) {
      _parseMessageArray(root, chats, fileName, inferredPlatform ?? '小红书');
    } else {
      throw const FormatException('文件顶层应为 JSON 对象、数组或 JSONL 行。');
    }
  } else {
    _parseStructuredText(cleaned, chats, fileName, inferredPlatform);
  }

  final usable = chats.values
      .where((c) => c.messages.isNotEmpty && c.accounts.length <= 2)
      .toList();
  if (usable.isEmpty) {
    throw const FormatException('文件中没有可识别的双人私聊正文（群聊或空记录已跳过）。');
  }
  return usable;
}

/// 根据文件名关键字辅助推断导出平台。
String? _inferPlatformFromName(String? fileName, String? fallback) {
  final lower = str(fileName).toLowerCase();
  if (lower.contains('moect') || lower.contains('wechat') || lower.contains('微信')) {
    return '微信';
  }
  if (lower.contains('douyin') || lower.contains('抖音')) return '抖音';
  if (lower.contains('xhs') ||
      lower.contains('xiaohongshu') ||
      lower.contains('小红书')) {
    return '小红书';
  }
  return platforms.contains(fallback) ? fallback : null;
}

/// 将外部工具平台标识规范化为应用三大平台名称。
String _normalizePlatform(Object? raw, {String fallback = '微信'}) {
  final v = str(raw).trim().toLowerCase();
  if (v.contains('douyin') || v.contains('tiktok') || v.contains('抖音')) {
    return '抖音';
  }
  if (v.contains('xiaohongshu') ||
      v.contains('xhs') ||
      v.contains('redbook') ||
      v.contains('小红书')) {
    return '小红书';
  }
  if (v.contains('wechat') ||
      v.contains('weixin') ||
      v.contains('moect') ||
      v.contains('weflow') ||
      v.contains('微信')) {
    return '微信';
  }
  return platforms.contains(fallback) ? fallback : '微信';
}

/// 判断文本是否为每行一个独立 JSON 对象的 JSONL 流（Moect 或 ChatLab JSONL）。
bool _looksLikeJsonLines(String text) {
  if (!text.startsWith('{')) return false;
  final nl = text.indexOf('\n');
  if (nl < 0) return false;
  final firstLine = text.substring(0, nl).trim();
  if (!firstLine.endsWith('}')) return false;
  try {
    final firstObj = jsonDecode(firstLine);
    if (firstObj is! Map) return false;
    // 若全文只有一行则是普通单行 JSON；若第二条非空行也是 `{` 开头则是 JSONL。
    for (final line in const LineSplitter().convert(text.substring(nl + 1))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      return trimmed.startsWith('{') && trimmed.endsWith('}');
    }
    return false;
  } on FormatException {
    return false;
  }
}

/// 解析 JSONL 流式文件（兼容微信 Moect `.jsonl` 与抖音/通用 ChatLab `.jsonl`）。
void _parseJsonLines(
  String text,
  Map<String, Conversation> chats,
  String? fallbackPlatform,
) {
  Map? moectMeta;
  Map? chatlabMeta;
  final memberNames = <String, String>{};
  final pendingRows = <Map>[];

  for (final rawLine in const LineSplitter().convert(text)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (decoded is! Map) continue;
    if (decoded['metadata'] is Map && decoded.length == 1) {
      moectMeta = decoded['metadata'] as Map;
      continue;
    }
    if (decoded['_type'] == 'header' || decoded['chatlab'] is Map) {
      if (decoded['meta'] is Map) chatlabMeta = decoded['meta'] as Map;
      continue;
    }
    if (decoded['_type'] == 'member') {
      final pid = str(decoded['platformId'] ?? decoded['id']);
      final pname = str(decoded['accountName'] ?? decoded['name']);
      if (pid.isNotEmpty && pname.isNotEmpty) memberNames[pid] = pname;
      continue;
    }
    pendingRows.add(decoded);
  }

  if (moectMeta != null ||
      pendingRows.any(
        (r) => r.containsKey('is_sender') || r.containsKey('sender_wxid'),
      )) {
    _consumeMoect(moectMeta ?? const {}, pendingRows, chats);
    return;
  }
  if (chatlabMeta != null ||
      pendingRows.any(
        (r) =>
            r['_type'] == 'message' || r.containsKey('platformMessageId'),
      )) {
    _consumeChatLab(
      chatlabMeta ?? const {},
      memberNames,
      pendingRows,
      chats,
      fallbackPlatform ?? '抖音',
    );
    return;
  }
  _parseMessageArray(pendingRows, chats, null, fallbackPlatform ?? '小红书');
}

/// 按顶层字段分发各类 JSON 对象（Moect、ChatLab、WeFlow、DouyinDataReview、小红书脚本）。
void _parseJsonObject(
  Map root,
  Map<String, Conversation> chats,
  String? fileName,
  String? fallbackPlatform,
) {
  // 1. 微信 Moect JSON: {"metadata": {...}, "messages": [...], "count": N}
  if (root['metadata'] is Map && root['messages'] is List) {
    final meta = root['metadata'] as Map;
    if (str(meta['application']).toLowerCase().contains('moect') ||
        (root['messages'] as List).any(
          (m) =>
              m is Map &&
              (m.containsKey('is_sender') || m.containsKey('sender_wxid')),
        )) {
      _consumeMoect(meta, root['messages'] as List, chats);
      return;
    }
  }

  // 2. ChatLab v0.0.2 JSON (douyin-chat-export 等): {"chatlab": {...}, "meta": {...}, "messages": [...]}
  if (root['chatlab'] is Map) {
    final sessionBlock = root['session'] is Map ? root['session'] as Map : null;
    final meta = root['meta'] is Map
        ? root['meta'] as Map
        : (sessionBlock ?? const {});
    final rawMembers =
        (root['members'] as List?) ?? (sessionBlock?['members'] as List?) ?? const [];
    final memberNames = <String, String>{
      for (final m in rawMembers)
        if (m is Map && str(m['platformId'] ?? m['id']).isNotEmpty)
          str(m['platformId'] ?? m['id']): str(m['accountName'] ?? m['name']),
    };
    final msgs =
        (root['messages'] as List?) ?? (sessionBlock?['messages'] as List?) ?? const [];
    _consumeChatLab(
      meta,
      memberNames,
      msgs,
      chats,
      fallbackPlatform ?? '抖音',
    );
    return;
  }

  // 3. 微信 WeFlow JSON: {"session": {...}, "messages": [...]}
  if (root['session'] is Map && root['messages'] is List) {
    _consumeWeFlow(root['session'] as Map, root['messages'] as List, chats);
    return;
  }

  // 4. 抖音 DouyinDataReview JSON: {"chatConversations": [...], "chatMessages": [...]}
  if (root['chatMessages'] is List && root['chatConversations'] is List) {
    _consumeDouyinDataReview(
      root['chatConversations'] as List,
      root['chatMessages'] as List,
      chats,
    );
    return;
  }

  // 5. 小红书 / 通用单会话私信导出对象: {"messages" | "items" | "records": [...]}
  final listCandidate = root['messages'] ?? root['items'] ?? root['records'];
  if (listCandidate is List) {
    final platform = _normalizePlatform(
      root['platform'] ?? root['app'] ?? root['source'],
      fallback: fallbackPlatform ?? '小红书',
    );
    final contact = root['contact'] is Map ? root['contact'] as Map : const {};
    final chatId = str(
      root['conversationId'] ??
          root['chatId'] ??
          contact['id'] ??
          contact['userId'] ??
          fileName ??
          'dm',
    );
    final chatName = str(
      root['conversationName'] ??
          root['title'] ??
          contact['nickname'] ??
          contact['name'] ??
          chatId,
    );
    _parseMessageArray(
      listCandidate,
      chats,
      fileName,
      platform,
      explicitChatId: chatId,
      explicitChatName: chatName,
      ownerId: str(root['ownerId'] ?? root['selfId']),
    );
    return;
  }

  throw const FormatException(
    '暂未识别该 JSON 结构。请使用微信 Moect / WeFlow、抖音 douyin-chat-export / DouyinDataReview 或小红书私信导出文件。',
  );
}

/// 解析微信 Moect 导出的会话与消息（兼容 JSON 与 JSONL，自动提取本人身份、引用与合并转发）。
void _consumeMoect(
  Map meta,
  List rawMessages,
  Map<String, Conversation> chats,
) {
  if (meta['forward'] == true) {
    throw const FormatException('这是合并转发的子记录文件，请选择主聊天导出文件。');
  }
  final sessionId = str(
    meta['session'] ??
        (rawMessages.firstOrNull is Map
            ? (rawMessages.first as Map)['session']
            : ''),
  );
  final id = sessionId.isEmpty ? 'moect-session' : sessionId;
  if (id.endsWith('@chatroom')) {
    throw const FormatException('所选文件为微信群聊记录，请导出与她的单人私聊文件。');
  }
  final name = str(meta['name']).isEmpty ? id : str(meta['name']);
  final c = chats.putIfAbsent(
    id,
    () => Conversation('微信', id, name, sourceFormat: 'Moect'),
  );

  for (final item in rawMessages) {
    if (item is! Map) throw const FormatException('Moect 消息行格式错误。');
    final kind = str(item['kind']).toLowerCase();
    final typeCode = item['type'];
    if (kind == 'system' || typeCode == 10000) {
      c.skipped++;
      continue;
    }
    final isSender = item['is_sender'] == true || item['isSend'] == 1;
    final wxid = str(item['sender_wxid']);
    final account = wxid.isNotEmpty ? wxid : (isSender ? '@self' : id);
    if (isSender) c.suggestedMe = account;

    final senderName = str(item['sender']).isNotEmpty
        ? str(item['sender'])
        : (isSender ? '我' : name);

    final rawText = str(item['text']);
    final extra = item['extra'] is Map ? item['extra'] as Map : const {};
    final isShare =
        kind == 'link' ||
        kind == 'miniprogram' ||
        str(extra['url']).startsWith('http');
    final url = webUrl(extra['url']);
    final desc = str(extra['description']).trim();

    // 合并转发保留内部前几条摘要以便上下文阅读，但标记 authored 为空避免把他人转发当本人陈述。
    var displayBody = rawText;
    String? authored = rawText;
    if (item['forward'] is Map) {
      final fwd = item['forward'] as Map;
      final fwdTitle = str(fwd['title']).isEmpty
          ? '转发的聊天记录'
          : str(fwd['title']);
      final children = (fwd['messages'] as List?) ??
          (fwd['preview'] as List?) ??
          const [];
      final previewLines = <String>['【$fwdTitle】'];
      for (final child in children.take(6)) {
        if (child is Map) {
          final who = str(child['sender']);
          final body = str(child['text']);
          if (body.isNotEmpty) previewLines.add('$who: $body');
        }
      }
      displayBody = previewLines.join('\n');
      authored = '';
    } else if (isShare && desc.isNotEmpty && !displayBody.contains(desc)) {
      displayBody = displayBody.isEmpty ? desc : '$displayBody\n$desc';
    }

    // Moect 的 quote 是结构化子对象，保留展示引文并让 AI 仅归纳发件人自己写的 rawText。
    var replyRawId = '';
    if (item['quote'] is Map) {
      final q = item['quote'] as Map;
      replyRawId = str(q['server_id']);
      final qSender = str(q['sender']);
      final qText = str(q['text']).trim();
      if (qText.isNotEmpty) {
        displayBody =
            '$rawText\n[引用 ${qSender.isEmpty ? '' : '$qSender: '}$qText]';
      }
    }

    _addMessage(
      c,
      account: account,
      name: senderName,
      rawId: item['server_id'] ?? item['local_id'],
      time: item['create_time'] ?? item['time_str'],
      body: displayBody,
      title: isShare ? rawText : '',
      url: url.isEmpty ? firstUrl(rawText) : url,
      cover: '',
      reply: replyRawId,
      share: isShare,
      authored: authored,
    );
  }
}

/// 解析 ChatLab v0.0.2 标准格式（抖音 `douyin-chat-export` 及兼容工具导出的 JSON / JSONL）。
void _consumeChatLab(
  Map meta,
  Map<String, String> memberNames,
  List rawMessages,
  Map<String, Conversation> chats,
  String fallbackPlatform,
) {
  if (meta['type'] == 'group' || str(meta['groupId']).isNotEmpty) {
    throw const FormatException('所选 ChatLab 文件为群聊记录，请选择双人私聊导出文件。');
  }
  final platform = _normalizePlatform(
    meta['platform'],
    fallback: fallbackPlatform,
  );
  final rawName = str(meta['name'] ?? meta['title']).trim();
  // douyin-chat-export 私聊默认命名为“与XXX的对话”，提取纯净昵称作为会话标题。
  final cleanName = RegExp(r'^与(.+)的对话$').firstMatch(rawName)?.group(1) ??
      (rawName.isEmpty ? '$platform私聊' : rawName);
  final ownerId = str(meta['ownerId']).trim();
  final chatId = str(meta['id'] ?? meta['convId']).isNotEmpty
      ? str(meta['id'] ?? meta['convId'])
      : 'chatlab-$cleanName';

  final c = chats.putIfAbsent(
    chatId,
    () => Conversation(platform, chatId, cleanName, sourceFormat: 'ChatLab'),
  );
  if (ownerId.isNotEmpty) c.suggestedMe = ownerId;

  // 建立消息 ID 索引，兼容 douyin-chat-export 中 `srv_<server_id>` 与 `msg_id` 的引用映射。
  final idLookup = <String, String>{};
  for (final item in rawMessages) {
    if (item is Map) {
      final pid = str(item['platformMessageId'] ?? item['id']);
      if (pid.isNotEmpty) {
        idLookup[pid] = pid;
        idLookup['srv_$pid'] = pid;
      }
    }
  }

  for (final item in rawMessages) {
    if (item is! Map) continue;
    String senderId = '';
    String senderName = '';
    if (item['sender'] is Map) {
      final s = item['sender'] as Map;
      senderId = str(s['id'] ?? s['uid']);
      senderName = str(s['name'] ?? s['nickname']);
    } else {
      senderId = str(item['sender'] ?? item['senderId']);
      senderName = str(item['accountName'] ?? item['senderName']);
    }
    if (senderName.isEmpty) senderName = memberNames[senderId] ?? senderId;
    if (ownerId.isNotEmpty && senderId == ownerId) c.suggestedMe = senderId;

    final typeVal = item['type'];
    final content = str(item['content']).trim();
    if (typeVal == 'system' || content.startsWith('[系统]')) {
      c.skipped++;
      continue;
    }

    var title = '';
    var url = '';
    var isShare = typeVal == 24 || typeVal == 'share';
    String? authored;
    // 解析 douyin-chat-export 规范化的 "[分享视频] 标题 | @作者 | https://..." 结构。
    if (content.startsWith('[分享视频]') || content.startsWith('[分享商品]')) {
      isShare = true;
      final lines = content.split('\n');
      final header = lines.first
          .replaceFirst(RegExp(r'^\[分享(?:视频|商品)\]\s*'), '')
          .trim();
      final parts = header.split(' | ').map((s) => s.trim()).toList();
      url = firstUrl(header);
      title = parts.where((p) => !p.startsWith('http')).join(' · ');
      if (lines.length > 1) {
        final commentLine = lines.sublist(1).join('\n').trim();
        final colon = commentLine.indexOf(': ');
        authored = colon >= 0 ? commentLine.substring(colon + 2) : commentLine;
      } else {
        authored = '';
      }
    } else if (content.contains('\n[引用视频] ')) {
      final idx = content.indexOf('\n[引用视频] ');
      authored = content.substring(0, idx).trim();
      url = firstUrl(content.substring(idx + 1));
    }

    var rawReply = str(item['replyToMessageId']);
    if (rawReply.isEmpty && item['replyTo'] is Map) {
      rawReply = str((item['replyTo'] as Map)['replyTo']);
    }
    if (rawReply.isEmpty && item['metadata'] is Map) {
      rawReply = str((item['metadata'] as Map)['replyTo']);
    }
    final mappedReply = idLookup[rawReply] ??
        (rawReply.startsWith('srv_') ? rawReply.substring(4) : rawReply);

    _addMessage(
      c,
      account: senderId,
      name: senderName,
      rawId: item['platformMessageId'] ?? item['messageId'] ?? item['id'],
      time: item['timestamp'] ?? item['time'],
      body: content,
      title: title,
      url: url.isEmpty ? firstUrl(content) : url,
      cover: '',
      reply: mappedReply,
      share: isShare,
      authored: authored,
    );
  }
}

/// 兼容微信 WeFlow 单会话 JSON 导出。
void _consumeWeFlow(
  Map session,
  List rawMessages,
  Map<String, Conversation> chats,
) {
  final id = str(session['accountId']);
  if (id.isEmpty ||
      (session['type'] == 'group' || session['type'] == '群聊') ||
      id.endsWith('@chatroom')) {
    throw const FormatException('请选择单人私聊会话的导出文件。');
  }
  final c = Conversation(
    '微信',
    id,
    str(session['displayName'] ?? session['nickname'] ?? id),
    sourceFormat: 'WeFlow',
  );
  chats[id] = c;
  for (final m in rawMessages) {
    if (m is! Map) throw const FormatException('消息行格式错误。');
    final account = str(m['senderUsername']).isNotEmpty
        ? str(m['senderUsername'])
        : m['isSend'] == 1
        ? '@self'
        : m['isSend'] == 0
        ? id
        : '';
    if (m['isSend'] == 1) c.suggestedMe = account;
    final body = str(m['content']);
    // WeFlow 将他人的引文拼入正文末尾；归纳时只把引用标记前的部分算作本人发言。
    final quoteStart = body.lastIndexOf('[引用 ');
    final authored =
        (m['quotedContent'] != null || m['appMsgKind'] == 'quote') &&
            quoteStart >= 0 &&
            body.endsWith(']')
        ? body.substring(0, quoteStart)
        : body;
    final url = webUrl(m['appMsgUrl'] ?? m['linkUrl'] ?? m['url']);
    _addMessage(
      c,
      account: account,
      name: str(m['senderDisplayName']),
      rawId: m['platformMessageId'],
      time: m['createTime'] ?? m['formattedTime'],
      body: body,
      title: str(m['appMsgTitle'] ?? m['linkTitle']),
      url: url.isEmpty ? firstUrl(authored) : url,
      cover: webUrl(m['linkThumb'] ?? m['appMsgThumbUrl']),
      reply: str(m['replyToMessageId']),
      share: m['appMsgKind'] == 'link',
      authored: authored,
    );
  }
}

/// 兼容抖音 DouyinDataReview 多会话 JSON 导出。
void _consumeDouyinDataReview(
  List rawConversations,
  List rawMessages,
  Map<String, Conversation> chats,
) {
  final meta = {
    for (final c in rawConversations)
      if (c is Map) str(c['id']): c,
  };
  for (final m in rawMessages) {
    if (m is! Map) throw const FormatException('消息行格式错误。');
    final id = str(m['conversationId']), info = meta[id];
    if (id.isEmpty ||
        m['conversationType'] == 'group' ||
        info?['kind'] == 'group') {
      continue;
    }
    final c = chats.putIfAbsent(
      id,
      () => Conversation(
        '抖音',
        id,
        str(info?['name'] ?? m['conversationName'] ?? id),
        sourceFormat: 'DouyinDataReview',
      ),
    );
    if (m['type'] == 'system') {
      c.skipped++;
      continue;
    }
    final share = m['share'] is Map ? m['share'] as Map : const {};
    _addMessage(
      c,
      account: str(m['senderId']),
      name: str(m['senderName']),
      rawId: m['id'],
      time: m['sentAt'],
      body: str(m['text']),
      title: str(share['title']),
      url: webUrl(share['url']),
      cover: webUrl(share['coverUrl']),
      reply: str(m['replyToMessageId']),
      share: share.isNotEmpty || m['type'] == 'share',
    );
  }
}

/// 解析小红书私信导出脚本（如 Xiaohongshu DM Exporter）或通用单会话 JSON 消息数组。
void _parseMessageArray(
  List items,
  Map<String, Conversation> chats,
  String? fileName,
  String platform, {
  String? explicitChatId,
  String? explicitChatName,
  String ownerId = '',
}) {
  final chatId = str(explicitChatId).isEmpty
      ? 'dm-${fileName ?? platform}'
      : str(explicitChatId);
  final chatName = str(explicitChatName).isEmpty
      ? (fileName?.replaceFirst(RegExp(r'\.[^.]+$'), '') ?? '$platform私信')
      : str(explicitChatName);
  final c = chats.putIfAbsent(
    chatId,
    () => Conversation(platform, chatId, chatName, sourceFormat: 'JSON'),
  );
  if (ownerId.isNotEmpty) c.suggestedMe = ownerId;

  for (final item in items) {
    if (item is! Map) continue;
    final isMe =
        item['isMe'] == true ||
        item['isSelf'] == true ||
        item['is_sender'] == true ||
        item['isSend'] == 1 ||
        item['direction'] == 'out' ||
        item['side'] == 'right';
    final rawSender = item['sender'] is Map
        ? str((item['sender'] as Map)['id'] ?? (item['sender'] as Map)['name'])
        : str(
            item['senderId'] ??
                item['userId'] ??
                item['sender'] ??
                item['nickname'] ??
                item['author'],
          );
    final senderName = item['sender'] is Map
        ? str((item['sender'] as Map)['name'] ?? rawSender)
        : str(item['senderName'] ?? item['nickname'] ?? rawSender);
    final account = rawSender.isNotEmpty
        ? rawSender
        : (isMe ? '@self' : '@peer');
    if (isMe) c.suggestedMe = account;

    final body = str(item['content'] ?? item['text'] ?? item['message']);
    final url = webUrl(
      item['noteUrl'] ?? item['shareUrl'] ?? item['url'] ?? firstUrl(body),
    );
    final title = str(item['noteTitle'] ?? item['title']);
    final isShare =
        item['type'] == 'share' ||
        item['type'] == 'note' ||
        title.isNotEmpty ||
        url.contains('xiaohongshu.com') ||
        url.contains('xhslink.com');

    _addMessage(
      c,
      account: account,
      name: senderName.isEmpty ? (isMe ? '我' : chatName) : senderName,
      rawId: item['id'] ?? item['msgId'] ?? item['messageId'],
      time: item['timestamp'] ?? item['time'] ?? item['createdAt'],
      body: body,
      title: title,
      url: url,
      cover: webUrl(item['cover'] ?? item['coverUrl']),
      reply: str(item['replyTo'] ?? item['replyToMessageId']),
      share: isShare,
    );
  }
}

/// 解析标准聊天记录 TXT（支持 `[YYYY-MM-DD HH:mm:ss] 昵称\n正文` 及 `YYYY-MM-DD HH:mm 昵称: 正文`）。
void _parseStructuredText(
  String text,
  Map<String, Conversation> chats,
  String? fileName,
  String? fallbackPlatform,
) {
  final headerBracket = RegExp(
    r'^\[(\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{2}(?::\d{2})?)\]\s+(.+?)(?:[:：]\s*(.*))?$',
  );
  final headerPlain = RegExp(
    r'^(\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{2}(?::\d{2})?)\s+([^:：\s]{1,32})(?:[:：]\s*(.*))?$',
  );

  var platform = fallbackPlatform ?? '小红书';
  final headSample = text.substring(0, text.length > 200 ? 200 : text.length);
  if (headSample.contains('由 Moect 导出') || headSample.contains('微信')) {
    platform = '微信';
  } else if (headSample.contains('抖音')) {
    platform = '抖音';
  } else if (headSample.contains('小红书')) {
    platform = '小红书';
  }

  final cleanTitle =
      fileName?.replaceFirst(RegExp(r'\.[^.]+$'), '').trim() ?? '';
  final chatName = cleanTitle.isEmpty ? '$platform聊天记录' : cleanTitle;
  final chatId = 'txt-$chatName';
  final c = Conversation(platform, chatId, chatName, sourceFormat: 'TXT');

  String? curSender;
  String? curTime;
  final curLines = <String>[];

  void flush() {
    if (curSender == null) return;
    final body = curLines.join('\n').trim();
    if (body.isNotEmpty) {
      if (curSender == '我' || curSender == '本人') c.suggestedMe = curSender;
      final url = firstUrl(body);
      _addMessage(
        c,
        account: curSender!,
        name: curSender!,
        rawId: null,
        time: curTime,
        body: body,
        title: '',
        url: url,
        cover: '',
        reply: '',
        share: url.isNotEmpty,
      );
    }
    curLines.clear();
  }

  for (final rawLine in const LineSplitter().convert(text)) {
    final m1 = headerBracket.firstMatch(rawLine.trimRight());
    final m2 = m1 == null ? headerPlain.firstMatch(rawLine.trimRight()) : null;
    final match = m1 ?? m2;
    if (match != null) {
      flush();
      curTime = match[1];
      curSender = match[2]!.trim();
      final inlineBody = match[3]?.trim() ?? '';
      if (inlineBody.isNotEmpty) curLines.add(inlineBody);
    } else if (curSender != null) {
      curLines.add(rawLine);
    }
  }
  flush();

  if (c.messages.isEmpty) {
    throw const FormatException(
      '未能识别文本中的聊天记录格式。建议使用 JSON / JSONL 导出，或确保每条记录包含日期时间与发送人。',
    );
  }
  chats[chatId] = c;
}

/// 同一会话内保留重复原话及显式引用，过滤没有作者或有效内容的记录。
void _addMessage(
  Conversation c, {
  required String account,
  required String name,
  required Object? rawId,
  required Object? time,
  required String body,
  required String title,
  required String url,
  required String cover,
  required String reply,
  required bool share,
  String? authored,
}) {
  if (account.isEmpty ||
      (body.trim().isEmpty && title.isEmpty && url.isEmpty)) {
    c.skipped++;
    return;
  }
  c.accounts[account] = name.isEmpty ? account : name;
  final date = timeValue(time), raw = str(rawId);
  final digest = fingerprint([account, date, body, title, url]);
  final ordinal = c.counts.update(digest, (v) => v + 1, ifAbsent: () => 0);
  c.messages.add({
    'id': sourceKey(
      c.platform,
      c.chat,
      raw.isEmpty ? 'fallback-$digest-$ordinal' : raw,
    ),
    'chat': c.chat,
    'platform': c.platform,
    'account': account,
    'time': date,
    'text': body,
    if (authored != null && authored != body) 'authored': authored,
    'title': title,
    'url': url,
    'cover': cover,
    'share': share || url.isNotEmpty,
    'reply': reply.isEmpty ? '' : sourceKey(c.platform, c.chat, reply),
  });
}

/// 判断单条原话是否为无需耗费大模型单独提取的纯占位符、分享卡片或单字寒暄。
bool isNoiseForExtraction(Doc message) {
  if (message['share'] == true) return true;
  final raw = str(message['authored'] ?? message['text']).trim();
  if (raw.isEmpty) return true;
  if (_purePlaceholder.hasMatch(raw)) return true;
  if (raw.length <= 6 && _pureAck.hasMatch(raw)) return true;
  return false;
}

/// 将大批量聊天记录按连续时间窗（默认间隔 > 90 分钟切幕、每幕最多 50 条或 10KB）划分为连贯对话幕。
/// 全噪音幕自动跳过，有实质内容的幕保留其中的短应答以维持对话上下文连贯。
List<List<Doc>> buildSceneWindows(
  List<Doc> orderedMessages, {
  int maxMessages = 50,
  int maxBytes = 10240,
  Duration maxGap = const Duration(minutes: 90),
}) {
  final scenes = <List<Doc>>[];
  var current = <Doc>[];
  var currentBytes = 0;
  DateTime? lastTime;

  void flush() {
    if (current.isEmpty) return;
    // 只有包含至少一条非噪音实质发言的对话幕才送交大模型提取。
    if (current.any((m) => !isNoiseForExtraction(m))) {
      scenes.add(List.unmodifiable(current));
    }
    current = <Doc>[];
    currentBytes = 0;
    lastTime = null;
  }

  for (final m in orderedMessages) {
    // 过滤纯图片/纯系统占位，避免在长对话幕中占据无意义的上下文窗口。
    final text = str(m['authored'] ?? m['text']).trim();
    if (_purePlaceholder.hasMatch(text)) continue;

    final t = DateTime.tryParse(str(m['time']));
    final estimated = utf8.encode(text).length + 48;
    final timeBreak =
        t != null && lastTime != null && t.difference(lastTime!).abs() > maxGap;
    final sizeBreak =
        current.isNotEmpty &&
        (current.length >= maxMessages || currentBytes + estimated > maxBytes);

    if (timeBreak || sizeBreak) {
      flush();
    }
    current.add(m);
    currentBytes += estimated;
    if (t != null) lastTime = t;
  }
  flush();
  return scenes;
}
