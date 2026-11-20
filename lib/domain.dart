import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

typedef Doc = Map<String, dynamic>;
const topics = ['生日与日期', '喜好与忌口', '想做的事', '约定与承诺', '生活细节', '分享过的内容'];
const platforms = ['微信', '抖音', '小红书'];
const her = '她', me = '我';

/// 生成无个人信息的本机记录 ID。
String uid() =>
    'n${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';

/// JSON 数字 ID 原样转成字符串，空值统一留空。
String str(Object? v) => v?.toString() ?? '';

/// 仅接受可以由系统浏览器处理的网页链接。
String webUrl(Object? value) {
  final uri = Uri.tryParse(str(value));
  return uri != null &&
          ['https', 'http'].contains(uri.scheme) &&
          uri.host.isNotEmpty
      ? uri.toString()
      : '';
}

/// 从用户主动粘贴的分享文案中提取链接。
String firstUrl(String s) =>
    webUrl(RegExp(r'https?://[^\s<>“”「」，。]+').firstMatch(s)?.group(0));

/// 用内容和同秒重复序号代替导出器生成的临时行号。
String fingerprint(List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

/// 多平台的会话和长消息 ID 用无碰撞的结构编码。
String sourceKey(String platform, String chat, String raw) =>
    jsonEncode([platform, chat, raw]);

/// 缺失或错误的历史时间保持未知，不用导入日冒充。
String timeValue(Object? value) {
  if (value == null || value == '') return '';
  final raw = str(value), n = int.tryParse(raw);
  if (n != null && n > 0 && n < 9000000000000000) {
    try {
      return DateTime.fromMillisecondsSinceEpoch(
        n < 100000000000
            ? n * 1000
            : n > 100000000000000
            ? n ~/ 1000
            : n,
        isUtc: true,
      ).toIso8601String();
    } on RangeError {
      return '';
    }
  }
  return DateTime.tryParse(raw)?.toUtc().toIso8601String() ?? '';
}

/// 将 ISO 时间显示为设备本地日期。
String dateLabel(Object? v) {
  final d = DateTime.tryParse(str(v))?.toLocal();
  if (d == null) return '日期未知';
  return '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
}

/// 一个导出会话保留原始账号，确认人物后才解析“我／她”。
class Conversation {
  Conversation(this.platform, this.chat, this.name);
  final String platform, chat, name;
  final messages = <Doc>[], accounts = <String, String>{};
  final counts = <String, int>{};
  String? suggestedMe;
  int skipped = 0;
  String get key => sourceKey(platform, chat, 'mapping');

  /// 账号映射只应用于这段会话，不按昵称推断。
  List<Doc> resolve(String self) => [
    for (final m in messages)
      {...m, 'speaker': m['account'] == self ? me : her},
  ];
}

/// 识别两种公开导出格式，先按私聊会话拆分，再交给用户选择。
List<Conversation> parseExport(String input) {
  final root = jsonDecode(input.replaceFirst('\uFEFF', ''));
  if (root is! Map) throw const FormatException('文件顶层应为 JSON 对象。');
  final chats = <String, Conversation>{};
  if (root['session'] is Map && root['messages'] is List) {
    final session = root['session'] as Map, id = str(session['accountId']);
    if (id.isEmpty ||
        (session['type'] == 'group' || session['type'] == '群聊') ||
        id.endsWith('@chatroom')) {
      throw const FormatException('请选择 WeFlow 单人会话的 JSON 文件。');
    }
    final c = Conversation(
      '微信',
      id,
      str(session['displayName'] ?? session['nickname'] ?? id),
    );
    chats[id] = c;
    for (final m in root['messages'] as List) {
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
      // WeFlow 将他人的引文拼入正文；归纳时只把引用标记前的部分算作本人发言。
      final quoteStart = body.lastIndexOf('[引用 ');
      final authored =
          (m['quotedContent'] != null || m['appMsgKind'] == 'quote') &&
              quoteStart >= 0 &&
              body.endsWith(']')
          ? body.substring(0, quoteStart)
          : body;
      final url = webUrl(m['appMsgUrl'] ?? m['linkUrl'] ?? m['url']);
      _add(
        c,
        account,
        str(m['senderDisplayName']),
        m['platformMessageId'],
        m['createTime'] ?? m['formattedTime'],
        body,
        str(m['appMsgTitle'] ?? m['linkTitle']),
        url.isEmpty ? firstUrl(authored) : url,
        webUrl(m['linkThumb'] ?? m['appMsgThumbUrl']),
        str(m['replyToMessageId']),
        m['appMsgKind'] == 'link',
        authored: authored,
      );
    }
  } else if (root['chatMessages'] is List &&
      root['chatConversations'] is List) {
    final meta = {
      for (final c in root['chatConversations'] as List)
        if (c is Map) str(c['id']): c,
    };
    for (final m in root['chatMessages'] as List) {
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
        ),
      );
      if (m['type'] == 'system') {
        c.skipped++;
        continue;
      }
      final share = m['share'] is Map ? m['share'] as Map : {};
      _add(
        c,
        str(m['senderId']),
        str(m['senderName']),
        m['id'],
        m['sentAt'],
        str(m['text']),
        str(share['title']),
        webUrl(share['url']),
        webUrl(share['coverUrl']),
        str(m['replyToMessageId']),
        share.isNotEmpty || m['type'] == 'share',
      );
    }
  } else {
    throw const FormatException(
      '请选择 WeFlow 普通 JSON 或含聊天记录的 DouyinDataReview JSON。',
    );
  }
  final usable = chats.values
      .where((c) => c.messages.isNotEmpty && c.accounts.length <= 2)
      .toList();
  if (usable.isEmpty) {
    throw const FormatException('文件中没有可识别的双人私聊，请检查导出时是否选择了聊天正文。');
  }
  return usable;
}

/// 同一会话内保留重复原话及显式引用，过滤没有作者或内容的记录。
void _add(
  Conversation c,
  String account,
  String name,
  Object? rawId,
  Object? time,
  String body,
  String title,
  String url,
  String cover,
  String reply,
  bool share, {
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

/// 构造用户录入的原话；两人手记共享独立于导入会话的上下文。
Doc manualMessage(
  String platform,
  String speaker,
  String text, {
  String title = '',
  String url = '',
  String? time,
}) => {
  'id': uid(),
  'platform': platform,
  'chat': 'manual',
  'speaker': speaker,
  'account': speaker,
  'time': time ?? DateTime.now().toUtc().toIso8601String(),
  'text': text,
  'title': title,
  'url': url,
  'cover': '',
  'share': url.isNotEmpty || title.isNotEmpty,
  'reply': '',
};
