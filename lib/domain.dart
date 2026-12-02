import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

export 'importers.dart';

typedef Doc = Map<String, dynamic>;

const platforms = ['微信', '抖音', '小红书'];
const her = '她', me = '我';

/// 旧版 6 分类常量保留用于测试辅助与旧库平滑迁移映射。
const topics = ['生日与日期', '喜好与忌口', '想做的事', '约定与承诺', '生活细节', '分享过的内容'];

/// 人物活文档板块渲染形态，决定首页采用键值列表、双栏表格、勾选清单或折叠区。
enum SectionLayout { kv, table, checklist, guide, events, shares }

/// 对齐并扩展《女朋友.md》的人物档案结构化板块定义。
enum ProfileSection {
  profile(
    '个人简介',
    SectionLayout.kv,
    [
      '姓名',
      '昵称',
      '电话',
      '住址',
      '社交账号',
      '性格',
      '星座或MBTI',
      '出生与属相',
      '老家',
      '身高体重',
      '穿戴尺码',
      '手机设备',
      '工作职业',
      '大学专业',
      '会的技能',
      '密码备忘',
    ],
  ),
  likes(
    '喜好',
    SectionLayout.table,
    ['花', '食物', '口味', '奶茶', '星巴克', '火锅', '巧克力', '颜色', '游戏', '明星', 'IP及周边'],
  ),
  dislikes(
    '不喜欢',
    SectionLayout.table,
    ['食物', '味道', '体质忌口', '讨厌的事物'],
  ),
  taboos(
    '雷点',
    SectionLayout.table,
    ['家暴', '骗人', '言语禁忌', '行为红线', '过往敏感点'],
  ),
  todos(
    '需要改进的点',
    SectionLayout.checklist,
    ['沟通方式', '情绪回应', '待兑现承诺', '日常习惯'],
  ),
  guide(
    '相处原则与哄人指南',
    SectionLayout.guide,
    ['哄她流程', '吵架与情绪原则', '复盘时机', '安全感细节'],
  ),
  dates(
    '重要日子与纪念日',
    SectionLayout.table,
    ['她的生日', '在一起纪念日', '初次见面', '重要节点'],
  ),
  wishes(
    '心愿单与想一起做的事',
    SectionLayout.checklist,
    ['想去的旅行地', '想吃的店', '想要的礼物', '共同计划'],
  ),
  circle(
    '重要的人与社交圈',
    SectionLayout.table,
    ['闺蜜好友', '家人亲属', '同事同学', '宠物'],
  ),
  health(
    '健康与经期记录',
    SectionLayout.events,
    ['经期', '感冒', '痛经', '头痛', '发烧', '过敏'],
  ),
  shares(
    '分享过的内容',
    SectionLayout.shares,
    ['分享'],
  );

  const ProfileSection(this.title, this.layout, this.suggestedSlots);
  final String title;
  final SectionLayout layout;
  final List<String> suggestedSlots;

  /// 按持久化键名或显示标题解析板块。
  static ProfileSection? byKey(Object? raw) {
    final name = str(raw).trim();
    for (final s in values) {
      if (s.name == name || s.title == name) return s;
    }
    return null;
  }
}

/// 可由 AI 自动提取及人工录入的主档案板块（不含仅由链接消息生成的分享区）。
const extractableSections = [
  ProfileSection.profile,
  ProfileSection.likes,
  ProfileSection.dislikes,
  ProfileSection.taboos,
  ProfileSection.todos,
  ProfileSection.guide,
  ProfileSection.dates,
  ProfileSection.wishes,
  ProfileSection.circle,
  ProfileSection.health,
];

/// 主文档流直接平铺展示的核心板块（健康与分享默认置于底部折叠附属区）。
const primaryDocumentSections = [
  ProfileSection.profile,
  ProfileSection.likes,
  ProfileSection.dislikes,
  ProfileSection.taboos,
  ProfileSection.dates,
  ProfileSection.circle,
  ProfileSection.todos,
  ProfileSection.wishes,
  ProfileSection.guide,
];

/// 严格限定只记录「她」本人事实的专属画像板块，绝不收录「我」自身的背景、喜恶、社交圈或生病症状。
const herExclusiveSections = {
  ProfileSection.profile,
  ProfileSection.likes,
  ProfileSection.dislikes,
  ProfileSection.taboos,
  ProfileSection.circle,
  ProfileSection.health,
};

/// 记忆事实指向的真实主体枚举：`her` 为她本人，`us` 为双方相处与自我改进，`me` 为男方自身，`other` 为无关外人。
const memoryTargets = ['her', 'us', 'me', 'other'];

