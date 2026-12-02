part of 'journal.dart';

const _upgradeMarker = 'memoryRulesV4';

/// 打开旧版 v1 / v2 / v3 数据库时，升级活文档板块结构并自动清退误归入女方专属板块的男方自述记录。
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
      if (f['topic'] == topics.last || f['section'] == ProfileSection.shares.name) {
        if (f['section'] == null) {
          writes.add(
            change(who, 'memory', {...f, 'section': ProfileSection.shares.name}),
          );
        }
        continue;
      }
      if (f['slot'] == '手记' || f['manual'] == true) {
        final sec = sectionOf(f);
        writes.add(
          change(who, 'memory', {
            ...f,
            'section': sec.name,
            if (sec.layout == SectionLayout.checklist && f['done'] == null)
              'done': false,
          }),
        );
        continue;
      }
      // 自动清退历史版本因相对主语歧义误写入她专属板块（如个人简介、喜好、忌口）的「我」自述条目。
      if (!isHerValidMemory(f)) {
        redirect[str(f['id'])] = null;
        removals.add(change(who, 'memory', f));
        continue;
      }
      final message = j._latest(who, f);
      final fields = memoryFields(f, message);
      final sec = sectionOf(fields);

      // 已经包含 v2/v3 完整分类字段的条目只需补齐 section 标识。
      if (f['kind'] != null) {
        writes.add(
          change(who, 'memory', {
            ...fields,
            ...f,
            'section': f['section'] ?? sec.name,
            if (sec.layout == SectionLayout.checklist && f['done'] == null)
              'done': false,
          }),
        );
        continue;
      }

      final locked =
          f['locked'] == true || ['past', 'ignored'].contains(f['status']);
      if (locked && (f['status'] != 'saved' || fields['kind'] != 'fact')) {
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
        str(fields['section']),
        str(fields['item']),
        str(fields['meaning']),
      );
      (groups[key] ??= []).add(updated);
    }
    for (final group in groups.values) {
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
      final latestMsgId = str(j._latest(who, latest)['id']);
      writes.add(
        change(who, 'memory', {
          ...keep,
          'summary': keep['locked'] == true
              ? keep['summary']
              : latest['summary'],
          if (keep['locked'] == true) 'reviewedSources': keep['sources'],
          'sources': [if (latestMsgId.isNotEmpty) latestMsgId],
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

/// 合并或清理记忆时，同一事务更新回复草稿中的勾选，避免残留悬空 ID。
Iterable<Change> _remapDrafts(
  Journal j,
  String who,
  Map<String, String?> redirect,
) sync* {
  if (redirect.isEmpty) return;
  for (final draft in j.rows(who, 'draft')) {
    final rawList = draft['memories'];
    if (rawList is! List) continue;
    final ids = rawList.cast<String>();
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
