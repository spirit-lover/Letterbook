part of 'app.dart';

// 确认、复制提示和人设选择是页内弹层，只有打开另一页才算离页。
final _replyRoutes = RouteObserver<PageRoute<dynamic>>();

/// 每人的输入和参考资料组成独立草稿，候选仅在连续停留本页时显示。
class ReplyPage extends StatefulWidget {
  const ReplyPage(this.who, {super.key, this.source, this.standalone = false});
  final String who;
  final Doc? source;
  final bool standalone;

  /// 编辑器绑定当前人物。
  @override
  State<ReplyPage> createState() => _ReplyState();
}

class _ReplyState extends State<ReplyPage>
    with RouteAware, WidgetsBindingObserver {
  final input = TextEditingController(), notes = TextEditingController();
  final editInput = TextEditingController();
  final screenshots = <Uint8List>[];
  http.Client? replyClient;
  int? editing;
  bool pickingImages = false;
  String persona = 'direct', generatedFor = '';
  List<Doc> options = [];
  Set<String> contextIds = {}, memoryIds = {};
  bool loaded = false, busy = false;
  late Journal j;

  /// 应用切到后台或浏览器标签被隐藏时，也清空输入框与当前候选；进入时不自动聚焦。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 切换页签或打开回复页时主动释放残留焦点，保证默认不自动弹出键盘。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  /// 首次进入只读回人设与参考勾选；输入框默认保持空白，仅从原话点「帮我回」时预填。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    j = Shelf.of(context);
    if (loaded) return;
    loaded = true;
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic>) _replyRoutes.subscribe(this, route);
    final d = j.get(widget.who, 'draft', 'reply');
    persona = str(d?['persona']).isEmpty ? 'direct' : d!['persona'];
    input.text = str(widget.source?['text']);
    notes.clear();
    contextIds = Set<String>.from(d?['context'] ?? []);
    memoryIds = Set<String>.from(d?['memories'] ?? []);
    if (widget.source != null) {
      contextIds.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) guard(context, persist);
      });
    }
  }

  /// 推入任意新页面（含本次参考与管理人设）时立即清空输入框、截图与候选。
  @override
  void didPushNext() => clearSession();

  /// 返回上一页时立即结束请求并清空输入与候选，不等待退出动画完成。
  @override
  void didPop() => clearSession();

  /// 短暂失焦（如弹出键盘）继续保留当前内容，真正隐藏页面或切后台后清空。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      clearSession();
    }
  }

  /// 结束当前模型连接并移除生成和编辑中的候选（打开选图器等页内操作时仅清候选）。
  void clearReplies() {
    if (replyClient == null && options.isEmpty) return;
    replyClient?.close();
    setState(() {
      replyClient = null;
      busy = false;
      options = [];
      generatedFor = '';
      editing = null;
      editInput.clear();
    });
  }

  /// 离开回复页时严格清空输入框、备注、临时截图与候选回复，并收起键盘。
  void clearSession() {
    FocusManager.instance.primaryFocus?.unfocus();
    final hasState =
        replyClient != null ||
        options.isNotEmpty ||
        input.text.isNotEmpty ||
        notes.text.isNotEmpty ||
        screenshots.isNotEmpty ||
        editing != null;
    if (!hasState) return;
    replyClient?.close();
    if (!mounted) {
      replyClient = null;
      input.clear();
      notes.clear();
      editInput.clear();
      screenshots.clear();
      return;
    }
    setState(() {
      replyClient = null;
      busy = false;
      input.clear();
      notes.clear();
      screenshots.clear();
      options = [];
      generatedFor = '';
      editing = null;
      editInput.clear();
    });
  }

  /// 切换页签或人物会卸载本页，同时释放模型连接和输入控制器。
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _replyRoutes.unsubscribe(this);
    replyClient?.close();
    replyClient = null;
    input.dispose();
    notes.dispose();
    editInput.dispose();
    super.dispose();
  }

  /// 仅按人物保存人设和参考资料，输入框内容、备注、截图及候选均不持久化。
  Future<void> persist() => j.saveDraft(widget.who, {
    'persona': persona,
    'context': contextIds.toList(),
    'memories': memoryIds.toList(),
  });

  /// 勾选范围来自当前人物，点完成后才应用改变。
  Future<void> selectContext() async {
    final result = await push<({Set<String> msgs, Set<String> facts})>(
      context,
      ContextPage(
        widget.who,
        contextIds,
        memoryIds,
        source: widget.source?['id'],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      contextIds = result.msgs;
      memoryIds = result.facts;
    });
    await persist();
  }

  /// 打开系统选图器时结束本次候选，取消选择仍保留已添加的截图。
  Future<void> chooseScreenshots() async {
    if (pickingImages || busy) return;
    clearReplies();
    setState(() => pickingImages = true);
    try {
      final added = await pickChatScreenshots();
      if (mounted && added.isNotEmpty) {
        setState(() => screenshots.addAll(added));
      }
    } finally {
      if (mounted) setState(() => pickingImages = false);
    }
  }

  /// 按点击生成时的原话、备注及勾选项拟稿，离页关闭的连接不再更新界面。
  Future<void> generate(Doc p) async {
    if (replyClient != null || pickingImages) return;
    final images = List<Uint8List>.of(screenshots);
    if (input.text.trim().isEmpty && images.isEmpty) {
      throw const FormatException('先写下她的消息，或选择聊天截图。');
    }
    final prompt = input.text,
        instructions = notes.text,
        ctx = ordered(
          j,
          widget.who,
        ).where((m) => contextIds.contains(m['id'])).toList(),
        facts = j
            .rows(widget.who, 'memory')
            .where((f) => memoryIds.contains(f['id']) && f['status'] == 'saved')
            .toList();
    final client = http.Client();
    setState(() {
      replyClient = client;
      busy = true;
    });
    try {
      await persist();
      if (replyClient != client) return;
      final List<Doc> result;
      if (demo) {
        result = [
          {
            'label': '接住感受',
            'text': p['id'] == 'playful'
                ? '辛苦啦，今天的大脑可以下班了。'
                : p['id'] == 'warm'
                ? '听起来你真的挺累的，今晚好好歇歇。'
                : '辛苦了，先歇一会儿吧。',
          },
          {'label': '顺着聊', 'text': '今天哪件事最耗你精力？'},
          {'label': '留点空间', 'text': '晚点想聊了就叫我，我在。'},
        ];
      } else {
        final config = await readConfig(ModelFeature.reply);
        if (replyClient != client) return;
        if (str(config['key']).isEmpty) {
          throw const FormatException('请先在「设置 → 回复助手」配置模型。');
        }
        if (images.isNotEmpty) {
          if (!mounted) return;
          setState(() => busy = false);
          if (!await confirm(
            context,
            '发送 ${images.length} 张截图并拟回复？',
            '所选截图、原话、备注、人设及参考资料将发给 ${modelUri(config['base']).host} 的 ${config['model']}。',
            yes: '生成回复',
          )) {
            return;
          }
        }
        if (replyClient != client) return;
        setState(() => busy = true);
        result = await ModelService(config, client: client).replies(
          p,
          prompt,
          ctx,
          facts,
          screenshots: images,
          notes: instructions,
        );
      }
      // 关闭连接与响应到达可能同时发生，只展示仍属于本页的响应。
      if (replyClient != client) return;
      setState(() {
        options = result;
        editing = null;
        editInput.clear();
        generatedFor = [
          p['name'],
          if (images.isNotEmpty) '${images.length} 张聊天截图',
          if (prompt.isNotEmpty) prompt,
        ].join(' · ');
      });
    } catch (_) {
      // 已离页的连接可能以取消异常结束；仍在本页的错误交给统一提示。
      if (replyClient == client) rethrow;
    } finally {
      if (replyClient == client) {
        client.close();
        setState(() {
          replyClient = null;
          busy = false;
        });
      }
    }
  }

  /// 就地编辑候选，打开编辑框仍属于同一回复页面。
  void edit(int index) => setState(() {
    editing = index;
    editInput.text = options[index]['text'];
  });

  /// 确认后只替换页面上的候选文本，取消时保留生成的原文。
  void finishEdit({required bool save}) {
    if (save && editInput.text.trim().isEmpty) return;
    setState(() {
      if (save) options[editing!]['text'] = editInput.text;
      editing = null;
      editInput.clear();
    });
  }

  /// 将对方原话与给 AI 的要求分开输入，同页可编辑和复制候选。
  @override
  Widget build(BuildContext c) {
    final profiles = j.rows('', 'persona'),
        p = j.get('', 'persona', persona) ?? profiles.first;
    final name = str(j.get('', 'person', widget.who)?['name']);
    final selectedMessages = [
      for (final id in contextIds) ?j.get(widget.who, 'message', id),
    ]..sort((a, b) => str(a['time']).compareTo(str(b['time'])));
    final sections = <Widget>[
      if (!widget.standalone) txt(c, '回复助手', size: 32, weight: FontWeight.bold),
      heading(c, '她的消息'),
      field(
        c,
        input,
        screenshots.isEmpty ? '粘贴她的消息，或在下方选截图' : '可补充截图之外的原话',
        lines: 3,
      ),
      if (screenshots.isNotEmpty)
        screenshotStrip(
          c,
          screenshots,
          busy || pickingImages
              ? null
              : (i) => setState(() => screenshots.removeAt(i)),
        ),
      act(
        pickingImages
            ? '正在读取截图…'
            : screenshots.isEmpty
            ? '添加聊天截图'
            : '继续添加截图',
        busy || pickingImages ? null : () => guard(c, chooseScreenshots),
        icon: CupertinoIcons.photo,
        loading: pickingImages,
      ),
      heading(c, '给 AI 的备注（选填）'),
      field(
        c,
        notes,
        '可补充背景、希望的语气，或提醒 AI 避开哪些话题',
        lines: 2,
      ),
      heading(
        c,
        '我的人设',
        trailing: '管理',
        onTap: () => push(c, const Personas()),
      ),
      line(
        c,
        p['name'],
        p['instruction'],
        tap: () async {
          final id = await choose(c, '切换人设', {
            for (final x in profiles) x['id']: x['name'],
          });
          if (id != null && mounted) {
            setState(() => persona = id);
            await guard(context, persist);
          }
        },
      ),
      heading(c, '本次参考', trailing: '选择', onTap: () => guard(c, selectContext)),
      if (contextIds.isEmpty && memoryIds.isEmpty)
        txt(c, '可选择手帐里的原话和记忆，供这次回复参考。', size: 15, tone: muted),
      for (final m in selectedMessages)
        _chatBubble(c, name, m, showOrigin: true),
      for (final f
          in j
              .rows(widget.who, 'memory')
              .where(
                (f) => memoryIds.contains(f['id']) && f['status'] == 'saved',
              ))
        txt(c, '记忆 · ${f['summary']}', size: 15),
      const SizedBox(height: 20),
      primary(
        busy
            ? '正在拟回复…'
            : demo
            ? '查看演示回复'
            : '生成三种回复',
        busy || pickingImages ? null : () => guard(c, () => generate(p)),
        loading: busy,
      ),
      if (options.isNotEmpty) ...[
        heading(c, demo ? '演示候选 · 固定样例' : '候选回复'),
        txt(c, generatedFor, size: 13, tone: muted, lines: 2),
        for (var i = 0; i < options.length; i++)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.fromLTRB(15, 12, 12, 1),
            decoration: BoxDecoration(
              color: col(c, panel),
              border: Border.all(color: col(c, rule)),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                txt(
                  c,
                  options[i]['label'],
                  tone: rust,
                  size: 14,
                  weight: FontWeight.w600,
                ),
                const SizedBox(height: 8),
                if (editing == i)
                  field(c, editInput, '编辑候选回复', lines: 2)
                else
                  txt(c, options[i]['text']),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: editing == i
                      ? [
                          act('取消', () => finishEdit(save: false)),
                          act('保存', () => finishEdit(save: true)),
                        ]
                      : [
                          act('编辑', () => edit(i)),
                          act(
                            '复制',
                            () => guard(c, () async {
                              await Clipboard.setData(
                                ClipboardData(text: options[i]['text']),
                              );
                              if (c.mounted) await notice(c, '已复制');
                            }),
                          ),
                        ],
                ),
              ],
            ),
          ),
      ],
    ];
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: widget.standalone
          ? sheet(c, '帮我回', sections)
          : ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: sections,
            ),
    );
  }
}

