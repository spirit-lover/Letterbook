part of 'app.dart';

/// 人物选择和三项常用操作共用一个根导航。
class Home extends StatefulWidget {
  const Home({super.key});

  /// 页签只属于当前窗口，人物选择持久化。
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  bool checkedTask = false;

  /// 冷启动后打开仍有检查点的任务，自动查询 OpenAI 或继续本地入账。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (checkedTask) return;
    checkedTask = true;
    final task = Shelf.of(context).organizeTask;
    if (!demo && task != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) push(context, OrganizePage(task['who']));
      });
    }
  }

  /// 进入已有档案或建立第一本手帐。
  Future<void> people(Journal j) async {
    final id = await choose(context, '人物手帐', {
      for (final p in j.rows('', 'person')) p['id']: p['name'],
      '+': '＋ 新建人物档案',
    });
    if (!mounted || id == null) return;
    if (id == '+') {
      await newPerson(j);
    } else {
      await j.select(id);
    }
    if (mounted) setState(() => tab = 0);
  }

  /// 创建时仅需输入称呼，避免首次运行空列表无入口。
  Future<void> newPerson(Journal j) async {
    final name = await askText(context, '为谁开一本手帐？', hint: '她的名字或称呼');
    if (name != null) await j.addPerson(name);
  }

  /// 当前人物变更将销毁上一人的页面和草稿编辑器。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), who = j.current;
    if (who.isEmpty) {
      return sheet(c, '记得', [
        const SizedBox(height: 90),
        Icon(CupertinoIcons.book, size: 54, color: col(c, rust)),
        const SizedBox(height: 28),
        Center(child: txt(c, '你的第一本手帐', size: 31, weight: FontWeight.bold)),
        const SizedBox(height: 10),
        Center(child: txt(c, '从一个称呼、一句原话开始。', tone: muted)),
        const SizedBox(height: 35),
        primary('新建人物档案', () => guard(c, () => newPerson(j))),
      ]);
    }
    final person = j.get('', 'person', who)!;
    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 14, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => guard(c, () => people(j)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: txt(
                                c,
                                person['name'],
                                size: 25,
                                weight: FontWeight.bold,
                                lines: 1,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(CupertinoIcons.chevron_down, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ),
                  act(
                    tab == 1 ? '导入' : '记一条',
                    () =>
                        push(c, tab == 1 ? ImportPage(who) : CapturePage(who)),
                    icon: tab == 1
                        ? CupertinoIcons.tray_arrow_down
                        : CupertinoIcons.add,
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.only(left: 8),
                    onPressed: () => push(c, const SettingsPage()),
                    child: const Icon(
                      CupertinoIcons.gear,
                      semanticLabel: '设置',
                      size: 21,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(who),
                child: [Notebook(who), Sources(who), ReplyPage(who)][tab],
              ),
            ),
            CupertinoTabBar(
              backgroundColor: col(c, paper),
              activeColor: col(c, rust),
              inactiveColor: col(c, muted),
              currentIndex: tab,
              onTap: (i) => setState(() => tab = i),
              items: const [
                BottomNavigationBarItem(
                  icon: Icon(CupertinoIcons.book),
                  activeIcon: Icon(CupertinoIcons.book_fill),
                  label: '手帐',
                ),
                BottomNavigationBarItem(
                  icon: Icon(CupertinoIcons.text_quote),
                  label: '原话',
                ),
                BottomNavigationBarItem(
                  icon: Icon(CupertinoIcons.chat_bubble_2),
                  label: '回复',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 首页围绕记忆分类，搜索还能命中尚未归纳的原话。
class Notebook extends StatefulWidget {
  const Notebook(this.who, {super.key});
  final String who;

  /// 保留说话人切换与搜索输入。
  @override
  State<Notebook> createState() => _NotebookState();
}

class _NotebookState extends State<Notebook> {
  String speaker = her, query = '';
  int limit = 100;

  /// 摘要行可回到归纳细节和原话。
  Widget memory(BuildContext c, Doc f) {
    final j = Shelf.of(c),
        m = j.get(widget.who, 'message', f['sources'].first) ?? {};
    final shared = f['topic'] == topics.last,
        linked =
            j.get(widget.who, 'message', str(m['reply']))?['share'] == true;
    final caption = f['startedOn'] != null
        ? "开始于 ${f['startedOn']}"
        : query.trim().isNotEmpty || shared
        ? "${f['speaker']} · ${m['platform']}"
        : linked
        ? "“${m['text']}”\n${m['platform']} · 关联了一个分享"
        : '';
    return line(
      c,
      f['summary'],
      caption,
      leading: shared
          ? _Cover(m)
          : SizedBox(
              width: 64,
              child: txt(c, f['slot'], size: 14, tone: muted, lines: 2),
            ),
      tap: () => push(c, FactPage(widget.who, f['id'])),
    );
  }

  /// 最多展示每类两条，长列表从分类标题点入。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c),
        who = widget.who,
        all = j.rows(who, 'memory');
    final pending = all.where((f) => f['status'] == 'pending').toList();
    final facts = all.reversed
        .where((f) => f['speaker'] == speaker && f['status'] == 'saved')
        .toList();
    final q = query.trim().toLowerCase();
    bool hit(Object? s) => str(s).toLowerCase().contains(q);
    final matched = q.isEmpty
        ? facts
        : facts
              .where(
                (f) =>
                    hit(f['summary']) ||
                    hit(f['slot']) ||
                    (f['sources'] as List).any(
                      (id) => hit(j.get(who, 'message', id)?['text']),
                    ),
              )
              .toList();
    // 仅在输入搜索关键词时扫描全量原话，避免 4000+ 条消息在常态重绘时无谓遍历。
    final raw = q.isEmpty
        ? const <Doc>[]
        : j
              .rows(who, 'message')
              .where(
                (m) =>
                    m['speaker'] == speaker &&
                    (hit(m['text']) || hit(m['title'])),
              )
              .toList();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 13, 20, 30),
      children: [
        txt(c, demo ? '演示手帐' : '私人手帐', size: 32, weight: FontWeight.bold),
        const SizedBox(height: 14),
        CupertinoSlidingSegmentedControl<String>(
          groupValue: speaker,
          children: {
            for (final v in [her, me])
              v: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 7,
                  horizontal: 12,
                ),
                child: Text('$v说过'),
              ),
          },
          onValueChanged: (v) {
            if (v != null) setState(() => speaker = v);
          },
        ),
        const SizedBox(height: 12),
        CupertinoSearchTextField(
          placeholder: '搜生日、口味、去过的地方…',
          onChanged: (v) => setState(() => query = v),
        ),
        if (pending.isNotEmpty)
          line(
            c,
            '${pending.length} 条待确认',
            '查看有歧义或前后不同的说法',
            tap: () => push(c, PendingFacts(who)),
          ),
        if (q.isNotEmpty) ...[
          heading(c, '记忆 · ${matched.length}'),
          for (final f in matched.take(limit)) memory(c, f),
          heading(c, '原话 · ${raw.length}'),
          for (final m in raw.reversed.take(limit)) messageRow(c, who, m),
          if (raw.length > limit || matched.length > limit)
            act('显示更多结果', () => setState(() => limit += 100)),
          if (raw.isEmpty && matched.isEmpty) txt(c, '没有找到相关记录。', tone: muted),
        ] else ...[
          for (final topic in topics)
            if (facts.any((f) => f['topic'] == topic)) ...[
              heading(
                c,
                topic,
                onTap: () => push(c, FactList(who, topic, speaker)),
                trailing:
                    '${facts.where((f) => f['topic'] == topic).length} 条 ›',
              ),
              for (final f in facts.where((f) => f['topic'] == topic).take(2))
                memory(c, f),
            ],
          if (facts.isEmpty) ...[
            const SizedBox(height: 36),
            txt(c, '这一页等着第一条记忆。', size: 20),
            const SizedBox(height: 10),
            txt(c, '可以从聊天截图记下原话，也可以整理已保存的对话。', tone: muted),
            const SizedBox(height: 15),
            primary(
              j.rows(who, 'message').isEmpty ? '记一条原话' : '从原话整理',
              () => push(
                c,
                j.rows(who, 'message').isEmpty
                    ? CapturePage(who)
                    : OrganizePage(who),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// 分享缺图、断网时使用可读的纸色占位。
class _Cover extends StatelessWidget {
  const _Cover(this.m);
  final Doc m;

  /// 点 HTTPS 封面可预览原图，点旁边的标题仍走分享或原话入口。
  @override
  Widget build(BuildContext c) {
    final u = webUrl(m['cover']);
    final icon = Icon(CupertinoIcons.play_rectangle, color: col(c, rust));
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 52,
        height: 52,
        color: col(c, panel),
        child: u.startsWith('https://')
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => previewImage(c, NetworkImage(u), '分享封面'),
                child: Image.network(
                  u,
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                  semanticLabel: '预览分享封面',
                  errorBuilder: (_, _, _) => icon,
                ),
              )
            : icon,
      ),
    );
  }
}

/// 显示原话来源和说话人，长文在详情页展开。
Widget messageRow(BuildContext c, String who, Doc m) => line(
  c,
  str(m['text']).isNotEmpty ? str(m['text']) : str(m['title']),
  "${m['speaker']} · ${m['platform']} · ${dateLabel(m['time'])}",
  leading: m['share'] == true ? _Cover(m) : null,
  tap: () => push(c, QuotePage(who, m['id'])),
);

/// 显示当前说话人在一个分类中已经采用的记忆。
class FactList extends StatelessWidget {
  const FactList(this.who, this.topic, this.speaker, {super.key});
  final String who, topic, speaker;

  /// 展示每次健康事件明确的起始日期，便于区分多次记录。
  @override
  Widget build(BuildContext c) {
    final items = Shelf.of(c)
        .rows(who, 'memory')
        .reversed
        .where(
          (f) =>
              f['status'] == 'saved' &&
              f['topic'] == topic &&
              f['speaker'] == speaker,
        );
    return sheet(c, topic, [
      if (items.isEmpty) txt(c, '这里已整理完。', tone: muted),
      for (final f in items)
        line(
          c,
          f['summary'],
          _factCaption(f),
          tap: () => push(c, FactPage(who, f['id'])),
        ),
    ]);
  }
}

/// 有起始日时，与事项一并显示；原话的发言日仍在详情的依据中查看。
String _factCaption(Doc f) => [
  f['speaker'],
  f['slot'],
  if (f['startedOn'] != null) '开始于 ${f['startedOn']}',
].join(' · ');

/// 待确认按当前人物的手帐分类展示，支持跨组选择。
class PendingFacts extends StatefulWidget {
  const PendingFacts(this.who, {super.key});
  final String who;

  /// 选择只属于本次打开的待确认页。
  @override
  State<PendingFacts> createState() => _PendingFactsState();
}

class _PendingFactsState extends State<PendingFacts> {
  bool selecting = false;
  final selected = <String>{};

  /// 部分选中时补齐本组，整组已选时仅取消本组。
  void toggleGroup(List<Doc> group) => setState(() {
    final ids = group.map((f) => str(f['id']));
    if (ids.every(selected.contains)) {
      selected.removeAll(ids);
    } else {
      selected.addAll(ids);
    }
  });

  /// 先指出互斥选择，再确认本次操作和数量。失败或取消都保留勾选。
  Future<void> apply(Journal j, List<Doc> items, String status) async {
    final label = status == 'saved' ? '批量采用' : '批量忽略';
    final conflict = status == 'saved' ? j.reviewConflict(items) : null;
    if (conflict != null) {
      await notice(context, '同一事项有多个说法', conflict);
      return;
    }
    if (!await confirm(
          context,
          '$label ${items.length} 条记忆？',
          status == 'saved' ? '采用的记忆将显示在对应手帐分类中。' : '原话保留，以后整理时会保留你的决定。',
          yes: label,
        ) ||
        !mounted) {
      return;
    }
    await j.reviewPending(widget.who, items.map((f) => str(f['id'])), status);
    if (mounted) {
      setState(() {
        selected.clear();
        selecting = false;
      });
    }
  }

  /// 分类标题及数量来自同一份待确认数据，长列表按需创建，操作栏始终可见。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final groups = <String, List<Doc>>{};
    for (final f
        in j
            .rows(widget.who, 'memory')
            .reversed
            .where((f) => f['status'] == 'pending')) {
      (groups[str(f['topic'])] ??= []).add(f);
    }
    final checked = groups.values
        .expand((g) => g)
        .where((f) => selected.contains(f['id']))
        .toList();
    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      navigationBar: CupertinoNavigationBar(
        middle: const Text('待确认'),
        trailing: groups.isEmpty
            ? null
            : act(
                selecting ? '取消' : '选择',
                () => setState(() {
                  selecting = !selecting;
                  selected.clear();
                }),
              ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: CustomScrollView(
                  slivers: [
                    if (groups.isEmpty)
                      SliverToBoxAdapter(child: heading(c, '这里已整理完。')),
                    for (final topic in topics)
                      if (groups[topic] case final group?) ...[
                        SliverToBoxAdapter(
                          child: heading(
                            c,
                            '$topic · ${group.length} 条',
                            onTap: selecting ? () => toggleGroup(group) : null,
                            trailing:
                                group.every((f) => selected.contains(f['id']))
                                ? '取消全选'
                                : '全选',
                          ),
                        ),
                        SliverList.builder(
                          itemCount: group.length,
                          itemBuilder: (c, i) {
                            final f = group[i],
                                id = str(f['id']),
                                on = selected.contains(id);
                            return Semantics(
                              selected: selecting ? on : null,
                              child: line(
                                c,
                                f['summary'],
                                _factCaption(f),
                                leading: selecting
                                    ? Icon(
                                        on
                                            ? CupertinoIcons
                                                  .check_mark_circled_solid
                                            : CupertinoIcons.circle,
                                      )
                                    : null,
                                tap: selecting
                                    ? () => toggleGroup([f])
                                    : () => push(c, FactPage(widget.who, id)),
                              ),
                            );
                          },
                        ),
                      ],
                  ],
                ),
              ),
            ),
            if (selecting && groups.isNotEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  txt(c, '已选 ${checked.length} 条', size: 14),
                  for (final status in ['ignored', 'saved'])
                    act(
                      status == 'saved' ? '批量采用' : '批量忽略',
                      checked.isEmpty
                          ? null
                          : () => guard(c, () => apply(j, checked, status)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 展示全部证据及同一主题的其他说法，允许用户决定当前事实。
class FactPage extends StatelessWidget {
  const FactPage(this.who, this.id, {super.key});
  final String who, id;

  /// 纠正可以改文字，待确认记录也可保持历史或忽略。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), f = j.get(who, 'memory', id);
    if (f == null) return sheet(c, '记忆', []);
    final name = str(j.get('', 'person', who)?['name']);
    final others = j
        .rows(who, 'memory')
        .where(
          (o) =>
              o['id'] != id &&
              sameMemoryMatter(o, f) &&
              o['status'] != 'ignored',
        );
    return sheet(c, '记忆详情', [
      txt(c, "${f['speaker']}说过 · ${f['topic']}", tone: rust, size: 14),
      const SizedBox(height: 14),
      txt(c, f['summary'], size: 26, weight: FontWeight.bold),
      if (f['startedOn'] != null) txt(c, "开始于 ${f['startedOn']}", tone: muted),
      heading(c, '原话依据'),
      for (final sid in f['sources'])
        if (j.get(who, 'message', sid) case final m?)
          _chatBubble(
            c,
            name,
            m,
            showOrigin: true,
            onTap: () => push(c, QuotePage(who, sid)),
          ),
      if (others.isNotEmpty) ...[
        heading(c, '同一主题的其他说法'),
        for (final o in others)
          line(
            c,
            o['summary'],
            o['status'] == 'past' ? '以前的说法' : _factCaption(o),
            tap: () => push(c, FactPage(who, o['id'])),
          ),
      ],
      const SizedBox(height: 20),
      if (f['status'] == 'pending')
        primary(
          isHealthMemory(f) ? '作为一次独立记录采用' : '确认并采用这条',
          () => guard(c, () async {
            await j.review(who, f, 'saved', f['summary']);
            if (c.mounted) Navigator.pop(c);
          }),
        ),
      if (f['status'] == 'pending' && isHealthMemory(f))
        for (final target in others.where((o) => o['status'] == 'saved'))
          act(
            '归入：${target['summary']}（${target['startedOn'] ?? dateLabel(j.get(who, 'message', target['sources'].first)?['time'])}）',
            () => guard(c, () async {
              if (!await confirm(c, '归入同一次记录？', '保留这次事件的开始日期和最新原话。')) return;
              await j.mergePendingEvent(who, f, target);
              if (c.mounted) Navigator.pop(c);
            }),
          ),
      act('纠正摘要', () => push(c, EditFact(who, f))),
      if (f['status'] != 'ignored')
        act(
          '忽略这条记忆',
          () => guard(c, () async {
            if (await confirm(c, '忽略这条记忆？', '原话仍保留。以后重新整理时也会保留你的决定。')) {
              await j.review(who, f, 'ignored', f['summary']);
              if (c.mounted) Navigator.pop(c);
            }
          }),
        ),
    ]);
  }
}

class EditFact extends StatefulWidget {
  const EditFact(this.who, this.f, {super.key});
  final String who;
  final Doc f;

  /// 编辑器以现有摘要回填。
  @override
  State<EditFact> createState() => _EditFactState();
}

class _EditFactState extends State<EditFact> {
  late final input = TextEditingController(text: widget.f['summary']);

  /// 释放本页编辑资源。
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  /// 人工修订将锁定来源。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '纠正摘要', [
      field(c, input, '摘要', lines: 3),
      const SizedBox(height: 18),
      primary(
        '保存修订',
        () => guard(c, () async {
          if (input.text.trim().isEmpty) return;
          await j.review(widget.who, widget.f, 'saved', input.text.trim());
          if (c.mounted) Navigator.pop(c);
        }),
      ),
    ]);
  }
}

/// 原话按真实时间排序，同时间保持稳定顺序，复用 Journal 内部缓存。
List<Doc> ordered(Journal j, String who) => j.orderedMessages(who);

/// 原话列表支持分享筛选、搜索与批量整理。
class Sources extends StatefulWidget {
  const Sources(this.who, {super.key});
  final String who;

  /// 搜索状态保存在该人物的页签中。
  @override
  State<Sources> createState() => _SourcesState();
}

class _SourcesState extends State<Sources> {
  bool shares = false;
  String query = '';

  /// 历史消息列表按需构建，保持滚动流畅。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), who = widget.who;
    final msgs = ordered(j, who).reversed
        .where(
          (m) =>
              (!shares || m['share'] == true) &&
              ('${m['text']} ${m['title']}').toLowerCase().contains(
                query.toLowerCase(),
              ),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: txt(c, '原话', size: 32, weight: FontWeight.bold),
                  ),
                  act('整理到手帐', () => push(c, OrganizePage(who))),
                ],
              ),
              const SizedBox(height: 10),
              CupertinoSearchTextField(
                placeholder: '搜索原话或分享标题',
                onChanged: (v) => setState(() => query = v),
              ),
              Row(
                children: [
                  act(
                    shares ? '只看分享 ✓' : '只看分享',
                    () => setState(() => shares = !shares),
                  ),
                  const Spacer(),
                  txt(c, '${msgs.length} 条', size: 13, tone: muted),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: msgs.isEmpty
              ? Center(child: txt(c, '还没有匹配的原话。', tone: muted))
              : ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: msgs.length,
                  itemBuilder: (c, i) => messageRow(c, who, msgs[i]),
                ),
        ),
      ],
    );
  }
}

