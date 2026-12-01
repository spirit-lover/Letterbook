part of 'journal.dart';

const _upgradeMarker = 'memoryRulesV2';

/// 打开旧库与恢复 v1 备份使用相同的本地整理，不请求模型或改动聊天原话。
({List<Change> writes, List<Change> removals}) _legacyUpgrade(Journal j) {
  final writes = <Change>[
    change('', 'setting', {'id': _upgradeMarker}),
  ];
  final removals = <Change>[];
  for (final person in j.rows('', 'person')) {
    final who = str(person['id']);
    final groups = <(String, String, String, String), List<Doc>>{};
    final redirect = <String, String?>{};
    for (final f in j.rows(who, 'memory')) {
      if (f['kind'] != null || f['topic'] == topics.last || f['slot'] == '手记') {
        continue;
      }
      final message = j._latest(who, f);
      final fields = memoryFields(f, message);
      final locked =
          f['locked'] == true || ['past', 'ignored'].contains(f['status']);
      if (locked && (f['status'] != 'saved' || fields['kind'] != 'fact')) {
        // 给既有决定补上匹配身份，原摘要、所选证据和锁定状态全部保留。
        writes.add(change(who, 'memory', {...fields, ...f}));
        continue;
      }
      if (fields['kind'] == 'feeling') {
        redirect[str(f['id'])] = null;
        removals.add(change(who, 'memory', f));
        continue;
      }
      final updated = {...f, ...fields, if (locked) 'summary': f['summary']};
      if (isHealthMemory(updated) ||
          f['topic'] == topics[4] &&
              RegExp(r'健康|病情|身体|症状|经期').hasMatch(str(f['slot']))) {
        // 旧版本没记录哪句话说明发病日期；已有来源不足以重建事件边界。
        writes.add(change(who, 'memory', updated));
        continue;
      }
      if (f['status'] == 'pending' &&
          !_supportsLegacyFact(f, message, fields)) {
        writes.add(change(who, 'memory', updated));
        continue;
      }
      final key = (
        str(f['speaker']),
        str(f['topic']),
        str(fields['item']),
        str(fields['meaning']),
      );
      (groups[key] ??= []).add(updated);
    }
    for (final group in groups.values) {
      // 人工采用或修订过的条目优先作为目标，多个独立的人工决定分别保留。
      final locked = group.where((f) => f['locked'] == true).toList();
      if (locked.length > 1 || locked.length == group.length) {
        writes.addAll(group.map((f) => change(who, 'memory', f)));
        continue;
      }
      final keep =
          locked.firstOrNull ??
          group.firstWhere(
            (f) => f['status'] == 'saved',
            orElse: () => group.first,
          );
      final latest = group.reduce(
        (a, b) =>
            compareEvidence(j._latest(who, a), j._latest(who, b)) >= 0 ? a : b,
      );
      writes.add(
        change(who, 'memory', {
          ...keep,
          'summary': keep['locked'] == true
              ? keep['summary']
              : latest['summary'],
          if (keep['locked'] == true) 'reviewedSources': keep['sources'],
          'sources': [j._latest(who, latest)['id']],
          'direct': true,
        }),
      );
      for (final f in group.where((f) => f['id'] != keep['id'])) {
        redirect[str(f['id'])] = str(keep['id']);
        removals.add(change(who, 'memory', f));
      }
    }
    writes.addAll(_remapDrafts(j, who, redirect));
  }
  return (writes: writes, removals: removals);
}

/// 合并或清理记忆时，同一事务更新回复草稿中的勾选，保留其他输入。
Iterable<Change> _remapDrafts(
  Journal j,
  String who,
  Map<String, String?> redirect,
) sync* {
  if (redirect.isEmpty) return;
  for (final draft in j.rows(who, 'draft')) {
    final ids = (draft['memories'] as List).cast<String>();
    if (!ids.any(redirect.containsKey)) continue;
    final mapped = ids.map(
      (id) => redirect.containsKey(id) ? redirect[id] : id,
    );
    yield change(who, 'draft', {
      ...draft,
      'memories': mapped.whereType<String>().toSet().toList(),
    });
  }
}

/// 旧待确认没有归属字段，只在整句是可核对的本人简单陈述时归并。
bool _supportsLegacyFact(Doc f, Doc message, Doc fields) {
  final raw = str(message['authored'] ?? message['text']).trim();
  if (!(RegExp(r'^我(?:现在)?(?:吃|不吃|喜欢|不喜欢|爱|不爱|习惯|想|约好|生日)').hasMatch(raw) ||
          RegExp(r'^[\u4e00-\u9fff]{1,8}我也?不吃').hasMatch(raw)) ||
      RegExp(r'[？?]|可能|也许|据说|觉得她|觉得他|听说').hasMatch(raw)) {
    return false;
  }
  final original = memoryFields({...f, 'summary': raw}, message);
  return original['meaning'] == fields['meaning'] &&
      original['item'] == fields['item'];
}