/// 勾选上下文时可以按正文搜索，永远只列出当前手帐。
class ContextPage extends StatefulWidget {
  const ContextPage(this.who, this.msgs, this.facts, {this.source, super.key});
  final String who;
  final String? source;
  final Set<String> msgs, facts;

  /// 取消选择不会覆盖原有草稿。
  @override
  State<ContextPage> createState() => _ContextState();
}

class _ContextState extends State<ContextPage> {
  late final msgs = {...widget.msgs}, facts = {...widget.facts};
  late List<Doc> _history;
  _ChatKey? _chat;
  bool showFacts = false;
  String q = '';

  /// 会话记录只在档案更新时重新排序，勾选时保留列表位置。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _history = ordered(Shelf.of(context), widget.who);
  }

  /// 同一个会话内按时间浏览，查询仍可匹配档案中的所有会话。
  Widget _messageChoices(BuildContext c, Journal j) {
    final name = str(j.get('', 'person', widget.who)?['name']);
    final source = j.get(widget.who, 'message', widget.source ?? '');
    final matches = <_ChatKey, List<Doc>>{};
    final labels = <_ChatKey, String>{};
    final counts = <String, int>{};
    _ChatKey? latest;
    final needle = q.trim().toLowerCase();
    for (final m in _history) {
      final key = _chatKey(m);
      labels.putIfAbsent(key, () {
        final (platform, chat) = key;
        if (chat == 'manual') return '$platform · 本地手记';
        final index = counts.update(platform, (n) => n + 1, ifAbsent: () => 1);
        return '$platform · 导入会话 $index';
      });
      if (needle.isNotEmpty &&
          !str(m['text']).toLowerCase().contains(needle) &&
          !str(m['title']).toLowerCase().contains(needle)) {
        continue;
      }
      (matches[key] ??= []).add(m);
      latest = key;
    }
    if (latest == null) {
      return Center(child: txt(c, '没有匹配的原话。', tone: muted));
    }
    final preferred = _chat ?? (source == null ? null : _chatKey(source));
    final active = matches.containsKey(preferred) ? preferred! : latest;
    final list = matches[active]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (matches.length == 1)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: txt(c, labels[active]!, size: 14, tone: muted),
              )
            else
              act(labels[active]!, () async {
                final keys = matches.keys.toList();
                final id = await choose(c, '切换会话', {
                  for (var i = 0; i < keys.length; i++) '$i': labels[keys[i]]!,
                });
                if (id != null && mounted) {
                  setState(() => _chat = keys[int.parse(id)]);
                }
              }, icon: CupertinoIcons.chevron_down),
            if (msgs.isNotEmpty)
              txt(c, '已选 ${msgs.length} 条', size: 14, tone: muted),
          ],
        ),
        Expanded(
          child: _ChatHistory(
            key: ValueKey((active, q)),
            messages: list,
            startAt: list.indexWhere((m) => m['id'] == widget.source),
            itemBuilder: (c, m) => _chatBubble(
              c,
              name,
              m,
              current: m['id'] == widget.source,
              checked: msgs.contains(m['id']),
              onTap: () => setState(() {
                if (!msgs.remove(m['id'])) msgs.add(m['id']);
              }),
            ),
          ),
        ),
      ],
    );
  }

  /// 记忆仍按摘要勾选，只有原话使用对话时间线。
  Widget _memoryChoices(BuildContext c, Journal j) {
    final needle = q.trim().toLowerCase();
    final list = j
        .rows(widget.who, 'memory')
        .where(
          (v) =>
              v['status'] == 'saved' &&
              (needle.isEmpty ||
                  str(v['summary']).toLowerCase().contains(needle)),
        )
        .toList();
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: list.length,
      itemBuilder: (c, i) {
        final d = list[i];
        return line(
          c,
          str(d['summary']),
          '${d['speaker']} · ${d['topic']}',
          end: Icon(
            facts.contains(d['id'])
                ? CupertinoIcons.check_mark_circled_solid
                : CupertinoIcons.circle,
          ),
          tap: () => setState(() {
            if (!facts.remove(d['id'])) facts.add(d['id']);
          }),
        );
      },
    );
  }

  /// 点完成才交付已选的原话和记忆，切换会话不会丢失选择。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('本次参考'),
        trailing: act('完成', () => Navigator.pop(c, (msgs: msgs, facts: facts))),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              CupertinoSlidingSegmentedControl<bool>(
                groupValue: showFacts,
                children: const {false: Text('前后文'), true: Text('相关记忆')},
                onValueChanged: (v) => setState(() => showFacts = v ?? false),
              ),
              const SizedBox(height: 10),
              CupertinoSearchTextField(
                placeholder: showFacts ? '搜索记忆' : '搜索原话或分享标题',
                onChanged: (v) => setState(() => q = v),
              ),
              Expanded(
                child: showFacts ? _memoryChoices(c, j) : _messageChoices(c, j),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 共享的多行文本编辑页，返回值只在明确保存后交付。
class TextEditor extends StatefulWidget {
  const TextEditor(this.title, this.value, {super.key});
  final String title, value;

  /// 从已有文本开始。
  @override
  State<TextEditor> createState() => _TextEditState();
}

class _TextEditState extends State<TextEditor> {
  late final ctrl = TextEditingController(text: widget.value);

  /// 清理输入资源。
  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  /// 允许直接编辑长文本。
  @override
  Widget build(BuildContext c) => sheet(c, widget.title, [
    field(c, ctrl, '写点什么', lines: 4),
    const SizedBox(height: 20),
    primary('保存', () {
      if (ctrl.text.trim().isNotEmpty) Navigator.pop(c, ctrl.text);
    }),
  ]);
}

/// 人设由所有手帐共用，聊天与草稿仍按人物隔离。
class Personas extends StatelessWidget {
  const Personas({super.key});

  /// 现有人设与自定义人设共用编辑页。
  @override
  Widget build(BuildContext c) => sheet(c, '我的人设', [
    for (final p in Shelf.of(c).rows('', 'persona'))
      line(c, p['name'], p['instruction'], tap: () => push(c, PersonaEdit(p))),
    act(
      '新建人设',
      () => push(c, const PersonaEdit(null)),
      icon: CupertinoIcons.add,
    ),
  ]);
}

class PersonaEdit extends StatefulWidget {
  const PersonaEdit(this.p, {super.key});
  final Doc? p;

  /// 只在保存时更新用户人设。
  @override
  State<PersonaEdit> createState() => _PersonaState();
}

class _PersonaState extends State<PersonaEdit> {
  late final name = TextEditingController(text: widget.p?['name']),
      instruction = TextEditingController(text: widget.p?['instruction']);

  /// 释放表单资源。
  @override
  void dispose() {
    name.dispose();
    instruction.dispose();
    super.dispose();
  }

  /// 允许修改内置人设或创建新的人设。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '编辑人设', [
      heading(c, '人设名称'),
      field(c, name, '例如：像平时的我'),
      heading(c, '说话习惯'),
      field(c, instruction, '例如：短句、不叫昵称，少用表情', lines: 4),
      const SizedBox(height: 18),
      primary(
        '保存人设',
        () => guard(c, () async {
          if (name.text.trim().isEmpty || instruction.text.trim().isEmpty) {
            throw const FormatException('请填写名称和说话习惯。');
          }
          await j.save([
            change('', 'persona', {
              'id': widget.p?['id'] ?? uid(),
              'name': name.text,
              'instruction': instruction.text,
            }),
          ]);
          if (c.mounted) Navigator.pop(c);
        }),
      ),
    ]);
  }
}