/// 校验记忆条目是否符合人物档案的主体归属边界，兜底过滤误归入她专属板块的「我」自述信息。
bool isHerValidMemory(Doc memory) {
  final sec = sectionOf(memory);
  if (!herExclusiveSections.contains(sec)) return true;
  if (memory['manual'] == true) return true;
  final about = str(memory['about']);
  if (about == 'me' || about == 'other') return false;
  if (about == 'her') return true;
  // 兼容未携带 about 字段的历史记录：在她的专属板块中，speaker 为「我」代表男方自述被误提，必须排除。
  return memory['speaker'] != me;
}

/// 将旧版 6 分类及正负向语义无损映射到新版活文档板块，保障旧库与旧测试兼容。
ProfileSection resolveSection({
  Object? section,
  Object? legacyTopic,
  String slot = '',
  String summary = '',
  String kind = 'fact',
  String speaker = her,
}) {
  if (['period', 'illness', 'symptom'].contains(kind)) {
    return ProfileSection.health;
  }
  final explicit = ProfileSection.byKey(section);
  if (explicit != null) return explicit;

  final topic = str(legacyTopic).trim();
  final combined = '$slot $summary';
  if (topic == topics[5]) return ProfileSection.shares;
  if (topic == topics[0]) return ProfileSection.dates;
  if (topic == topics[2]) return ProfileSection.wishes;
  if (topic == topics[3]) return ProfileSection.todos;
  if (topic == topics[1]) {
    if (RegExp(r'雷点|禁忌|红线|绝不能|千万别').hasMatch(combined)) {
      return ProfileSection.taboos;
    }
    if (RegExp(
      r'不吃|不喜欢|不爱|讨厌|忌口|过敏|不耐受|不能吃|怕腥|受不了',
    ).hasMatch(combined)) {
      return ProfileSection.dislikes;
    }
    return ProfileSection.likes;
  }
  if (RegExp(r'闺蜜|朋友|发小|室友|同事|爸|妈|姐|妹|弟|哥|宠物|猫|狗').hasMatch(slot)) {
    return ProfileSection.circle;
  }
  if (RegExp(r'哄|吵架|复盘|冷战|情绪').hasMatch(combined)) {
    return ProfileSection.guide;
  }
  if (speaker == me && RegExp(r'少|不要|记得|承诺|答应|欠|改').hasMatch(combined)) {
    return ProfileSection.todos;
  }
  return ProfileSection.profile;
}

/// 将板块逆向映射为最接近的旧版分类名，用于保留双向可读性。
String legacyTopicForSection(ProfileSection section) => switch (section) {
  ProfileSection.dates => topics[0],
  ProfileSection.likes ||
  ProfileSection.dislikes ||
  ProfileSection.taboos => topics[1],
  ProfileSection.wishes => topics[2],
  ProfileSection.todos || ProfileSection.guide => topics[3],
  ProfileSection.shares => topics[5],
  ProfileSection.profile ||
  ProfileSection.circle ||
  ProfileSection.health => topics[4],
};

/// 读取记忆条目所属的新版活文档板块。
ProfileSection sectionOf(Doc memory) => resolveSection(
  section: memory['section'],
  legacyTopic: memory['topic'],
  slot: str(memory['slot']),
  summary: str(memory['summary']),
  kind: str(memory['kind'] ?? 'fact'),
  speaker: str(memory['speaker'] ?? her),
);

/// 生成无个人信息的本机记录 ID。
String uid() =>
    'n${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';

/// JSON 数字 ID 原样转成字符串，空值统一留空。
String str(Object? v) => v?.toString() ?? '';

/// 仅接受可以由系统浏览器处理的网页链接。
String webUrl(Object? value) {
  final uri = Uri.tryParse(str(value).trim());
  return uri != null &&
          ['https', 'http'].contains(uri.scheme) &&
          uri.host.isNotEmpty
      ? uri.toString()
      : '';
}

/// 从分享文案或聊天文本中提取首个可打开的 HTTP/HTTPS 链接。
String firstUrl(String s) => webUrl(
  RegExp(r'https?://[^\s<>“”"「」，。！？；）\]]+').firstMatch(s)?.group(0),
);

