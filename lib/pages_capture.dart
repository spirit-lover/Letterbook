part of 'app.dart';

/// 手动录入和设备截图共用可校对的原话编辑列表。
class CapturePage extends StatefulWidget {
  const CapturePage(this.who, {super.key});
  final String who;

  /// 初始只创建一条空白原话。
  @override
  State<CapturePage> createState() => _CaptureState();
}

class _CaptureState extends State<CapturePage> {
  String platform = '微信';
  String? topic;
  bool reading = false;
  final lines = <({TextEditingController input, String speaker})>[
    (input: TextEditingController(), speaker: her),
  ];
  final title = TextEditingController();

  /// 清理动态截图文本控制器。
  @override
  void dispose() {
    for (final l in lines) {
      l.input.dispose();
    }
    title.dispose();
    super.dispose();
  }

  /// 让旧输入框先脱离界面，再释放控制器，兼容正在编辑的行被移除。
  void removeRows(int start, int end) {
    final removed = lines.sublist(start, end);
    lines.removeRange(start, end);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final row in removed) {
        row.input.dispose();
      }
    });
  }

  /// 一次清空本页的所有原话，保留已保存的记录和一个可继续输入的空行。
  Future<void> clearAll() async {
    if (lines.length == 1 && lines.first.input.text.isEmpty) return;
    if (!await confirm(context, '移除全部原话？', '这会清空本页尚未保存的原话。', yes: '全部移除') ||
        !mounted) {
      return;
    }
    setState(() {
      removeRows(0, lines.length);
      lines.add((input: TextEditingController(), speaker: her));
    });
  }

  /// 确认图片的接收方后识别外层聊天气泡，只将成功解析的对话追加到草稿。
  Future<void> scan() async {
    setState(() => reading = true);
    try {
      if (demo) {
        throw const FormatException('请在 iPhone 上使用 AI 截图识别；演示页可直接输入原话。');
      }
      final config = await readConfig(ModelFeature.screenshot);
      if (!mounted) return;
      if (str(config['key']).trim().isEmpty ||
          str(config['model']).trim().isEmpty) {
        throw const FormatException('请先在「设置 → 截图识别」选择支持图片输入的模型并保存 API Key。');
      }
      final host = modelUri(str(config['base'])).host;
      final jpeg = await pickChatScreenshot();
      if (!mounted || jpeg == null) return;
      if (!await confirm(
            context,
            '用 AI 识别这张截图？',
            '所选完整截图将发给 $host 的 ${config['model']}。识别出的聊天原话可校对后保存。',
            yes: '识别对话',
          ) ||
          !mounted) {
        return;
      }
      final result = await ModelService(config).chatBubbles(jpeg, platform);
      if (!mounted) return;
      if (result.isEmpty) {
        throw const FormatException('没有识别到清晰的双人文字气泡，请选择另一张聊天截图。');
      }
      setState(() {
        if (lines.length == 1 && lines.first.input.text.isEmpty) {
          removeRows(0, 1);
        }
        for (final v in result) {
          lines.add((
            input: TextEditingController(text: v.text),
            speaker: v.speaker,
          ));
        }
      });
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  /// 原文与手动指定的分类同时保留；分享链接只通过显式粘贴获取。
  Future<void> save(Journal j) async {
    final messages = <Doc>[];
    for (final l in lines) {
      if (l.input.text.trim().isEmpty) continue;
      final url = firstUrl(l.input.text);
      messages.add(
        manualMessage(
          platform,
          l.speaker,
          l.input.text,
          title: url.isEmpty ? '' : title.text.trim(),
          url: url,
        ),
      );
    }
    if (messages.isEmpty) throw const FormatException('请写下至少一句原话。');
    await j.importMessages(widget.who, messages, manualTopic: topic);
    if (mounted) Navigator.pop(context);
  }

  /// 录入正文、来源、归属和可选分类。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '记一条', [
      heading(c, '来自哪里'),
      CupertinoSlidingSegmentedControl<String>(
        groupValue: platform,
        children: {
          for (final p in platforms)
            p: Padding(padding: const EdgeInsets.all(7), child: Text(p)),
        },
        onValueChanged: (v) {
          if (!reading && v != null) setState(() => platform = v);
        },
      ),
      Row(
        children: [
          Expanded(child: heading(c, '原话')),
          act('全部移除', reading ? null : clearAll),
        ],
      ),
      for (var i = 0; i < lines.length; i++) ...[
        Row(
          children: [
            Expanded(
              child: act(
                '${lines[i].speaker}说的 ⇄',
                () => setState(
                  () => lines[i] = (
                    input: lines[i].input,
                    speaker: lines[i].speaker == her ? me : her,
                  ),
                ),
              ),
            ),
            if (lines.length > 1)
              act('移除此行', () => setState(() => removeRows(i, i + 1))),
          ],
        ),
        field(c, lines[i].input, '粘贴原话或分享链接', lines: 2),
      ],
      act(
        reading ? '正在识别…' : '从截图识别',
        reading ? null : () => guard(c, scan),
        icon: CupertinoIcons.photo,
      ),
      heading(c, '分享标题（可选）'),
      field(c, title, '例如：溪边的周末露营地'),
      line(
        c,
        topic ?? '只保存原话',
        '也可以指定分类，直接写进手帐。',
        tap: () async {
          final v = await choose(c, '保存位置', {
            'none': '只保存原话',
            for (final t in topics.take(5)) t: t,
          });
          if (v != null && mounted) {
            setState(() => topic = v == 'none' ? null : v);
          }
        },
      ),
      const SizedBox(height: 20),
      primary(
        '保存到${j.get('', 'person', widget.who)?['name']}的手帐',
        reading ? null : () => guard(c, () => save(j)),
      ),
    ]);
  }
}