/// 按需加载并搜索筛选后的通用多模态模型，退出页面即释放网络连接。
class _ModelCatalog extends StatefulWidget {
  const _ModelCatalog({
    required this.base,
    required this.apiKey,
    required this.selected,
    this.batch = false,
  });
  final bool batch;
  final String base, apiKey, selected;

  /// 页内的查询和筛选只服务于这次选择。
  @override
  State<_ModelCatalog> createState() => _ModelCatalogState();
}

class _ModelCatalogState extends State<_ModelCatalog> {
  final client = http.Client();
  late final catalog = ModelService({
    'base': widget.base,
    'key': widget.apiKey,
  }, client: client).availableModels(batch: widget.batch);
  String query = '';

  /// 返回上一级时关闭尚未结束的目录请求。
  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  /// 大目录按需构建，搜索保持厂家的原始模型 ID。
  @override
  Widget build(BuildContext c) => CupertinoPageScaffold(
    navigationBar: const CupertinoNavigationBar(middle: Text('选择模型')),
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<List<String>>(
          future: catalog,
          builder: (c, s) {
            if (s.hasError) {
              final err = s.error;
              return Center(
                child: txt(
                  c,
                  err is FormatException ? err.message : '读取模型目录失败，请返回重试。',
                ),
              );
            }
            if (!s.hasData) {
              return const Center(child: CupertinoActivityIndicator());
            }
            final all = s.data!;
            if (all.isEmpty) {
              return Center(
                child: txt(
                  c,
                  widget.batch
                      ? '当前账号没有可用于文字整理的批处理模型。'
                      : '当前账号的目录中，没有可确认同时支持文字对话和识图的通用模型。',
                ),
              );
            }
            final matches = all
                .where((id) => id.toLowerCase().contains(query))
                .toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CupertinoSearchTextField(
                  placeholder: '搜索模型 ID',
                  onChanged: (v) =>
                      setState(() => query = v.trim().toLowerCase()),
                ),
                const SizedBox(height: 12),
                txt(
                  c,
                  widget.batch
                      ? '共 ${all.length} 个可用于整理的批处理模型。'
                      : '共 ${all.length} 个通用多模态模型，支持文字对话和识图。',
                  tone: muted,
                  size: 13,
                ),
                Expanded(
                  child: matches.isEmpty
                      ? Center(child: txt(c, '没有匹配的模型。'))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (c, i) => line(
                            c,
                            matches[i],
                            '',
                            end: matches[i] == widget.selected
                                ? const Icon(CupertinoIcons.check_mark)
                                : null,
                            tap: () => Navigator.pop(c, matches[i]),
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// 设置总览按「服务商 API Key」「AI 功能模型」「回复」分组，彻底移除备份导出入口。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// 在返回总览后更新刚保存的服务商密钥或功能模型。
  @override
  State<SettingsPage> createState() => _SettingsState();
}

typedef _SettingsData = ({
  Map<ModelProvider, Doc> providers,
  Map<ModelFeature, Doc> features,
});

class _SettingsState extends State<SettingsPage> {
  late Future<_SettingsData> configs = loadConfigs();

  /// 并行读取全部服务商密钥及生效功能模型，兼容旧版按功能分散存储的密钥。
  Future<_SettingsData> loadConfigs() async {
    final providerEntries = await Future.wait(
      ModelProvider.values.map(
        (p) async => MapEntry(p, await readProviderConfig(p)),
      ),
    );
    final featureEntries = await Future.wait(
      activeModelFeatures.map((f) async => MapEntry(f, await readConfig(f))),
    );
    return (
      providers: Map.fromEntries(providerEntries),
      features: Map.fromEntries(featureEntries),
    );
  }

  /// 在总览显示厂家和模型名，不泄露密钥。
  String modelLabel(Doc config) {
    final model = str(config['model']);
    if (model.isEmpty) return '未配置';
    return '${ModelProvider.fromBase(str(config['base']))?.label ?? '自定义兼容服务'} · $model';
  }

  /// 在总览显示服务商 API Key 配置状态，自定义服务附带域名提示。
  String providerStatus(ModelProvider provider, Doc config) {
    final hasKey = str(config['key']).isNotEmpty;
    if (!hasKey) return '未配置';
    if (provider == ModelProvider.custom) {
      final host = Uri.tryParse(str(config['base']))?.host ?? '';
      return host.isEmpty ? '已配置' : '已配置 · $host';
    }
    return '已配置 API Key';
  }

  /// 进入单个服务商的 API Key 配置页，保存或清除后刷新总览。
  Future<void> editProvider(ModelProvider provider, Doc current) async {
    final saved = await push<bool>(
      context,
      _ProviderKeySettings(provider: provider, initial: current),
    );
    if (saved == true && mounted) {
      setState(() {
        configs = loadConfigs();
      });
    }
  }

  /// 进入单个功能的模型分配页，自动带入已保存的服务商密钥。
  Future<void> editFeature(
    ModelFeature feature,
    Doc current,
    Map<ModelProvider, Doc> providers,
  ) async {
    final saved = await push<bool>(
      context,
      _FeatureModelSettings(
        feature: feature,
        initial: current,
        providerConfigs: providers,
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        configs = loadConfigs();
      });
    }
  }

  /// 包裹纸面卡片，使服务商凭据与功能分配在视觉上清晰分层。
  Widget _card(BuildContext c, List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    decoration: BoxDecoration(
      color: col(c, panel),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: col(c, rule)),
    ),
    child: Column(children: children),
  );

  /// 展示服务商 API Key、功能模型分配与人设管理。
  @override
  Widget build(BuildContext c) => sheet(c, '设置', [
    FutureBuilder<_SettingsData>(
      future: configs,
      builder: (c, s) {
        if (s.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading(c, 'AI 功能模型'),
              line(
                c,
                '读取模型配置失败',
                '轻点重新读取本机配置',
                tap: () => setState(() {
                  configs = loadConfigs();
                }),
              ),
            ],
          );
        }
        if (!s.hasData) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CupertinoActivityIndicator()),
          );
        }
        final data = s.data!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heading(c, '服务商 API Key'),
            txt(
              c,
              '按服务商统一填写 API Key，各功能可直接复用；支持 OpenAI、Google（Gemini）等。',
              size: 13,
              tone: muted,
            ),
            _card(c, [
              for (final p in ModelProvider.values)
                line(
                  c,
                  p.label,
                  providerStatus(p, data.providers[p]!),
                  end: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (str(data.providers[p]!['key']).isNotEmpty)
                        Icon(
                          CupertinoIcons.check_mark_circled_solid,
                          size: 17,
                          color: col(c, rust),
                        ),
                      const SizedBox(width: 6),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: col(c, muted),
                      ),
                    ],
                  ),
                  tap: () => editProvider(p, data.providers[p]!),
                ),
            ]),
            heading(c, 'AI 功能模型'),
            txt(c, '为每个使用场景分配服务商与具体型号。', size: 13, tone: muted),
            _card(c, [
              for (final f in activeModelFeatures)
                line(
                  c,
                  f.label,
                  modelLabel(data.features[f]!),
                  tap: () => editFeature(f, data.features[f]!, data.providers),
                ),
            ]),
          ],
        );
      },
    ),
    heading(c, '回复'),
    _card(c, [
      line(c, '管理人设', '编辑语气、称呼和说话习惯', tap: () => push(c, const Personas())),
    ]),
  ]);
}

