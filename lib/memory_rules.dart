import 'domain.dart';

const memoryKinds = ['fact', 'feeling', 'period', 'illness', 'symptom'];
const episodeRelations = ['new', 'separate', 'continuing', 'unspecified'];

/// 仅接受实际存在的完整日期，避免日期解析器把 2 月 30 日自动滚到三月。
bool validStartDate(Object? value) =>
    value is String &&
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
    DateTime.tryParse(value)?.toIso8601String().split('T').first == value;

/// 新提取协议成组校验；完全没有这些字段的是升级前已经发出的批任务。
bool validMemoryMetadata(Doc p) {
  if (!['kind', 'meaning', 'episode', 'startedOn'].any(p.containsKey)) {
    return true;
  }
  final start = p['startedOn'];
  return memoryKinds.contains(p['kind']) &&
      p['meaning'] is String &&
      str(p['meaning']).trim().isNotEmpty &&
      episodeRelations.contains(p['episode']) &&
      start is String &&
      (isHealthMemory(p) || p['episode'] == 'unspecified' && start.isEmpty) &&
      (start.isEmpty || validStartDate(start));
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
final _healthWords = {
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

/// 旧记录没有模型分类。仅识别独立的感受或明确的健康词，不按原话中的一个关键词删整句。
String _legacyKind(String slot, String text) {
  if (_feeling.hasMatch(text)) return 'feeling';
  return _healthWords[slot] ??
      _healthWords[text] ??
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

/// 将稳定事项和值用于比对；模型给旧批次留下的简单主宾倒装也可在本机识别。
Doc memoryFields(Doc p, Doc message) {
  final legacy = p['kind'] == null;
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
      p['topic'] == topics[4] &&
          _feeling.hasMatch(plain.replaceFirst(_datePrefix, ''))) {
    kind = 'feeling';
  }
  var meaning = _word(p['meaning'] ?? plain);
  var item = slot;
  if (kind == 'period') item = '经期';
  if (kind == 'symptom' || kind == 'illness') {
    if (_healthWords.containsKey(plain)) item = plain;
    if (item == '头疼') item = '头痛';
    if (item == '发热') item = '发烧';
    if (item == '疾病' || item == '症状') item = meaning;
  }
  if (p['topic'] == topics[1]) {
    // 只统一完整简单句的主宾语序，其余表达沿用模型给出的完整语义。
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
  return {
    'kind': kind,
    'item': item,
    'meaning': meaning,
    'summary': summary,
    if (p['startedOn'] is String && str(p['startedOn']).isNotEmpty)
      'startedOn': p['startedOn'],
  };
}

/// 经期、疾病、症状可有多个独立发生的事件。
bool isHealthMemory(Doc f) =>
    ['period', 'illness', 'symptom'].contains(f['kind']);

/// 同一人物内仍按说话人、分类、具体事项及事实类型隔离。
bool sameMemoryMatter(Doc a, Doc b) =>
    a['speaker'] == b['speaker'] &&
    a['topic'] == b['topic'] &&
    (a['kind'] ?? 'fact') == (b['kind'] ?? 'fact') &&
    (a['item'] ?? a['slot']) == (b['item'] ?? b['slot']);

/// 同时或缺失时间时按稳定来源 ID 打破平局，结果不受导入和批任务完成顺序影响。
int compareEvidence(Doc a, Doc b) {
  final at = DateTime.tryParse(str(a['time'])),
      bt = DateTime.tryParse(str(b['time']));
  final byTime = at == null
      ? (bt == null ? 0 : -1)
      : (bt == null ? 1 : at.compareTo(bt));
  return byTime != 0 ? byTime : str(a['id']).compareTo(str(b['id']));
}