/// 两步导入先选会话，再核对本人账号、原话和引用。
class ImportPage extends StatefulWidget {
  const ImportPage(this.who, {super.key});
  final String who;

  /// 暂存预览，用户确认前不写入。
  @override
  State<ImportPage> createState() => _ImportState();
}

class _ImportState extends State<ImportPage> {
  List<Conversation> chats = [];
  Conversation? chat;
  String? self;
  bool loading = false;
  Map<String, String> links = {};

  /// 采用已确认过的账号映射，避免把只有对方发言的历史认成自己。
  void pick(Journal j, Conversation v) {
    setState(() {
      chat = v;
      links = {};
      self = j.get('', 'mapping', v.key)?['self'] ?? v.suggestedMe;
    });
  }

  /// 文件读取和解析离开 UI 线程，避免长对话阻塞触控。
  Future<void> read(Journal j) async {
    setState(() => loading = true);
    try {
      String? input;
      if (demo) {
        input = jsonEncode({
          'session': {
            'accountId': 'sample',
            'type': '私聊',
            'displayName': '演示好友',
          },
          'messages': [
            {
              'senderUsername': 'self',
              'senderDisplayName': '我',
              'isSend': 1,
              'content': '周五我来订位。',
              'createTime': 1792200000,
            },
            {
              'senderUsername': 'sample',
              'senderDisplayName': '演示好友',
              'isSend': 0,
              'content': '我喜欢桂花乌龙。',
              'createTime': 1792200100,
            },
          ],
        });
      } else {
        input = await native.invokeMethod<String>('pickJSON');
      }
      if (input == null) return;
      final result = await compute(parseExport, input);
      if (!mounted) return;
      setState(() => chats = result);
      pick(j, result.first);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// 选中一条留言后，可以人工关联同会话内的分享卡片。
  Future<void> link(Conversation v) async {
    final msgs = v.messages.where((m) => m['share'] != true).toList(),
        shares = v.messages.where((m) => m['share'] == true).toList();
    final a = await push<Doc>(context, MessagePicker('选一条留言', msgs));
    if (!mounted || a == null) return;
    final b = await push<Doc>(context, MessagePicker('这句话提到哪个分享？', shares));
    if (b != null && mounted) setState(() => links[a['id']] = b['id']);
  }

  /// 把用户确认的账号映射和消息一起提交，绑定冲突不会写入错误档案。
  Future<void> commit(Journal j, Conversation v) async {
    if (self == null) throw const FormatException('请先确认哪个账号是你。');
    final mapped = j.get('', 'mapping', v.key),
        target = str(mapped?['person']).isEmpty
            ? widget.who
            : str(mapped?['person']);
    final rows = v.resolve(self!);
    for (final m in rows) {
      if (links.containsKey(m['id'])) m['reply'] = links[m['id']];
    }
    final added = await j.importMessages(
      target,
      rows,
      manualLinks: links,
      mapping: {'id': v.key, 'self': self, 'person': target},
    );
    if (target != j.current) await j.select(target);
    if (!mounted) return;
    final go = await confirm(
      context,
      '已导入 $added 条原话',
      '${rows.length - added} 条已存在。现在可选择要发给模型的片段。',
      yes: '整理到手帐',
    );
    if (!mounted) return;
    if (go) {
      await Navigator.of(context).pushReplacement(
        CupertinoPageRoute(
          builder: (_) => OrganizePage(
            target,
            importIds: rows.map((m) => m['id'] as String).toSet(),
          ),
        ),
      );
    } else {
      Navigator.pop(context);
    }
  }

  /// 显示选中的双人会话及样例；多个会话不会混入同一本手帐。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), v = chat;
    final dates =
        v?.messages
            .map((m) => str(m['time']))
            .where((x) => x.isNotEmpty)
            .toList()
          ?..sort();
    final assigned = v == null
        ? ''
        : str(j.get('', 'mapping', v.key)?['person']);
    return sheet(c, '导入历史', [
      txt(c, '选择聊天导出文件', size: 25, weight: FontWeight.bold),
      const SizedBox(height: 8),
      txt(c, '支持 WeFlow 普通 JSON 和 DouyinDataReview 好友聊天 JSON。', tone: muted),
      const SizedBox(height: 18),
      primary(
        loading
            ? '正在读取…'
            : demo
            ? '载入虚构示例文件'
            : '从「文件」选择 JSON',
        loading ? null : () => guard(c, () => read(j)),
      ),
      if (v != null) ...[
        heading(c, '确认会话'),
        line(
          c,
          v.name,
          '${v.platform} · ${v.messages.length} 条原话',
          tap: chats.length < 2
              ? null
              : () async {
                  final id = await choose(c, '选择会话', {
                    for (final x in chats) x.chat: x.name,
                  });
                  if (id != null && mounted) {
                    pick(j, chats.firstWhere((x) => x.chat == id));
                  }
                },
        ),
        line(
          c,
          '归入 ${j.get('', 'person', assigned.isEmpty ? widget.who : assigned)?['name']}',
          dates == null || dates.isEmpty
              ? '日期未知'
              : '${dateLabel(dates.first)} — ${dateLabel(dates.last)}',
        ),
        line(
          c,
          self == null ? '哪个账号是我？' : '我 · ${v.accounts[self] ?? '未出现在本段的本人'}',
          '确认双方身份后导入',
          tap: () async {
            final id = await choose(c, '哪个账号是我？', {
              for (final a in v.accounts.entries) a.key: '${a.value}（${a.key}）',
              if (v.accounts.length == 1) '@absent': '我没有出现在这段对话里',
            });
            if (id != null && mounted) setState(() => self = id);
          },
        ),
        heading(c, '样例原话'),
        for (final m in v.messages.take(4))
          line(
            c,
            m['text'],
            '${v.accounts[m['account']]} · ${dateLabel(m['time'])}',
          ),
        if (v.skipped > 0)
          txt(c, '跳过 ${v.skipped} 条系统消息或缺少必要字段的记录。', tone: muted, size: 14),
        if (v.messages.any((m) => m['share'] == true) &&
            v.messages.any((m) => m['share'] != true))
          act('关联分享与留言（${links.length}）', () => link(v)),
        const SizedBox(height: 18),
        primary(
          '确认导入',
          self == null ? null : () => guard(c, () => commit(j, v)),
        ),
      ],
    ]);
  }
}

/// 通过搜索从当前会话中选择一条来源记录。
class MessagePicker extends StatefulWidget {
  const MessagePicker(this.title, this.items, {super.key});
  final String title;
  final List<Doc> items;