/// 独立编辑单个服务商的 API Key（自定义服务同时填写 HTTPS 基础地址）。
class _ProviderKeySettings extends StatefulWidget {
  const _ProviderKeySettings({required this.provider, required this.initial});
  final ModelProvider provider;
  final Doc initial;

  /// 以当前服务商已保存的凭据作为初始值。
  @override
  State<_ProviderKeySettings> createState() => _ProviderKeySettingsState();
}

class _ProviderKeySettingsState extends State<_ProviderKeySettings> {
  bool saving = false;
  late final base = TextEditingController(
    text: widget.provider == ModelProvider.custom
        ? str(widget.initial['base'])
        : widget.provider.base,
  );
  late final keyInput = TextEditingController(text: str(widget.initial['key']));

  /// 释放明文输入控制器。
  @override
  void dispose() {
    base.dispose();
    keyInput.dispose();
    super.dispose();
  }

  /// 保存或清空该服务商的 API Key。
  Future<void> saveKey({bool clear = false}) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await writeProviderConfig(
        widget.provider,
        clear ? '' : keyInput.text,
        customBase: widget.provider == ModelProvider.custom ? base.text : null,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, true);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  /// 提供服务商说明、密钥输入及一键清除操作。
  @override
  Widget build(BuildContext c) {
    final isCustom = widget.provider == ModelProvider.custom;
    final hasExisting = str(widget.initial['key']).isNotEmpty;
    final hint = switch (widget.provider) {
      ModelProvider.google => '输入 Google AI Studio 的 Gemini API Key',
      ModelProvider.openai => '输入 OpenAI API Key（可用于识图、回复和批处理整理）',
      _ => '输入此服务商的 API Key',
    };
    return sheet(c, widget.provider.label, [
      if (widget.provider == ModelProvider.google)
        txt(
          c,
          '通过 Google 官方 OpenAI 兼容接口接入 Gemini 多模态模型，保存后可在「截图识别」和「回复助手」中选择使用。',
          size: 14,
          tone: muted,
        ),
      if (kIsWeb)
        txt(c, '配置仅保存在当前浏览器标签页的会话存储中，关闭标签页后自动清除。', size: 13, tone: muted),
      if (isCustom) ...[
        heading(c, '兼容接口地址'),
        field(c, base, 'HTTPS 基础地址，例如 https://example.com/v1'),
      ] else
        line(c, '接口地址', widget.provider.base),
      heading(c, 'API Key'),
      field(
        c,
        keyInput,
        hint,
        secret: true,
        onChange: (_) => setState(() {}),
      ),
      const SizedBox(height: 18),
      primary(
        saving ? '正在保存…' : '保存 API Key',
        saving ||
                keyInput.text.trim().isEmpty ||
                (isCustom && base.text.trim().isEmpty)
            ? null
            : () => guard(c, () => saveKey()),
        loading: saving,
      ),
      if (hasExisting)
        act(
          '清除此服务商 API Key',
          saving
              ? null
              : () => guard(c, () async {
                  if (await confirm(
                        c,
                        '清除 ${widget.provider.label} 的 API Key？',
                        '清除后将不再自动填充，已单独保存的功能配置不受影响。',
                        yes: '清除',
                      ) &&
                      mounted) {
                    await saveKey(clear: true);
                  }
                }),
        ),
    ]);
  }
}

