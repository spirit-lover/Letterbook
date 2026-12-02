part of 'app.dart';

/// 人物选择与三大核心工作台（档案手帐 / 聊天原话 / 回复助手）共用根导航。
class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;

  /// 切换或管理人物档案（支持切换、重命名当前人物、新建人物）。
  Future<void> people(Journal j) async {
    final currentId = j.current;
    final id = await choose(context, '人物档案', {
      for (final p in j.rows('', 'person'))
        p['id']: p['id'] == currentId ? '✓ ${p['name']}' : str(p['name']),
      'rename': '修改当前档案称呼',
      '+': '＋ 新建人物档案',
    });
    if (!mounted || id == null) return;
    if (id == '+') {
      await newPerson(j);
    } else if (id == 'rename') {
      final curName = str(j.get('', 'person', currentId)?['name']);
      final next = await askText(
        context,
        '修改档案称呼',
        hint: '她的名字或称呼',
        initial: curName,
      );
      if (next != null) await j.updatePerson(currentId, name: next);
    } else {
      await j.select(id);
    }
    if (mounted) setState(() => tab = 0);
  }

  /// 创建人物档案，仅需输入称呼即可开始。
  Future<void> newPerson(Journal j) async {
    final name = await askText(context, '为谁建立档案？', hint: '她的名字或昵称（如：楠宝）');
    if (name != null) await j.addPerson(name);
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), who = j.current;
    if (who.isEmpty) {
      return sheet(c, '记得', [
        const SizedBox(height: 84),
        Icon(CupertinoIcons.book, size: 54, color: col(c, rust)),
        const SizedBox(height: 26),
        Center(child: txt(c, '你的第一份恋爱档案', size: 30, weight: FontWeight.bold)),
        const SizedBox(height: 10),
        Center(child: txt(c, '导入微信 / 抖音聊天记录，或亲手记下关于她的一切。', tone: muted)),
        const SizedBox(height: 34),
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
                    padding: const EdgeInsets.only(left: 6),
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
                  icon: Icon(CupertinoIcons.doc_text),
                  activeIcon: Icon(CupertinoIcons.doc_text_fill),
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

/// 对齐《女朋友.md》的人物档案活文档首页：单页纵向通读简介、喜好/忌口/雷点表格、可勾选改进项与哄人指南。
class Notebook extends StatefulWidget {
  const Notebook(this.who, {super.key});
  final String who;

  @override
  State<Notebook> createState() => _NotebookState();
}

class _NotebookState extends State<Notebook> {
  String query = '';
  int searchLimit = 100;
  bool expandHealth = false;
  bool expandShares = false;

  /// 编辑顶部核心守护备忘引言。
  Future<void> editMotto(Journal j, String current) async {
    final next = await askText(
      context,
      '核心守护备忘',
      hint: '例如：你要带她走出自我怀疑泥潭，给她足够安全感',
      initial: current,
      allowEmpty: true,
    );
    if (next != null) await j.updatePerson(widget.who, motto: next);
  }

  /// 打开新建条目页面并预定位到目标板块。
  Future<void> addInSection(ProfileSection section) => push<void>(
    context,
    EditProfileItemPage(widget.who, initialSection: section),
  );

  /// 渲染某个板块在活文档中的完整内容（KV 列表 / 双栏表格 / 可勾选 Checklist / 指南卡片）。
  Widget buildSectionBody(
    BuildContext c,
    Journal j,
    ProfileSection section,
    List<Doc> items,
  ) {
    switch (section.layout) {
      case SectionLayout.kv:
        return paperCard(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++)
                Container(
                  decoration: BoxDecoration(
                    border: i == items.length - 1
                        ? null
                        : Border(
                            bottom: BorderSide(color: col(c, rule), width: 0.6),
                          ),
                  ),
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      vertical: 9,
                      horizontal: 2,
                    ),
                    alignment: Alignment.centerLeft,
                    onPressed: () =>
                        push(c, FactPage(widget.who, str(items[i]['id']))),
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          color: col(c, ink),
                          fontFamily: kIsWeb ? 'Roboto' : null,
                          fontSize: 16,
                          height: 1.4,
                        ),
                        children: [
                          if (str(items[i]['slot']).isNotEmpty &&
                              items[i]['slot'] != '手记')
                            TextSpan(
                              text: '${items[i]['slot']}：',
                              style: TextStyle(
                                color: col(c, muted),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          TextSpan(text: str(items[i]['summary'])),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        );

      case SectionLayout.table:
        return docTable(
          c,
          [
            for (final f in items)
              (
                slot: str(f['slot']).isEmpty ? '记录' : str(f['slot']),
                summary: str(f['summary']),
                onTap: () => push(c, FactPage(widget.who, str(f['id']))),
              ),
          ],
          danger: section == ProfileSection.taboos,
        );

      case SectionLayout.checklist:
        // 未完成项排在上方方便日常提醒，已打勾项排在下方柔和归档。
        final orderedItems = [
          ...items.where((f) => f['done'] != true),
          ...items.where((f) => f['done'] == true),
        ];
        return paperCard(
          c,
          Column(
            children: [
              for (var i = 0; i < orderedItems.length; i++)
                docChecklistRow(
                  c,
                  summary: str(orderedItems[i]['summary']),
                  done: orderedItems[i]['done'] == true,
                  showBorder: i < orderedItems.length - 1,
                  onToggle: () => guard(
                    c,
                    () => j.toggleChecklist(
                      widget.who,
                      str(orderedItems[i]['id']),
                    ),
                  ),
                  onTap: () => push(
                    c,
                    FactPage(widget.who, str(orderedItems[i]['id'])),
                  ),
                ),
            ],
          ),
          padding: EdgeInsets.zero,
        );

      case SectionLayout.guide:
        return paperCard(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++)
                Container(
                  decoration: BoxDecoration(
                    border: i == items.length - 1
                        ? null
                        : Border(
                            bottom: BorderSide(color: col(c, rule), width: 0.6),
                          ),
                  ),
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 2,
                    ),
                    alignment: Alignment.centerLeft,
                    onPressed: () =>
                        push(c, FactPage(widget.who, str(items[i]['id']))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (str(items[i]['slot']).isNotEmpty &&
                            items[i]['slot'] != '手记')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: txt(
                              c,
                              str(items[i]['slot']),
                              size: 14,
                              tone: rust,
                              weight: FontWeight.w600,
                            ),
                          ),
                        txt(c, str(items[i]['summary']), size: 16),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        );

      case SectionLayout.events:
      case SectionLayout.shares:
        return const SizedBox.shrink();
    }
  }

  /// 搜索结果与普通分享条目共用简洁行视图。
  Widget _memorySearchRow(BuildContext c, Journal j, Doc f) {
    final sec = sectionOf(f);
    final srcs = f['sources'] as List? ?? const [];
    final m = srcs.isEmpty
        ? const <String, dynamic>{}
        : (j.get(widget.who, 'message', str(srcs.first)) ?? const {});
    final shared = sec == ProfileSection.shares;
    final caption = [
      sec.title,
      if (str(f['slot']).isNotEmpty && !shared) str(f['slot']),
      if (f['startedOn'] != null) '开始于 ${f['startedOn']}',
      if (str(m['platform']).isNotEmpty) str(m['platform']),
    ].join(' · ');
    return line(
      c,
      str(f['summary']),
      caption,
      leading: shared ? _Cover(m) : null,
      tap: () => push(c, FactPage(widget.who, str(f['id']))),
    );
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final who = widget.who;
    final person = j.get('', 'person', who) ?? const {};
    // 展示层兜底校验主体归属，确保男方自述绝不出现在她的个人简介与专属板块中。
    final all = j.rows(who, 'memory').where(isHerValidMemory).toList();
    final pending = all.where((f) => f['status'] == 'pending').toList();
    final saved = all.where((f) => f['status'] == 'saved').toList();
    final unorganized = j.unorganizedMessages(who);
    final activeJob = j.organizeTask;

    final q = query.trim().toLowerCase();
    bool hit(Object? s) => str(s).toLowerCase().contains(q);

    if (q.isNotEmpty) {
      final matched = saved
          .where(
            (f) =>
                hit(f['summary']) ||
                hit(f['slot']) ||
                hit(sectionOf(f).title) ||
                (f['sources'] as List? ?? const []).any(
                  (id) => hit(j.get(who, 'message', str(id))?['text']),
                ),
          )
          .toList();
      final raw = j
          .rows(who, 'message')
          .where((m) => hit(m['text']) || hit(m['title']))
          .toList();
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          CupertinoSearchTextField(
            placeholder: '搜简介、喜好、雷点或聊天原话…',
            onChanged: (v) => setState(() => query = v),
          ),
          heading(c, '档案条目 · ${matched.length}'),
          for (final f in matched.take(searchLimit)) _memorySearchRow(c, j, f),
          heading(c, '聊天原话 · ${raw.length}'),
          for (final m in raw.reversed.take(searchLimit)) messageRow(c, who, m),
          if (raw.length > searchLimit || matched.length > searchLimit)
            act('显示更多结果', () => setState(() => searchLimit += 100)),
          if (raw.isEmpty && matched.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: txt(c, '没有找到匹配的档案或原话。', tone: muted),
            ),
        ],
      );
    }

    final bySection = <ProfileSection, List<Doc>>{};
    for (final f in saved) {
      (bySection[sectionOf(f)] ??= []).add(f);
    }
    final emptySections = [
      for (final s in primaryDocumentSections)
        if ((bySection[s] ?? const []).isEmpty) s,
    ];
    final healthItems = (bySection[ProfileSection.health] ?? const [])
        .reversed
        .toList();
    final shareItems = (bySection[ProfileSection.shares] ?? const [])
        .reversed
        .toList();
    final hasAnyDocContent =
        str(person['motto']).trim().isNotEmpty ||
        primaryDocumentSections.any((s) => (bySection[s] ?? const []).isNotEmpty);

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
      children: [
        Row(
          children: [
            Expanded(
              child: CupertinoSearchTextField(
                placeholder: '搜简介、喜好、雷点或聊天原话…',
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            if (saved.isNotEmpty) ...[
              const SizedBox(width: 8),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(36, 36),
                onPressed: () => guard(c, () async {
                  final md = renderProfileMarkdown(person, saved);
                  await Clipboard.setData(ClipboardData(text: md));
                  if (c.mounted) {
                    await notice(c, '已复制 Markdown 文档', '可直接粘贴保存为 .md 档案文件。');
                  }
                }),
                child: Icon(
                  CupertinoIcons.doc_on_clipboard,
                  size: 20,
                  color: col(c, rust),
                  semanticLabel: '复制 Markdown',
                ),
              ),
            ],
          ],
        ),

        // 存在进行中或暂停的分幕整理任务时置顶显示快捷入口。
        if (activeJob != null && activeJob['who'] == who)
          paperCard(
            c,
            line(
              c,
              activeJob['phase'] == 'paused'
                  ? '档案整理已暂停（已完成 ${(activeJob['done'] as List? ?? const []).length} / ${activeJob['count']} 幕）'
                  : activeJob['phase'] == 'partial'
                  ? '部分对话幕待重试'
                  : '档案整理任务进行中',
              '点此查看进度或继续整理',
              tap: () => push(c, OrganizePage(who)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            margin: const EdgeInsets.only(top: 10),
            accentBorder: true,
          ),

        // 待确认提醒横幅：显著标出有歧义或冲突的说法。
        if (pending.isNotEmpty)
          paperCard(
            c,
            CupertinoButton(
              padding: const EdgeInsets.symmetric(vertical: 4),
              onPressed: () => push(c, PendingFacts(who)),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.exclamationmark_circle_fill,
                    color: col(c, rust),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        txt(
                          c,
                          '${pending.length} 条待确认记录',
                          weight: FontWeight.w600,
                        ),
                        txt(
                          c,
                          '包含新旧冲突、并列追加建议或待核实说法',
                          size: 13,
                          tone: muted,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 15,
                    color: col(c, rust),
                  ),
                ],
              ),
            ),
            margin: const EdgeInsets.only(top: 10),
            accentBorder: true,
          )
        else if (unorganized.isNotEmpty && activeJob == null)
          line(
            c,
            '有 ${unorganized.length} 条新原话尚未提炼',
            '点击按对话幕自动提炼入档',
            tap: () => push(c, OrganizePage(who)),
          ),

        // 文档核心守护备忘引言。
        docMottoBanner(
          c,
          str(person['motto']),
          () => guard(c, () => editMotto(j, str(person['motto']))),
        ),

        // 9 大核心文档板块顺序展示。
        for (final section in primaryDocumentSections)
          if (bySection[section] case final items? when items.isNotEmpty) ...[
            docSectionHeader(
              c,
              section.title,
              badge: section.layout == SectionLayout.checklist
                  ? '${items.where((x) => x['done'] != true).length} 待办 / 共 ${items.length}'
                  : null,
              onAdd: () => addInSection(section),
            ),
            buildSectionBody(c, j, section, items),
          ],

        // 空白手帐引导卡。
        if (!hasAnyDocContent) ...[
          const SizedBox(height: 24),
          paperCard(
            c,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                txt(c, '开始构建她的专属活文档', size: 20, weight: FontWeight.bold),
                const SizedBox(height: 8),
                txt(
                  c,
                  '你可以导入微信（Moect）/ 抖音 / 小红书聊天记录由 AI 自动分幕提炼简介、喜好、忌口、雷点与哄人原则，也可以随时亲手录入。',
                  size: 15,
                  tone: muted,
                ),
                const SizedBox(height: 16),
                primary(
                  unorganized.isNotEmpty
                      ? '整理已导入的 ${unorganized.length} 条原话'
                      : '导入历史聊天记录',
                  () => push(
                    c,
                    unorganized.isNotEmpty ? OrganizePage(who) : ImportPage(who),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: act(
                    '手动写一条档案记录',
                    () => addInSection(ProfileSection.profile),
                    icon: CupertinoIcons.pencil,
                  ),
                ),
              ],
            ),
            padding: const EdgeInsets.all(18),
          ),
        ],

        // 尚未填写的板块收敛为底部轻巧快捷添加胶囊，不堆砌空白占位。
        if (emptySections.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 22, bottom: 8),
            child: txt(c, '补充更多档案板块', size: 14, tone: muted),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in emptySections)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  minimumSize: Size.zero,
                  color: col(c, panel),
                  borderRadius: BorderRadius.circular(18),
                  onPressed: () => addInSection(s),
                  child: txt(c, '＋ ${s.title}', size: 14, tone: rust),
                ),
            ],
          ),
        ],

        // 底部折叠附属区 1：健康与经期记录。
        if (healthItems.isNotEmpty) ...[
          const SizedBox(height: 20),
          line(
            c,
            '${ProfileSection.health.title} · ${healthItems.length} 次',
            expandHealth ? '轻点收起记录' : '按次追踪经期、感冒与明确症状',
            end: Icon(
              expandHealth
                  ? CupertinoIcons.chevron_up
                  : CupertinoIcons.chevron_down,
              size: 15,
              color: col(c, muted),
            ),
            tap: () => setState(() => expandHealth = !expandHealth),
          ),
          if (expandHealth) ...[
            for (final f in healthItems)
              line(
                c,
                str(f['summary']),
                _factCaption(f),
                tap: () => push(c, FactPage(who, str(f['id']))),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: act(
                '新增健康或经期记录',
                () => addInSection(ProfileSection.health),
                icon: CupertinoIcons.add,
              ),
            ),
          ],
        ],

        // 底部折叠附属区 2：分享过的链接与视频卡片。
        if (shareItems.isNotEmpty) ...[
          const SizedBox(height: 12),
          line(
            c,
            '${ProfileSection.shares.title} · ${shareItems.length} 条',
            expandShares ? '轻点收起分享' : '查看微信链接、抖音视频与小红书分享卡片',
            end: Icon(
              expandShares
                  ? CupertinoIcons.chevron_up
                  : CupertinoIcons.chevron_down,
              size: 15,
              color: col(c, muted),
            ),
            tap: () => setState(() => expandShares = !expandShares),
          ),
          if (expandShares)
            for (final f in shareItems.take(50)) _memorySearchRow(c, j, f),
        ],
      ],
    );
  }
}