  /// 保留搜索条件。
  @override
  State<MessagePicker> createState() => _PickerState();
}

class _PickerState extends State<MessagePicker> {
  String q = '';

  /// 逐行懒加载匹配结果。
  @override
  Widget build(BuildContext c) {
    final matches = widget.items
        .where((v) => '${v['text']} ${v['title']}'.contains(q))
        .toList();
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(middle: Text(widget.title)),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: CupertinoSearchTextField(
                onChanged: (v) => setState(() => q = v),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: matches.length,
                itemBuilder: (c, i) => line(
                  c,
                  '${matches[i]['text']}',
                  dateLabel(matches[i]['time']),
                  tap: () => Navigator.pop(c, matches[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 整理前用户可对照即将发送的原文，每批最多 20 条。
class OrganizePage extends StatefulWidget {
  const OrganizePage(this.who, {this.initial, this.importIds, super.key});
  final String who;
  final String? initial;
  final Set<String>? importIds;

  /// 可从详情以单句为初选，也可选整次导入。
  @override
  State<OrganizePage> createState() => _OrganizeState();
}

class _OrganizeState extends State<OrganizePage> {
  late Set<String> ids = widget.initial == null ? {} : {widget.initial!};
  bool busy = false;
  String progress = '';
  String q = '';

  /// 每批成功后即落库，网络失败时保留已处理结果和剩余选择。
  Future<void> run(Journal j, List<Doc> messages) async {
    if (demo) throw const FormatException('浏览器演示只展示虚构档案。真机配置模型后可整理所选原话。');
    final who = widget.who;
    final config = await readConfig(ModelFeature.memory),
        service = ModelService(config);
    if (str(config['key']).isEmpty) {
      throw const FormatException('请先在「设置 → 记忆整理」配置模型。');
    }
    if (!mounted ||
        !await confirm(
          context,
          '发送所选 ${messages.length} 条原话？',
          '发送到 ${modelUri(config['base']).host} 的 ${config['model']}。内容包括勾选的原文、说话人、日期与分享标题。',
          yes: '开始整理',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      for (var i = 0; i < messages.length; i += 20) {
        final batch = messages.skip(i).take(20).toList();
        if (mounted) {
          setState(
            () => progress =
                '正在整理 ${i + 1}–${i + batch.length} / ${messages.length}',
          );
        }
        final facts = await service.extract(batch);
        await j.archive(who, batch, facts);
        if (mounted) {
          setState(() => ids.removeAll(batch.map((m) => m['id'] as String)));
        }
      }
      if (mounted) {
        await notice(context, '整理完成', '有明确依据的事实已收录。有歧义的内容可在手帐首页确认。');
        if (mounted) Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 所有待发送原话在当前页可见，未选中的资料不会发送。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final all = ordered(
      j,
      widget.who,
    ).where((m) => widget.importIds?.contains(m['id']) ?? true).toList();
    final shown = all.reversed
        .where((m) => str(m['text']).contains(q))
        .toList();
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('整理到手帐')),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              CupertinoSearchTextField(
                placeholder: '筛选要发给模型的片段',
                onChanged: (v) => setState(() => q = v),
              ),
              Row(
                children: [
                  act(
                    '选中筛选结果',
                    busy
                        ? null
                        : () => setState(
                            () =>
                                ids.addAll(shown.map((v) => v['id'] as String)),
                          ),
                  ),
                  const Spacer(),
                  act('清空', busy ? null : () => setState(() => ids.clear())),
                ],
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (c, i) {
                    final m = shown[i];
                    return line(
                      c,
                      m['text'],
                      '${m['speaker']} · ${m['platform']} · ${dateLabel(m['time'])}',
                      end: Icon(
                        ids.contains(m['id'])
                            ? CupertinoIcons.check_mark_circled_solid
                            : CupertinoIcons.circle,
                      ),
                      tap: busy
                          ? null
                          : () => setState(() {
                              if (!ids.remove(m['id'])) ids.add(m['id']);
                            }),
                    );
                  },
                ),
              ),
              primary(
                busy ? progress : '整理所选 ${ids.length} 条',
                busy || ids.isEmpty
                    ? null
                    : () => guard(
                        c,
                        () => run(
                          j,
                          all.where((m) => ids.contains(m['id'])).toList(),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