/// 编辑单个功能的模型和密钥，支持自动复用服务商已保存的 API Key。
class _FeatureModelSettings extends StatefulWidget {
  const _FeatureModelSettings({
    required this.feature,
    required this.initial,
    this.providerConfigs = const {},
  });
  final ModelFeature feature;
  final Doc initial;
  final Map<ModelProvider, Doc> providerConfigs;

  /// 新表单以当前功能的有效配置为初始草稿。
  @override
  State<_FeatureModelSettings> createState() => _FeatureModelSettingsState();
}

class _FeatureModelSettingsState extends State<_FeatureModelSettings> {
  bool saving = false;
  late final base = TextEditingController(
    text: widget.feature == ModelFeature.batch
        ? ModelProvider.openai.base
        : str(widget.initial['base']),
  );
  late final keyInput = TextEditingController(text: str(widget.initial['key']));
  late String model = str(widget.initial['model']);
  late ModelProvider? provider = ModelProvider.fromBase(base.text);

  /// 若当前功能尚未填过密钥，则自动尝试复用对应服务商已保存的 API Key。
  @override
  void initState() {
    super.initState();
    final current = provider;
    if (current != null && keyInput.text.trim().isEmpty) {
      final cached = widget.providerConfigs[current];
      if (cached != null && str(cached['key']).isNotEmpty) {
        keyInput.text = str(cached['key']);
        if (current == ModelProvider.custom && base.text.trim().isEmpty) {
          base.text = str(cached['base']);
        }
      } else {
        readProviderConfig(current).then((doc) {
          if (!mounted || keyInput.text.trim().isNotEmpty) return;
          if (str(doc['key']).isNotEmpty) {
            setState(() {
              keyInput.text = str(doc['key']);
              if (current == ModelProvider.custom && base.text.trim().isEmpty) {
                base.text = str(doc['base']);
              }
            });
          }
        });
      }
    }
  }

