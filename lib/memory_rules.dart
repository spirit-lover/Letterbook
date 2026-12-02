import 'domain.dart';

const memoryKinds = ['fact', 'feeling', 'period', 'illness', 'symptom'];
const episodeRelations = ['new', 'separate', 'continuing', 'unspecified'];
const mergeModes = ['auto', 'append', 'replace'];

/// 仅接受实际存在的完整日期，避免日期解析器把 2 月 30 日自动滚到三月。
bool validStartDate(Object? value) =>
    value is String &&
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
    DateTime.tryParse(value)?.toIso8601String().split('T').first == value;

/// 校验模型返回的提取元数据（兼容新版 section/about 字段与历史批次）。
bool validMemoryMetadata(Doc p) {
  if (!['kind', 'meaning', 'episode', 'startedOn'].any(p.containsKey)) {
    return true;
  }
  final start = p['startedOn'];
  final validSec =
      !p.containsKey('section') ||
      extractableSections.any((s) => s.name == p['section']);
  final validMerge =
      !p.containsKey('mergeMode') || mergeModes.contains(p['mergeMode']);
  final validAbout =
      !p.containsKey('about') || memoryTargets.contains(p['about']);
  return validSec &&
      validMerge &&
      validAbout &&
      memoryKinds.contains(p['kind']) &&
      p['meaning'] is String &&
      str(p['meaning']).trim().isNotEmpty &&
      episodeRelations.contains(p['episode']) &&
      start is String &&
      (isHealthMemory(p) || p['episode'] == 'unspecified' && start.isEmpty) &&
      (start.isEmpty || validStartDate(start));
}

/// 裁决单条候选记忆的主体归属与直接入档资格；属于「我」个人自述或无关路人的条目返回 `null` 直接拦截丢弃。
({String speaker, String about, bool direct})? resolveMemoryOwnership(
  ProfileSection sec,
  Doc proposal,
  Doc message,
) {
  final srcSpeaker = str(message['speaker']);
  final hasExplicitAbout =
      proposal.containsKey('about') && memoryTargets.contains(proposal['about']);
  final rawAbout = hasExplicitAbout ? str(proposal['about']) : '';
  final legacySubject = str(proposal['subject'] ?? 'speaker');

  // 她的 6 大专属画像板块（简介/喜好/不喜欢/雷点/社交圈/健康）严禁收录关于「我」或无关外人的事实。
  if (herExclusiveSections.contains(sec)) {
    if (rawAbout == 'me') return null;
    if (rawAbout == 'other') {
      // 若她亲口聊起闺蜜/家人但模型误标为 other，仅在社交圈板块降级为待确认保留，其余一律丢弃。
      if (srcSpeaker == her && sec == ProfileSection.circle) {
        return (speaker: her, about: 'her', direct: false);
      }
      return null;
    }
    if (srcSpeaker == me) {
      // 男方发言必须显式标记为谈论她（about == 'her'）才可进入待确认供核实；男方自述（含旧协议 speaker）一律拦截。
      if (rawAbout == 'her') {
        return (speaker: her, about: 'her', direct: false);
      }
      return null;
    }
    if (!hasExplicitAbout && legacySubject == 'other') {
      if (sec == ProfileSection.circle) {
        return (speaker: her, about: 'her', direct: false);
      }
      return null;
    }
    final isClearHerFact =
        (rawAbout.isEmpty || rawAbout == 'her') &&
        proposal['clear'] == true &&
        legacySubject != 'other';
    return (speaker: her, about: 'her', direct: isClearHerFact);
  }

  // 关系共创与自我改进板块（改进项/哄人指南/纪念日/心愿单）：排除无关路人及非改进类的纯男方私人信息。
  if (rawAbout == 'other') return null;
  if (sec != ProfileSection.todos && rawAbout == 'me') return null;
  final targetSpeaker =
      sec == ProfileSection.todos || proposal['forSelf'] == true ? me : her;
  final isDirect = proposal['clear'] == true && legacySubject != 'other';
  return (speaker: targetSpeaker, about: 'us', direct: isDirect);
}

/// 只去掉首尾空白和句末标点，保留事实中的数字、程度及否定。
String _word(Object? text) =>
    str(text).trim().replaceFirst(RegExp(r'[。！!]+$'), '').trim();