/// 分享缺图或断网时使用可读纸色占位。
class _Cover extends StatelessWidget {
  const _Cover(this.m);
  final Doc m;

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

/// 显示单条原话来源与说话人，点击进入完整会话上下文。
Widget messageRow(BuildContext c, String who, Doc m) => line(
  c,
  str(m['text']).isNotEmpty ? str(m['text']) : str(m['title']),
  "${m['speaker']} · ${m['platform']} · ${dateLabel(m['time'])}",
  leading: m['share'] == true ? _Cover(m) : null,
  tap: () => push(c, QuotePage(who, str(m['id']))),
);

/// 拼装条目副标题（板块、维度与健康事件起始日）。
String _factCaption(Doc f) => [
  sectionOf(f).title,
  if (str(f['slot']).isNotEmpty) str(f['slot']),
  if (f['startedOn'] != null) '开始于 ${f['startedOn']}',
].join(' · ');

/// 新版待确认对比工作台：内联展示新旧档案对比与原话气泡，支持卡片上一键追加、覆盖或忽略。
class PendingFacts extends StatefulWidget {
  const PendingFacts(this.who, {super.key});
  final String who;

  @override
  State<PendingFacts> createState() => _PendingFactsState();
}

class _PendingFactsState extends State<PendingFacts> {
  ProfileSection? filterSection;
  bool selecting = false;
  final selected = <String>{};