  /// 更换厂家时优先自动填充该厂家已保存的 API Key，避免重复粘贴，并重置模型选择。
  Future<void> pickProvider() async {
    final name = await choose(context, '选择模型厂家', {
      for (final item in ModelProvider.values) item.name: item.label,
    });
    if (!mounted || name == null || name == provider?.name) return;
    final next = ModelProvider.values.byName(name);
    final saved =
        widget.providerConfigs[next] ?? await readProviderConfig(next);
    if (!mounted) return;
    setState(() {
      provider = next;
      base.text = next == ModelProvider.custom ? str(saved['base']) : next.base;
      model = '';
      keyInput.text = str(saved['key']);
    });
  }

  /// 目录页独立持有这次请求，返回或查询失败时保留原表单。
  Future<void> pickModel() async {
    modelUri(base.text);
    final value = await push<String>(
      context,
      _ModelCatalog(
        base: base.text,
        apiKey: keyInput.text,
        selected: model,
        batch: widget.feature == ModelFeature.batch,
      ),
    );
    if (mounted && value != null) setState(() => model = value);
  }

  /// 擦除编辑器中的明文引用。
  @override
  void dispose() {
    base.dispose();
    keyInput.dispose();
    super.dispose();
  }

  /// 选择其他功能或退出此页均不会把本页密钥误用到不同厂家。
  @override
  Widget build(BuildContext c) {
    final selected = provider;
    return sheet(
      c,
      widget.feature == ModelFeature.batch
          ? '整理到手帐模型'
          : '${widget.feature.label}模型',
      [
        if (widget.feature == ModelFeature.batch)
          txt(
            c,
            '用于将聊天原话整理到手帐。少量原话即时整理，多批原话由 OpenAI Batch 在后台处理。',
            size: 14,
            tone: muted,
          ),
        if (kIsWeb)
          txt(
            c,
            '获取模型会向所选厂家验证 Key。配置仅保存在当前标签页，回复仍为演示。',
            size: 14,
            tone: muted,
          ),
        line(
          c,
          '模型厂家',
          selected?.label ?? '请选择厂家',
          tap: widget.feature == ModelFeature.batch ? null : pickProvider,
        ),
        if (selected == ModelProvider.custom) ...[
          heading(c, '兼容接口地址'),
          field(
            c,
            base,
            'HTTPS 基础地址',
            onChange: (_) {
              // 地址改变后不得沿用旧域名的凭据和可见模型。
              setState(() {
                keyInput.clear();
                model = '';
              });
            },
          ),
        ],
        if (selected != null && base.text.trim().isNotEmpty) ...[
          heading(c, 'API Key'),
          field(
            c,
            keyInput,
            selected == ModelProvider.google
                ? '输入 Google AI Studio 的 Gemini API Key'
                : '输入此厂家的 API Key',
            secret: true,
            onChange: (_) => setState(() => model = ''),
          ),
          if (keyInput.text.trim().isNotEmpty)
            line(
              c,
              '获取并选择模型',
              model.isEmpty ? '查询此 Key 可见的模型' : model,
              tap: () => guard(c, pickModel),
            ),
          const SizedBox(height: 12),
          primary(
            saving ? '正在保存…' : '保存模型配置',
            saving || model.isEmpty || keyInput.text.trim().isEmpty
                ? null
                : () => guard(c, () async {
                    if (saving) return;
                    setState(() => saving = true);
                    try {
                      await writeConfig(
                        widget.feature,
                        base.text,
                        model,
                        keyInput.text,
                      );
                      if (c.mounted && ModalRoute.of(c)?.isCurrent == true) {
                        Navigator.pop(c, true);
                      }
                    } finally {
                      if (mounted) setState(() => saving = false);
                    }
                  }),
            loading: saving,
          ),
        ],
      ],
    );
  }
}