final _datePrefix = RegExp(
  r'^(?:在)?(\d{4})[年./-](\d{1,2})[月./-](\d{1,2})日?[\s，,：:、]+',
);
final _feeling = RegExp(
  r'^(?:我|她|他|自己|今天|昨天|现在|最近|当天|当时|还是|仍然|又|也|感觉|感到|觉得|有点儿?|非常|真的|特别|有些|太|好|很|比较|身心|身体|并不|不再|不)*'
  r'(?:累|困|饿|疲倦|疲惫|疲劳|困倦|犯困|肚子饿)(?:死了|极了|得很|了|啊|呀|哦)?$',
);
const healthWords = {
  '月经': 'period',
  '经期': 'period',
  '例假': 'period',
  '大姨妈': 'period',
  '感冒': 'illness',
  '生病': 'illness',
  '发烧': 'symptom',
  '发热': 'symptom',
  '头痛': 'symptom',
  '头疼': 'symptom',
  '咳嗽': 'symptom',
  '痛经': 'symptom',
};

/// 旧记录没有模型分类时，仅识别独立的感受或明确健康词。
String _legacyKind(String slot, String text) {
  if (_feeling.hasMatch(text)) return 'feeling';
  return healthWords[slot] ??
      healthWords[text] ??
      (slot == '疾病'
          ? 'illness'
          : slot == '症状'
          ? 'symptom'
          : 'fact');
}

/// 旧摘要有时自带发言日期；只在非日程的旧描述与原话日期相同时去除日期前缀。
String _legacySummary(String text, Doc message, Object? topic) {
  final match = _datePrefix.firstMatch(text);
  if (match == null || ![topics[1], topics[4]].contains(topic)) return text;
  final date = [
    match[1],
    match[2]!.padLeft(2, '0'),
    match[3]!.padLeft(2, '0'),
  ].join('.');
  final body = text.substring(match.end);
  if (date == dateLabel(message['time']) &&
      (_feeling.hasMatch(body) ||
          topic == topics[1] &&
              _word(message['authored'] ?? message['text']).contains(body) &&
              !_datePrefix.hasMatch(
                _word(message['authored'] ?? message['text']),
              ))) {
    return body;
  }
  return text;
}

/// 标准化提取出的记忆字段，计算新版文档板块 `section`、兼容 `topic` 及去重事项标识 `item`。
Doc memoryFields(Doc p, Doc message) {
  final legacy = p['kind'] == null && p['section'] == null;
  final slot = str(p['slot']).trim();
  var summary = legacy
      ? _legacySummary(str(p['summary']).trim(), message, p['topic'])
      : str(p['summary']).trim();
  final plain = _word(summary);
  var kind = legacy && p['topic'] == topics[4]
      ? _legacyKind(slot, plain.replaceFirst(_datePrefix, ''))
      : str(p['kind']);
  if (kind.isEmpty) kind = 'fact';
  if (p['status'] == null &&
          _feeling.hasMatch(_word(message['authored'] ?? message['text'])) ||
      (p['topic'] == topics[4] || p['section'] == ProfileSection.profile.name) &&
          _feeling.hasMatch(plain.replaceFirst(_datePrefix, ''))) {
    kind = 'feeling';
  }

  var meaning = _word(p['meaning'] ?? plain);
  var item = slot;
  if (kind == 'period') item = '经期';
  if (kind == 'symptom' || kind == 'illness') {
    if (healthWords.containsKey(plain)) item = plain;
    if (item == '头疼') item = '头痛';
    if (item == '发热') item = '发烧';
    if (item == '疾病' || item == '症状') item = meaning;
  }

  final rawSec = resolveSection(
    section: p['section'],
    legacyTopic: p['topic'],
    slot: slot,
    summary: summary,
    kind: kind,
    speaker: str(message['speaker'] ?? p['speaker'] ?? her),
  );

  // 饮食喜恶简单句统一主宾语序，保证“我不吃香菜”与“香菜我也不吃”识别为同一事项。
  if (p['topic'] == topics[1] ||
      rawSec == ProfileSection.likes ||
      rawSec == ProfileSection.dislikes) {
    final normal = RegExp(
      r'^我?(?:现在)?(不吃|吃)([\u4e00-\u9fff]{1,8}?)(?:了)?$',
    ).firstMatch(meaning);
    final reversed = RegExp(
      r'^([\u4e00-\u9fff]{1,8})我也?(不吃|吃)$',
    ).firstMatch(meaning);
    if (normal != null || reversed != null) {
      item = normal?[2] ?? reversed![1]!;
      meaning = '${normal?[1] ?? reversed![2]}$item';
      if (legacy) summary = meaning;
    }
  }

  final finalSection = resolveSection(
    section: p['section'],
    legacyTopic: p['topic'],
    slot: item,
    summary: summary,
    kind: kind,
    speaker: str(message['speaker'] ?? p['speaker'] ?? her),
  );

  // 待办清单与相处指南按具体事项含义区分，避免多条不同待办因共用宽泛槽位名而误判冲突。
  if (finalSection.layout == SectionLayout.checklist ||
      finalSection.layout == SectionLayout.guide) {
    item = meaning;
  }

  return {
    'kind': kind,
    'section': finalSection.name,
    'topic': str(p['topic']).isNotEmpty
        ? str(p['topic'])
        : legacyTopicForSection(finalSection),
    'item': item,
    'meaning': meaning,
    'summary': summary,
    if (finalSection.layout == SectionLayout.checklist)
      'done': p['done'] == true,
    if (p['mergeMode'] is String && mergeModes.contains(p['mergeMode']))
      'mergeMode': p['mergeMode'],
    if (p['startedOn'] is String && str(p['startedOn']).isNotEmpty)
      'startedOn': p['startedOn'],
  };
}