/// 用内容和同秒重复序号代替导出器生成的临时行号，保证重导幂等。
String fingerprint(List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

/// 多平台的会话和长消息 ID 用无碰撞的结构编码。
String sourceKey(String platform, String chat, String raw) =>
    jsonEncode([platform, chat, raw]);

/// 缺失或错误的历史时间保持未知，兼容秒/毫秒/微秒时间戳及无时区的北京时间字符串。
String timeValue(Object? value, {int defaultOffsetHours = 8}) {
  if (value == null || value == '') return '';
  final raw = str(value).trim();
  if (raw.isEmpty) return '';
  final n = int.tryParse(raw);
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
  var normalized = raw.replaceAll('/', '-');
  if (RegExp(r'^\d{4}-\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2}(?::\d{2})?$').hasMatch(
    normalized,
  )) {
    final parts = normalized.split(RegExp(r'\s+'));
    final d = parts[0].split('-');
    final t = parts[1].split(':');
    final datePart =
        '${d[0]}-${d[1].padLeft(2, '0')}-${d[2].padLeft(2, '0')}';
    final timePart =
        '${t[0].padLeft(2, '0')}:${t[1].padLeft(2, '0')}:${(t.length > 2 ? t[2] : '00').padLeft(2, '0')}';
    final sign = defaultOffsetHours >= 0 ? '+' : '-';
    final offset =
        '$sign${defaultOffsetHours.abs().toString().padLeft(2, '0')}:00';
    normalized = '${datePart}T$timePart$offset';
  }
  return DateTime.tryParse(normalized)?.toUtc().toIso8601String() ?? '';
}

/// 将 ISO 时间显示为设备本地日期。
String dateLabel(Object? v) {
  final d = DateTime.tryParse(str(v))?.toLocal();
  if (d == null) return '日期未知';
  return '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
}

/// 将 ISO 时间格式化为带时分的紧凑本地时间标签。
String dateTimeLabel(Object? v) {
  final d = DateTime.tryParse(str(v))?.toLocal();
  if (d == null) return '时间未知';
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  return '${dateLabel(v)} $hh:$mm';
}

/// 构造用户手动录入或截图识别的原话。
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

/// 转义 Markdown 表格单元格中的竖线与换行，确保复制出的文档排版工整。
String _mdCell(Object? value) =>
    str(value).trim().replaceAll('|', r'\|').replaceAll('\n', '；');

/// 将人物档案渲染为对齐《女朋友.md》结构的完整 Markdown 文档。
String renderProfileMarkdown(Doc person, Iterable<Doc> allMemories) {
  // 导出与展示统一走主体归属过滤，防止任何遗留的男方自述污染她的个人简介与喜恶表格。
  final saved = allMemories
      .where((f) => f['status'] == 'saved' && isHerValidMemory(f))
      .toList();
  final bySection = <ProfileSection, List<Doc>>{};
  for (final f in saved) {
    (bySection[sectionOf(f)] ??= []).add(f);
  }
  final buf = StringBuffer('# ${str(person['name']).trim()}\n');

  void writeKv(ProfileSection s) {
    final items = bySection[s];
    if (items == null || items.isEmpty) return;
    buf.writeln('\n## ${s.title}：');
    for (final f in items) {
      final slot = str(f['slot']).trim();
      final summary = str(f['summary']).trim();
      if (slot.isEmpty || slot == '手记' || summary.startsWith('$slot：')) {
        buf.writeln(summary);
      } else {
        buf.writeln('$slot：$summary');
      }
    }
  }

  void writeTable(ProfileSection s) {
    final items = bySection[s];
    if (items == null || items.isEmpty) return;
    buf.writeln('\n## ${s.title}：\n');
    buf.writeln('| 项目 | 内容 |');
    buf.writeln('| --- | --- |');
    for (final f in items) {
      final slot = _mdCell(
        str(f['slot']).trim().isEmpty ? '记录' : str(f['slot']),
      );
      buf.writeln('| $slot | ${_mdCell(f['summary'])} |');
    }
  }

  void writeChecklist(ProfileSection s) {
    final items = bySection[s];
    if (items == null || items.isEmpty) return;
    buf.writeln('\n## ${s.title}：');
    for (final f in items) {
      final mark = f['done'] == true ? 'x' : ' ';
      buf.writeln('- [$mark] ${str(f['summary']).trim()}');
    }
  }

  writeKv(ProfileSection.profile);
  writeTable(ProfileSection.likes);
  writeTable(ProfileSection.dislikes);
  writeTable(ProfileSection.taboos);
  writeTable(ProfileSection.dates);
  writeTable(ProfileSection.circle);
  writeChecklist(ProfileSection.todos);
  writeChecklist(ProfileSection.wishes);

  final motto = str(person['motto']).trim();
  if (motto.isNotEmpty) {
    buf.writeln('\n# $motto');
  }
  final guides = bySection[ProfileSection.guide];
  if (guides != null && guides.isNotEmpty) {
    if (motto.isEmpty) buf.writeln('\n## ${ProfileSection.guide.title}：');
    buf.writeln();
    for (final f in guides) {
      final slot = str(f['slot']).trim();
      final summary = str(f['summary']).trim();
      if (slot.isNotEmpty &&
          slot != '手记' &&
          slot != '原则' &&
          !summary.startsWith(slot)) {
        buf.writeln('$slot：$summary');
      } else {
        buf.writeln(summary);
      }
    }
  }
  final health = bySection[ProfileSection.health];
  if (health != null && health.isNotEmpty) {
    buf.writeln('\n## ${ProfileSection.health.title}：');
    for (final f in health) {
      final start = str(f['startedOn']).isEmpty ? '' : '（开始于 ${f['startedOn']}）';
      buf.writeln('- ${str(f['slot'])}：${str(f['summary'])}$start');
    }
  }
  return '${buf.toString().trimRight()}\n';
}
