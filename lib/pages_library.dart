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
        act('从备份恢复', () => push(c, const SettingsPage())),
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
    final caption = query.trim().isNotEmpty || shared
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
        all = j.rows(who, 'memory'),
        allMsgs = j.rows(who, 'message');
    final pending = all.where((f) => f['status'] == 'pending').toList();
    final facts = all.reversed
        .where((f) => f['speaker'] == speaker && f['status'] == 'saved')
        .toList();
    final q = query.trim().toLowerCase();
    bool hit(Object? s) => str(s).toLowerCase().contains(q);
    final matched = facts
        .where(
          (f) =>
              hit(f['summary']) ||
              hit(f['slot']) ||
              (f['sources'] as List).any(
                (id) => hit(j.get(who, 'message', id)?['text']),
              ),
        )
        .toList();
    final raw = allMsgs
        .where(
          (m) => m['speaker'] == speaker && (hit(m['text']) || hit(m['title'])),
        )
        .toList();
    return ListView(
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
            tap: () => push(c, FactList(who, '待确认', speaker)),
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
              allMsgs.isEmpty ? '记一条原话' : '从原话整理',
              () => push(
                c,
                allMsgs.isEmpty ? CapturePage(who) : OrganizePage(who),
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

  /// 封面只接受 HTTPS，失败时保留图标和旁边标题。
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
            ? Image.network(
                u,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => icon,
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

/// 显示整个分类或仅显示仍需要确认的记录。
class FactList extends StatelessWidget {
  const FactList(this.who, this.topic, this.speaker, {super.key});
  final String who, topic, speaker;

  /// 处理一条待确认后列表立即更新。
  @override
  Widget build(BuildContext c) {
    final items = Shelf.of(c)
        .rows(who, 'memory')
        .reversed
        .where(
          (f) => topic == '待确认'
              ? f['status'] == 'pending'
              : f['status'] == 'saved' &&
                    f['topic'] == topic &&
                    f['speaker'] == speaker,
        );
    return sheet(c, topic, [
      if (items.isEmpty) txt(c, '这里已整理完。', tone: muted),
      for (final f in items)
        line(
          c,
          f['summary'],
          "${f['speaker']} · ${f['slot']}",
          tap: () => push(c, FactPage(who, f['id'])),
        ),
    ]);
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
    final others = j
        .rows(who, 'memory')
        .where(
          (o) =>
              o['id'] != id &&
              o['topic'] == f['topic'] &&
              o['slot'] == f['slot'] &&
              o['speaker'] == f['speaker'] &&
              o['status'] != 'ignored',
        );
    return sheet(c, '记忆详情', [
      txt(c, "${f['speaker']}说过 · ${f['topic']}", tone: rust, size: 14),
      const SizedBox(height: 14),
      txt(c, f['summary'], size: 26, weight: FontWeight.bold),
      heading(c, '原话依据'),
      for (final sid in f['sources'])
        if (j.get(who, 'message', sid) case final m?) messageRow(c, who, m),
      if (others.isNotEmpty) ...[
        heading(c, '同一主题的其他说法'),
        for (final o in others)
          line(
            c,
            o['summary'],
            o['status'] == 'past' ? '以前的说法' : '查看原话',
            tap: () => push(c, FactPage(who, o['id'])),
          ),
      ],
      const SizedBox(height: 20),
      if (f['status'] == 'pending')
        primary(
          '确认并采用这条',
          () => guard(c, () async {
            await j.review(who, f, 'saved', f['summary']);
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

/// 原话按真实时间排序，同时间保持稳定顺序。
List<Doc> ordered(Journal j, String who) =>
    j.rows(who, 'message')
      ..sort((a, b) => str(a['time']).compareTo(str(b['time'])));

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
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: msgs.length,
                  itemBuilder: (c, i) => messageRow(c, who, msgs[i]),
                ),
        ),
      ],
    );
  }
}

/// 原话详情只关联同一人物、平台和会话的前后文。
class QuotePage extends StatefulWidget {
  const QuotePage(this.who, this.id, {super.key});
  final String who, id;

  /// 每次进入原话详情时，独立定位到对应的消息。
  @override
  State<QuotePage> createState() => _QuotePageState();
}

class _QuotePageState extends State<QuotePage> {
  final _currentMessage = GlobalKey();

  /// 布局后对齐当前消息的开头，前文过长时也能直接找到原话。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _currentMessage.currentContext;
      if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .34);
    });
  }

  /// 把前后两条和当前消息按时间放在同一段对话内，保留分享及其他原话入口。
  @override
  Widget build(BuildContext c) {
    final who = widget.who, id = widget.id;
    final j = Shelf.of(c), m = j.get(who, 'message', id);
    if (m == null) return sheet(c, '原话', []);
    final name = str(j.get('', 'person', who)?['name']);
    final thread = ordered(j, who)
            .where(
              (x) => x['chat'] == m['chat'] && x['platform'] == m['platform'],
            )
            .toList(),
        i = thread.indexWhere((x) => x['id'] == id);
    final around = thread.sublist(
      (i - 2).clamp(0, thread.length),
      (i + 3).clamp(0, thread.length),
    );
    final linked = [
      ?j.get(who, 'message', str(m['reply'])),
      ...thread.where((x) => x['reply'] == id),
    ];
    final detail = <Widget>[
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 4,
        children: [
          txt(c, '聊天上下文', size: 21, weight: FontWeight.w600),
          txt(c, str(m['platform']), size: 14, tone: muted),
        ],
      ),
      const SizedBox(height: 12),
      DecoratedBox(
        decoration: BoxDecoration(
          color: col(c, _chatSurface),
          border: Border.all(color: col(c, rule)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 16),
          child: Column(
            children: [
              for (var index = 0; index < around.length; index++) ...[
                if (index == 0 ||
                    dateLabel(around[index]['time']) !=
                        dateLabel(around[index - 1]['time']))
                  Padding(
                    padding: EdgeInsets.only(
                      top: index == 0 ? 0 : 8,
                      bottom: 12,
                    ),
                    child: txt(
                      c,
                      dateLabel(around[index]['time']),
                      size: 13,
                      tone: muted,
                    ),
                  ),
                _quoteBubble(
                  c,
                  who,
                  name,
                  around[index],
                  current: around[index]['id'] == id ? _currentMessage : null,
                ),
              ],
              if (around.length == 1)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: txt(c, '当前会话还没有其他原话。', size: 14, tone: muted),
                ),
            ],
          ),
        ),
      ),
      if (m['share'] == true) ...[
        heading(c, '分享内容'),
        line(
          c,
          str(m['title']).isEmpty ? '分享链接' : m['title'],
          str(m['url']).isEmpty ? '导出文件没有附带链接' : m['url'],
          leading: _Cover(m),
          tap: str(m['url']).isEmpty
              ? null
              : () => guard(c, () async {
                  if (demo) {
                    await Clipboard.setData(ClipboardData(text: m['url']));
                    if (c.mounted) await notice(c, '链接已复制');
                  } else {
                    await native.invokeMethod('openURL', m['url']);
                  }
                }),
        ),
      ],
      if (linked.isNotEmpty) ...[
        heading(c, '关联的分享与留言'),
        for (final x in linked) messageRow(c, who, x),
      ],
      const SizedBox(height: 18),
      CupertinoButton.filled(
        // 深色主题的强调色更浅，使用深色纸面对比按钮文字。
        foregroundColor: col(c, paper),
        onPressed: () => push(c, ReplyPage(who, source: m, standalone: true)),
        child: const Text('帮我回', textAlign: TextAlign.center),
      ),
      act('整理这句原话', () => push(c, OrganizePage(who, initial: id))),
    ];
    return sheet(c, '原话', [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: detail,
          ),
        ),
      ),
    ]);
  }
}