/// 从原话或证据进入同一会话的完整聊天历史。
class QuotePage extends StatefulWidget {
  const QuotePage(this.who, this.id, {super.key});
  final String who, id;

  /// 保留滚动位置和当前操作的原话。
  @override
  State<QuotePage> createState() => _QuotePageState();
}

class _QuotePageState extends State<QuotePage> {
  late String _current = widget.id, _anchor = widget.id;
  late List<Doc> _thread;
  int _position = 0;

  /// 仅在档案更新时重读会话，点击气泡时复用已排序的历史。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final j = Shelf.of(context);
    final source = j.get(widget.who, 'message', widget.id);
    _thread = source == null
        ? []
        : ordered(
            j,
            widget.who,
          ).where((m) => _chatKey(m) == _chatKey(source)).toList();
  }

  /// 点击关联原话或定位按钮时，在当前页重新对齐到目标。
  void _jumpTo(String id) => setState(() {
    _current = _anchor = id;
    _position++;
  });

  /// 保留分享缩略图与外链入口，整段历史中的卡片都能打开。
  Widget _shareCard(BuildContext c, Doc message) {
    final url = webUrl(message['url']), title = str(message['title']);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Cover(message),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              txt(
                c,
                title.isEmpty || title == _chatText(message) ? '分享链接' : title,
                size: 14,
              ),
              txt(c, url.isEmpty ? '导出文件未附带链接' : '打开分享', size: 13, tone: muted),
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: url.isEmpty
          ? content
          : CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => guard(c, () async {
                if (demo) {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (c.mounted) await notice(c, '链接已复制');
                } else {
                  await native.invokeMethod('openURL', url);
                }
              }),
              child: content,
            ),
    );
  }

  /// 同页浏览完整会话，底部操作始终对应当前选中的气泡。
  @override
  Widget build(BuildContext c) {
    final who = widget.who, j = Shelf.of(c);
    final current = j.get(who, 'message', _current);
    if (current == null || _thread.isEmpty) return sheet(c, '聊天上下文', []);
    final name = str(j.get('', 'person', who)?['name']);
    final linked = {
      for (final m in _thread)
        if (m['id'] != _current &&
            (m['id'] == current['reply'] || m['reply'] == _current))
          m['id'] as String: _chatText(m),
    };
    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      navigationBar: CupertinoNavigationBar(
        middle: const Text('聊天上下文'),
        backgroundColor: col(c, paper),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    children: [
                      txt(
                        c,
                        [
                          current['platform'],
                          dateLabel(current['time']),
                        ].join(' · '),
                        size: 14,
                        tone: muted,
                      ),
                      if (linked.isNotEmpty)
                        act('关联的分享与留言', () async {
                          final id = await choose(c, '定位到关联消息', linked);
                          if (id != null && mounted) _jumpTo(id);
                        }),
                      act('定位当前', () => _jumpTo(_current)),
                    ],
                  ),
                  Expanded(
                    child: _ChatHistory(
                      key: ValueKey(_position),
                      messages: _thread,
                      startAt: _thread.indexWhere((m) => m['id'] == _anchor),
                      itemBuilder: (c, m) => _chatBubble(
                        c,
                        name,
                        m,
                        current: m['id'] == _current,
                        onTap: () => setState(() => _current = m['id']),
                        attachment: m['share'] == true
                            ? _shareCard(c, m)
                            : null,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: act(
                            '整理这句原话',
                            () => push(c, OrganizePage(who, initial: _current)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CupertinoButton.filled(
                            // 深色主题使用深色按钮文字，保持对比度。
                            foregroundColor: col(c, paper),
                            onPressed: () => push(
                              c,
                              ReplyPage(who, source: current, standalone: true),
                            ),
                            child: const Text(
                              '帮我回',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