  /// 执行批量采用或批量忽略。
  Future<void> applyBatch(Journal j, List<Doc> items, String status) async {
    final label = status == 'saved' ? '批量采用' : '批量忽略';
    final conflict = status == 'saved' ? j.reviewConflict(items) : null;
    if (conflict != null) {
      await notice(context, '所选项内存在互斥说法', conflict);
      return;
    }
    if (!await confirm(
          context,
          '$label ${items.length} 条记录？',
          status == 'saved' ? '采用后将直接归入人物活文档对应板块。' : '忽略后原话仍保留，后续整理不会重复弹出。',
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

  /// 渲染单张内联对照待确认卡，免进二级详情即可直接完成绝大多数裁决。
  Widget _pendingCard(BuildContext c, Journal j, Doc f) {
    final id = str(f['id']);
    final sec = sectionOf(f);
    final existing = j.conflictingSavedFor(widget.who, f);
    final srcs = f['sources'] as List? ?? const [];
    final quoteMsg = srcs.isEmpty
        ? null
        : j.get(widget.who, 'message', str(srcs.first));
    final canAppend =
        existing != null &&
        isAggregatableSection(sec) &&
        sectionOf(existing) == sec;
    final healthTargets = isHealthMemory(f)
        ? j
              .rows(widget.who, 'memory')
              .where(
                (o) =>
                    o['id'] != id &&
                    o['status'] == 'saved' &&
                    sameMemoryMatter(o, f),
              )
              .toList()
        : const <Doc>[];
    final isChecked = selected.contains(id);

    final badgeText = existing != null
        ? (canAppend ? '${sec.title} · 建议补充合并' : '${sec.title} · 与现有记录不同')
        : (f['direct'] == false ? '${sec.title} · 待核实归属' : '${sec.title} · 新增候选');

    return paperCard(
      c,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(28, 28),
                    onPressed: () => setState(() {
                      if (!selected.remove(id)) selected.add(id);
                    }),
                    child: Icon(
                      isChecked
                          ? CupertinoIcons.check_mark_circled_solid
                          : CupertinoIcons.circle,
                      color: col(c, isChecked ? rust : muted),
                    ),
                  ),
                ),
              Expanded(
                child: txt(
                  c,
                  '$badgeText · ${str(f['slot'])}',
                  size: 13,
                  tone: rust,
                  weight: FontWeight.w600,
                ),
              ),
              if (f['startedOn'] != null)
                txt(c, '开始于 ${f['startedOn']}', size: 12, tone: muted),
            ],
          ),
          const SizedBox(height: 8),
          if (existing != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(9),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: col(c, paper),
                borderRadius: BorderRadius.circular(8),
              ),
              child: txt(
                c,
                '当前档案：${existing['summary']}',
                size: 14,
                tone: muted,
              ),
            ),
          ],
          CupertinoButton(
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
            onPressed: selecting
                ? () => setState(() {
                    if (!selected.remove(id)) selected.add(id);
                  })
                : () => push(c, FactPage(widget.who, id)),
            child: txt(
              c,
              existing != null ? '新提炼值：${f['summary']}' : str(f['summary']),
              size: 17,
              weight: FontWeight.w600,
            ),
          ),
          if (quoteMsg != null) ...[
            const SizedBox(height: 8),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: Size.zero,
              color: col(c, paper),
              borderRadius: BorderRadius.circular(8),
              onPressed: () => push(c, QuotePage(widget.who, str(quoteMsg['id']))),
              child: Row(
                children: [
                  Expanded(
                    child: txt(
                      c,
                      '原话（${quoteMsg['speaker']} · ${quoteMsg['platform']} · ${dateLabel(quoteMsg['time'])}）：${_chatText(quoteMsg)}',
                      size: 13,
                      tone: muted,
                      lines: 3,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 13,
                    color: col(c, muted),
                  ),
                ],
              ),
            ),
          ],
          if (!selecting) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              alignment: WrapAlignment.end,
              children: [
                if (canAppend)
                  act(
                    '合并追加',
                    () => guard(
                      c,
                      () => j.review(widget.who, f, 'append', str(f['summary'])),
                    ),
                    icon: CupertinoIcons.plus_circle,
                  ),
                act(
                  existing != null
                      ? '替换旧值'
                      : isHealthMemory(f)
                      ? '新记一次'
                      : '采用入档',
                  () => guard(
                    c,
                    () => j.review(widget.who, f, 'saved', str(f['summary'])),
                  ),
                  icon: CupertinoIcons.check_mark_circled,
                ),
                if (healthTargets.isNotEmpty)
                  act(
                    '归入上次',
                    () => guard(
                      c,
                      () => j.mergePendingEvent(
                        widget.who,
                        f,
                        healthTargets.first,
                      ),
                    ),
                  ),
                act(
                  '编辑',
                  () => push(c, EditProfileItemPage(widget.who, item: f)),
                ),
                act(
                  '忽略',
                  () => guard(
                    c,
                    () => j.review(widget.who, f, 'ignored', str(f['summary'])),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      margin: const EdgeInsets.only(bottom: 12),
      accentBorder: sec == ProfileSection.taboos,
    );
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final allPending = j
        .rows(widget.who, 'memory')
        .reversed
        .where((f) => f['status'] == 'pending' && isHerValidMemory(f))
        .toList();

    final presentSections = <ProfileSection>{
      for (final f in allPending) sectionOf(f),
    };
    if (filterSection != null && !presentSections.contains(filterSection)) {
      filterSection = null;
    }
    final shown = filterSection == null
        ? allPending
        : allPending.where((f) => sectionOf(f) == filterSection).toList();
    final nonConflictingCount = allPending
        .where((f) => j.conflictingSavedFor(widget.who, f) == null)
        .length;
    final checkedDocs = allPending
        .where((f) => selected.contains(f['id']))
        .toList();

    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      navigationBar: CupertinoNavigationBar(
        backgroundColor: col(c, paper),
        middle: Text('待确认（${allPending.length}）'),
        trailing: allPending.isEmpty
            ? null
            : act(
                selecting ? '完成' : '多选',
                () => setState(() {
                  selecting = !selecting;
                  selected.clear();
                }),
              ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            if (allPending.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!selecting && nonConflictingCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: primary(
                          '一键采用全部无冲突新增项（$nonConflictingCount 条）',
                          () => guard(c, () async {
                            if (!await confirm(
                              c,
                              '采用无冲突记录？',
                              '将自动采用不与现有档案冲突的候选项；存在新旧矛盾的记录仍留在列表供你逐条比对。',
                              yes: '确认采用',
                            )) {
                              return;
                            }
                            final added = await j.acceptNonConflictingPending(
                              widget.who,
                            );
                            if (c.mounted && added > 0) {
                              await notice(c, '已采用 $added 条记录');
                            }
                          }),
                        ),
                      ),
                    if (presentSections.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final s in [null, ...presentSections])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 6,
                                  ),
                                  minimumSize: Size.zero,
                                  color: col(
                                    c,
                                    filterSection == s ? rust : panel,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                  onPressed: () =>
                                      setState(() => filterSection = s),
                                  child: Text(
                                    s == null
                                        ? '全部 (${allPending.length})'
                                        : '${s.title} (${allPending.where((f) => sectionOf(f) == s).length})',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: filterSection == s
                                          ? CupertinoColors.white
                                          : col(c, ink),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: txt(c, '待确认列表已全部处理完毕。', tone: muted))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      itemCount: shown.length,
                      itemBuilder: (c, i) => _pendingCard(c, j, shown[i]),
                    ),
            ),
            if (selecting && shown.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: col(c, panel),
                  border: Border(top: BorderSide(color: col(c, rule))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    act(
                      shown.every((f) => selected.contains(f['id']))
                          ? '取消本页全选'
                          : '本页全选',
                      () => setState(() {
                        final ids = shown.map((f) => str(f['id'])).toList();
                        if (ids.every(selected.contains)) {
                          selected.removeAll(ids);
                        } else {
                          selected.addAll(ids);
                        }
                      }),
                    ),
                    txt(c, '已选 ${checkedDocs.length} 条', size: 14, tone: muted),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        act(
                          '批量忽略',
                          checkedDocs.isEmpty
                              ? null
                              : () => guard(
                                  c,
                                  () => applyBatch(j, checkedDocs, 'ignored'),
                                ),
                        ),
                        act(
                          '批量采用',
                          checkedDocs.isEmpty
                              ? null
                              : () => guard(
                                  c,
                                  () => applyBatch(j, checkedDocs, 'saved'),
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 档案条目详情页：展示完整文字、全部关联聊天原话气泡依据、历史演变说法及编辑删除操作。
class FactPage extends StatelessWidget {
  const FactPage(this.who, this.id, {super.key});
  final String who, id;

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), f = j.get(who, 'memory', id);
    if (f == null) return sheet(c, '档案详情', []);
    final sec = sectionOf(f);
    final name = str(j.get('', 'person', who)?['name']);
    final others = j
        .rows(who, 'memory')
        .where(
          (o) =>
              o['id'] != id &&
              sameMemoryMatter(o, f) &&
              o['status'] != 'ignored',
        )
        .toList();
    final srcs = (f['sources'] as List? ?? const []).map(str).toList();

    return sheet(c, '档案详情', [
      txt(
        c,
        '${sec.title}${str(f['slot']).isNotEmpty ? ' · ${f['slot']}' : ''}',
        tone: rust,
        size: 14,
        weight: FontWeight.w600,
      ),
      const SizedBox(height: 12),
      txt(c, str(f['summary']), size: 24, weight: FontWeight.bold),
      if (f['startedOn'] != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: txt(c, '开始于 ${f['startedOn']}', tone: muted),
        ),
      if (sec.layout == SectionLayout.checklist && f['status'] == 'saved') ...[
        const SizedBox(height: 12),
        act(
          f['done'] == true ? '✓ 已标记完成（点击改回未完成）' : '标记为已完成 [x]',
          () => guard(c, () => j.toggleChecklist(who, id)),
          icon: f['done'] == true
              ? CupertinoIcons.checkmark_square_fill
              : CupertinoIcons.square,
        ),
      ],
      heading(c, '原话依据'),
      if (srcs.isEmpty)
        txt(c, '此条目为手动录入，未关联特定聊天原话。', size: 14, tone: muted)
      else
        for (final sid in srcs)
          if (j.get(who, 'message', sid) case final m?)
            _chatBubble(
              c,
              name,
              m,
              showOrigin: true,
              onTap: () => push(c, QuotePage(who, sid)),
            ),
      if (others.isNotEmpty) ...[
        heading(c, '同一事项的其他或历史记录'),
        for (final o in others)
          line(
            c,
            str(o['summary']),
            o['status'] == 'past' ? '历史旧说法' : _factCaption(o),
            tap: () => push(c, FactPage(who, str(o['id']))),
          ),
      ],
      const SizedBox(height: 22),
      if (f['status'] == 'pending') ...[
        primary(
          isHealthMemory(f) ? '作为一次独立记录采用' : '确认并采用入档',
          () => guard(c, () async {
            await j.review(who, f, 'saved', str(f['summary']));
            if (c.mounted) Navigator.pop(c);
          }),
        ),
        if (isHealthMemory(f))
          for (final target in others.where((o) => o['status'] == 'saved'))
            act(
              '归入：${target['summary']}（${target['startedOn'] ?? '同事项'}）',
              () => guard(c, () async {
                if (!await confirm(c, '归入同一次记录？', '保留这次事件的开始日期和最新原话。')) return;
                await j.mergePendingEvent(who, f, target);
                if (c.mounted) Navigator.pop(c);
              }),
            ),
      ],
      act(
        '编辑板块、维度或内容',
        () => push(c, EditProfileItemPage(who, item: f)),
        icon: CupertinoIcons.pencil,
      ),
      if (f['status'] != 'ignored')
        act(
          f['manual'] == true || srcs.isEmpty ? '删除这条记录' : '忽略并移除此条',
          () => guard(c, () async {
            if (await confirm(
              c,
              '移除这条记录？',
              srcs.isEmpty
                  ? '将从当前档案文档中删除。'
                  : '将从档案中移除，保留聊天原话且后续自动整理不会重复弹出。',
              yes: '移除',
              destructive: true,
            )) {
              if (f['status'] == 'pending') {
                await j.review(who, f, 'ignored', str(f['summary']));
              } else {
                await j.deleteMemory(who, id);
              }
              if (c.mounted) Navigator.pop(c);
            }
          }),
          destructive: true,
        ),
    ]);
  }
}

/// 统一的活文档条目新建与编辑页：支持选择 10 大板块、快捷点选预设槽位及编辑完整正文。
class EditProfileItemPage extends StatefulWidget {
  const EditProfileItemPage(
    this.who, {
    this.item,
    this.initialSection = ProfileSection.profile,
    super.key,
  });
  final String who;
  final Doc? item;
  final ProfileSection initialSection;

  @override
  State<EditProfileItemPage> createState() => _EditProfileItemPageState();
}

class _EditProfileItemPageState extends State<EditProfileItemPage> {
  late ProfileSection section = widget.item == null
      ? widget.initialSection
      : sectionOf(widget.item!);
  late final slotCtrl = TextEditingController(
    text: str(widget.item?['slot']) == '手记' ? '' : str(widget.item?['slot']),
  );
  late final summaryCtrl = TextEditingController(
    text: str(widget.item?['summary']),
  );
  late final dateCtrl = TextEditingController(
    text: str(widget.item?['startedOn']),
  );

  @override
  void dispose() {
    slotCtrl.dispose();
    summaryCtrl.dispose();
    dateCtrl.dispose();
    super.dispose();
  }

  /// 保存手工新增或对已有/待确认记录的修订。
  Future<void> save(Journal j) async {
    final text = summaryCtrl.text.trim();
    if (text.isEmpty) throw const FormatException('请填写具体记录内容。');
    final start = dateCtrl.text.trim();
    if (section == ProfileSection.health &&
        start.isNotEmpty &&
        !validStartDate(start)) {
      throw const FormatException('开始日期请按 YYYY-MM-DD 格式填写（如 2026-10-15）。');
    }
    final existing = widget.item;
    if (existing != null && existing['status'] == 'pending') {
      await j.review(
        widget.who,
        existing,
        'saved',
        text,
        section: section,
        slot: slotCtrl.text.trim(),
      );
    } else {
      await j.upsertMemory(
        widget.who,
        id: existing?['id'] as String?,
        section: section,
        slot: slotCtrl.text.trim(),
        summary: text,
        startedOn: section == ProfileSection.health ? start : null,
      );
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final isChecklist = section.layout == SectionLayout.checklist;
    return sheet(c, widget.item == null ? '记入档案' : '编辑档案条目', [
      heading(c, '所属板块'),
      line(
        c,
        section.title,
        '点击切换档案板块',
        tap: () async {
          final picked = await choose(c, '选择所属板块', {
            for (final s in extractableSections) s.name: s.title,
          });
          if (picked != null && mounted) {
            setState(() {
              section = ProfileSection.values.byName(picked);
            });
          }
        },
      ),
      if (!isChecklist) ...[
        heading(c, '项目 / 维度名称'),
        field(c, slotCtrl, '例如：${section.suggestedSlots.take(3).join('、')}'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in section.suggestedSlots)
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                minimumSize: Size.zero,
                color: col(c, panel),
                borderRadius: BorderRadius.circular(14),
                onPressed: () => setState(() => slotCtrl.text = s),
                child: txt(c, s, size: 13, tone: muted),
              ),
          ],
        ),
      ],
      if (section == ProfileSection.health) ...[
        heading(c, '开始日期（选填）'),
        field(c, dateCtrl, 'YYYY-MM-DD，例如 2026-11-05'),
      ],
      heading(c, isChecklist ? '清单事项内容' : '详细记录内容'),
      field(
        c,
        summaryCtrl,
        isChecklist
            ? '例如：发文字末尾不要加老气 emoji / 欠她一次正式表白'
            : '像写个人文档一样自然填写，同维度多项内容可用逗号分隔',
        lines: 4,
      ),
      const SizedBox(height: 22),
      primary('保存到档案', () => guard(c, () => save(j))),
    ]);
  }
}

/// 原话按真实时间排序，复用 Journal 内部缓存。
List<Doc> ordered(Journal j, String who) => j.orderedMessages(who);

/// 原话页签：支持按平台、分享、未整理状态筛选与关键词检索，并一键进入分幕整理。
class Sources extends StatefulWidget {
  const Sources(this.who, {super.key});
  final String who;

  @override
  State<Sources> createState() => _SourcesState();
}

class _SourcesState extends State<Sources> {
  bool sharesOnly = false;
  bool unorganizedOnly = false;
  String? platformFilter;
  String query = '';

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), who = widget.who;
    final organizedIds = j.organizedMessageIds(who);
    final all = ordered(j, who);
    final unorgCount = all
        .where((m) => !organizedIds.contains(m['id']) && m['share'] != true)
        .length;
    final qLower = query.trim().toLowerCase();
    final msgs = all.reversed
        .where(
          (m) =>
              (!sharesOnly || m['share'] == true) &&
              (!unorganizedOnly ||
                  (!organizedIds.contains(m['id']) && m['share'] != true)) &&
              (platformFilter == null || m['platform'] == platformFilter) &&
              (qLower.isEmpty ||
                  ('${m['text']} ${m['title']}').toLowerCase().contains(
                    qLower,
                  )),
        )
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: txt(c, '原话', size: 30, weight: FontWeight.bold),
                  ),
                  act(
                    unorgCount > 0 ? '整理新原话 ($unorgCount)' : '整理到手帐',
                    () => push(c, OrganizePage(who)),
                    icon: CupertinoIcons.sparkles,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              CupertinoSearchTextField(
                placeholder: '搜索聊天原话或分享标题',
                onChanged: (v) => setState(() => query = v),
              ),
              const SizedBox(height: 4),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    act(
                      platformFilter == null ? '全部平台' : '$platformFilter ▾',
                      () async {
                        final p = await choose(c, '按来源平台筛选', {
                          'all': '全部平台',
                          for (final item in platforms) item: item,
                        });
                        if (p != null && mounted) {
                          setState(
                            () => platformFilter = p == 'all' ? null : p,
                          );
                        }
                      },
                    ),
                    act(
                      unorganizedOnly ? '仅未整理 ✓' : '仅未整理',
                      () => setState(() => unorganizedOnly = !unorganizedOnly),
                    ),
                    act(
                      sharesOnly ? '只看分享 ✓' : '只看分享',
                      () => setState(() => sharesOnly = !sharesOnly),
                    ),
                    const SizedBox(width: 10),
                    txt(c, '${msgs.length} 条', size: 13, tone: muted),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: msgs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      txt(c, '还没有匹配的聊天原话。', tone: muted),
                      if (all.isEmpty) ...[
                        const SizedBox(height: 12),
                        act(
                          '导入微信 / 抖音 / 小红书记录',
                          () => push(c, ImportPage(who)),
                          icon: CupertinoIcons.tray_arrow_down,
                        ),
                      ],
                    ],
                  ),
                )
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

/// 从原话或档案证据进入同一会话的完整双向聊天历史。
class QuotePage extends StatefulWidget {
  const QuotePage(this.who, this.id, {super.key});
  final String who, id;

  @override
  State<QuotePage> createState() => _QuotePageState();
}

class _QuotePageState extends State<QuotePage> {
  late String _current = widget.id, _anchor = widget.id;
  late List<Doc> _thread;
  int _position = 0;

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

  void _jumpTo(String id) => setState(() {
    _current = _anchor = id;
    _position++;
  });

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
                if (kIsWeb || demo) {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (c.mounted) await notice(c, '链接已复制', url);
                } else {
                  await native.invokeMethod('openURL', url);
                }
              }),
              child: content,
            ),
    );
  }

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
                            '提炼这句原话',
                            () => push(c, OrganizePage(who, initial: _current)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CupertinoButton.filled(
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