const _chatSurface = CupertinoDynamicColor.withBrightness(
  color: Color(0xfff1eee5),
  darkColor: Color(0xff282621),
);
const _ownBubble = CupertinoDynamicColor.withBrightness(
  color: Color(0xffe3ead9),
  darkColor: Color(0xff353f30),
);

/// 以存档的说话人决定位置，当前消息提供文字标记和滚动锚点。
Widget _quoteBubble(
  BuildContext c,
  String who,
  String name,
  Doc message, {
  GlobalKey? current,
}) {
  final own = message['speaker'] == me;
  final side = own ? Alignment.centerRight : Alignment.centerLeft;
  final body = str(message['text']), title = str(message['title']);
  final time = DateTime.tryParse(str(message['time']))?.toLocal();
  final bubble = Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Padding(
        key: current,
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 5),
        child: Wrap(
          alignment: own ? WrapAlignment.end : WrapAlignment.start,
          spacing: 8,
          runSpacing: 2,
          children: [
            txt(
              c,
              own ? me : (name.isEmpty ? '对方' : name),
              size: 13,
              tone: muted,
              weight: FontWeight.w600,
            ),
            if (time != null)
              txt(
                c,
                '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                size: 13,
                tone: muted,
              ),
            if (current != null)
              txt(c, '当前消息', size: 13, tone: rust, weight: FontWeight.w600),
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: col(c, own ? _ownBubble : panel),
          border: Border.all(color: col(c, current == null ? rule : rust)),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(own ? 14 : 4),
            topRight: Radius.circular(own ? 4 : 14),
            bottomLeft: const Radius.circular(14),
            bottomRight: const Radius.circular(14),
          ),
        ),
        child: txt(
          c,
          body.isNotEmpty ? body : (title.isNotEmpty ? title : '分享内容'),
          size: 16,
        ),
      ),
    ],
  );
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: LayoutBuilder(
      builder: (c, bounds) => Align(
        alignment: side,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bounds.maxWidth * .86),
          child: current != null
              ? bubble
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => push(c, QuotePage(who, message['id'])),
                  child: bubble,
                ),
        ),
      ),
    ),
  );
}