/// 经期、疾病、症状可有多个独立发生的事件。
bool isHealthMemory(Doc f) =>
    ['period', 'illness', 'symptom'].contains(f['kind']);

/// 判断某个板块的同一槽位是否天然支持多项并列聚合（如喜欢的多种花、多种食物、多个闺蜜）。
bool isAggregatableSection(ProfileSection s) =>
    s == ProfileSection.likes ||
    s == ProfileSection.dislikes ||
    s == ProfileSection.circle;

/// 将同一槽位的新增偏好去重合并为紧凑文本（例如“满天星和玫瑰” + “郁金香” -> “满天星和玫瑰，郁金香”）。
String mergeSlotValues(String existing, String addition) {
  final base = existing.trim();
  final extra = addition.trim();
  if (base.isEmpty) return extra;
  if (extra.isEmpty || base.contains(extra)) return base;
  if (extra.contains(base)) return extra;

  final splitter = RegExp(r'[，,、；;]+');
  final parts = <String>[];
  for (final token in [...base.split(splitter), ...extra.split(splitter)]) {
    final cleaned = _word(token);
    if (cleaned.isNotEmpty && !parts.any((p) => p == cleaned)) {
      parts.add(cleaned);
    }
  }
  return parts.join('，');
}

/// 判断两条记忆是否指向同一个具体事项：
/// - 喜好与忌口之间共享同一 `item`（如从“不吃香菜”变为“吃香菜”），以便准确捕获前后矛盾！
/// - 清单与指南仅在 `meaning` 相同时视为同一条。
bool sameMemoryMatter(Doc a, Doc b) {
  if (a['speaker'] != b['speaker']) return false;
  if ((a['kind'] ?? 'fact') != (b['kind'] ?? 'fact')) return false;
  final sa = sectionOf(a), sb = sectionOf(b);
  final tastePair =
      {sa, sb}.every(
        (s) => s == ProfileSection.likes || s == ProfileSection.dislikes,
      );
  if (!tastePair && sa != sb) return false;
  return (a['item'] ?? a['slot']) == (b['item'] ?? b['slot']);
}

/// 同时或缺失时间时按稳定来源 ID 打破平局，结果不受导入和提取完成顺序影响。
int compareEvidence(Doc a, Doc b) {
  final at = DateTime.tryParse(str(a['time'])),
      bt = DateTime.tryParse(str(b['time']));
  final byTime = at == null
      ? (bt == null ? 0 : -1)
      : (bt == null ? 1 : at.compareTo(bt));
  return byTime != 0 ? byTime : str(a['id']).compareTo(str(b['id']));
}
