part of 'app.dart';

/// 记一条：支持「聊天截图逐张识别校对」与「直接手写记入档案」双通道。
class CapturePage extends StatefulWidget {
  const CapturePage(this.who, {super.key});
  final String who;

  @override
  State<CapturePage> createState() => _CaptureState();
}

enum _CaptureTask { picking, recognizing, saving }

class _CaptureState extends State<CapturePage> {
  bool directNoteMode = false;
  String platform = '微信';
  String? manualSection;
  bool autoExtractOnSave = false;
  _CaptureTask? task;
  String scanLabel = '';
  final images = <Uint8List>[];
  final lines = <({String speaker, String text})>[];

  // 手写直录表单控制器。
  ProfileSection noteSection = ProfileSection.profile;
  final slotCtrl = TextEditingController();
  final summaryCtrl = TextEditingController();

  @override
  void dispose() {
    slotCtrl.dispose();
    summaryCtrl.dispose();
    super.dispose();
  }

  /// 选择单张或多张聊天截图，支持分次追加。
  Future<void> addImages() async {
    if (task != null) return;
    setState(() => task = _CaptureTask.picking);
    try {
      final added = await pickChatScreenshots();
      if (mounted && added.isNotEmpty) setState(() => images.addAll(added));
    } finally {
      if (mounted) setState(() => task = null);
    }
  }

  /// 按顺序逐张调用截图识别模型，失败时保留已成功的气泡并可对剩余图片重试。
  Future<void> scan() async {
    if (task != null || images.isEmpty) return;
    final total = images.length;
    setState(() {
      task = _CaptureTask.recognizing;
      scanLabel = '正在读取模型配置…';
    });
    try {
      final config = await readConfig(ModelFeature.screenshot);
      if (!mounted) return;
      if (str(config['key']).trim().isEmpty ||
          str(config['model']).trim().isEmpty) {
        throw const FormatException('请先在「设置 → 截图识别」配置支持图片输入的模型和 API Key。');
      }
      final host = modelUri(str(config['base'])).host;
      setState(() => task = null);
      if (!await confirm(
            context,
            '识别 $total 张截图？',
            '将按顺序发给 $host 的 ${config['model']}，每张调用一次。识别后可逐条校对。',
            yes: '识别对话',
          ) ||
          !mounted) {
        return;
      }
      final service = ModelService(config);
      var empty = 0;
      for (var i = 1; i <= total; i++) {
        setState(() {
          task = _CaptureTask.recognizing;
          scanLabel = '正在识别第 $i / $total 张…';
        });
        final List<({String speaker, String text})> result;
        try {
          result = await service.chatBubbles(images.first, platform);
        } on FormatException catch (e) {
          throw FormatException(
            '第 $i / $total 张识别失败：${e.message} 已成功的原话已保留，可重试剩余截图。',
          );
        }
        if (!mounted) return;
        if (result.isEmpty) empty++;
        setState(() {
          images.removeAt(0);
          lines.addAll(result);
        });
      }
      if (empty > 0 && mounted) {
        setState(() => task = null);
        await notice(context, '识别已结束', '$empty 张截图没有清晰的对话气泡。');
      }
    } finally {
      if (mounted) setState(() => task = null);
    }
  }

  /// 校对单条识别结果：支持修改文字、翻转说话人、在下方补录或移除。
  Future<void> editLine(int i) async {
    final row = lines[i];
    final action = await choose(context, '校对这条原话', {
      'edit': '修改文字',
      'speaker': '改为${row.speaker == her ? me : her}说的',
      'insert': '在下方补一条',
      'delete': '移除此条',
    });
    if (!mounted || action == null) return;
    if (action == 'delete') {
      setState(() => lines.removeAt(i));
      return;
    }
    if (action == 'speaker') {
      setState(
        () =>
            lines[i] = (speaker: row.speaker == her ? me : her, text: row.text),
      );
      return;
    }
    final insert = action == 'insert';
    final value = await push<String>(
      context,
      TextEditor(insert ? '补录漏识别的原话' : '修改原话', insert ? '' : row.text),
    );
    if (!mounted || value == null || value.trim().isEmpty) return;
    final updated = (speaker: row.speaker, text: value);
    setState(() {
      if (insert) {
        lines.insert(i + 1, updated);
      } else {
        lines[i] = updated;
      }
    });
  }

  Future<void> clearAll() async {
    if (await confirm(
          context,
          '移除全部原话？',
          '清空本页尚未保存的 ${lines.length} 条原话。',
          yes: '全部移除',
        ) &&
        mounted) {
      setState(lines.clear);
    }
  }

  /// 保存已校对的截图原话，并可选择立即跳转分幕整理入档。
  Future<void> saveScreenshots(Journal j) async {
    if (task != null || lines.isEmpty) return;
    if (images.isNotEmpty &&
        (!await confirm(
              context,
              '仅保存已识别的原话？',
              '还有 ${images.length} 张截图待识别。离开后不会保留这些截图。',
              yes: '保存原话',
            ) ||
            !mounted)) {
      return;
    }
    setState(() => task = _CaptureTask.saving);
    try {
      final messages = <Doc>[
        for (final row in lines)
          manualMessage(
            platform,
            row.speaker,
            row.text,
            url: firstUrl(row.text),
          ),
      ];
      await j.importMessages(
        widget.who,
        messages,
        manualTopic: manualSection,
      );
      if (!mounted) return;
      if (autoExtractOnSave && manualSection == null) {
        await Navigator.of(context).pushReplacement(
          CupertinoPageRoute(
            builder: (_) => OrganizePage(
              widget.who,
              importIds: messages.map((m) => str(m['id'])).toSet(),
            ),
          ),
        );
      } else {
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => task = null);
    }
  }

  /// 保存手写档案条目。
  Future<void> saveDirectNote(Journal j) async {
    final text = summaryCtrl.text.trim();
    if (text.isEmpty) throw const FormatException('请填写要记录的档案内容。');
    await j.upsertMemory(
      widget.who,
      section: noteSection,
      slot: slotCtrl.text.trim(),
      summary: text,
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), idle = task == null;
    final personName = str(j.get('', 'person', widget.who)?['name']);
    return sheet(c, '记一条', [
      CupertinoSlidingSegmentedControl<bool>(
        groupValue: directNoteMode,
        children: const {
          false: Padding(padding: EdgeInsets.all(7), child: Text('聊天截图识别')),
          true: Padding(padding: EdgeInsets.all(7), child: Text('手写记入档案')),
        },
        onValueChanged: (v) {
          if (idle && v != null) setState(() => directNoteMode = v);
        },
      ),
      if (directNoteMode) ...[
        heading(c, '记入哪个板块'),
        line(
          c,
          noteSection.title,
          '点击切换档案板块',
          tap: () async {
            final picked = await choose(c, '选择所属板块', {
              for (final s in extractableSections) s.name: s.title,
            });
            if (picked != null && mounted) {
              setState(
                () => noteSection = ProfileSection.values.byName(picked),
              );
            }
          },
        ),
        if (noteSection.layout != SectionLayout.checklist) ...[
          heading(c, '维度名称'),
          field(
            c,
            slotCtrl,
            '例如：${noteSection.suggestedSlots.take(3).join('、')}',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in noteSection.suggestedSlots.take(8))
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  color: col(c, panel),
                  borderRadius: BorderRadius.circular(14),
                  onPressed: () => setState(() => slotCtrl.text = s),
                  child: txt(c, s, size: 13, tone: muted),
                ),
            ],
          ),
        ],
        heading(c, '具体内容'),
        field(c, summaryCtrl, '写下她的喜好、忌口、雷点或需要改进的细节…', lines: 4),
        const SizedBox(height: 20),
        primary('保存到$personName的档案', () => guard(c, () => saveDirectNote(j))),
      ] else ...[
        heading(c, '来自哪里'),
        CupertinoSlidingSegmentedControl<String>(
          groupValue: platform,
          children: {
            for (final p in platforms)
              p: Padding(padding: const EdgeInsets.all(7), child: Text(p)),
          },
          onValueChanged: (p) {
            if (idle && p != null) setState(() => platform = p);
          },
        ),
        heading(c, '聊天截图'),
        if (images.isNotEmpty)
          screenshotStrip(
            c,
            images,
            idle ? (i) => setState(() => images.removeAt(i)) : null,
          ),
        act(
          task == _CaptureTask.picking
              ? '正在读取截图…'
              : images.isEmpty
              ? '选择聊天截图'
              : '继续添加截图',
          idle ? () => guard(c, addImages) : null,
          icon: CupertinoIcons.photo,
          loading: task == _CaptureTask.picking,
        ),
        if (images.isNotEmpty || task == _CaptureTask.recognizing)
          primary(
            task == _CaptureTask.recognizing
                ? scanLabel
                : '识别 ${images.length} 张截图',
            idle ? () => guard(c, scan) : null,
            loading: task == _CaptureTask.recognizing,
          ),
        if (lines.isNotEmpty) ...[
          Row(
            children: [
              Expanded(child: heading(c, '原话 · ${lines.length}')),
              act('全部移除', idle ? clearAll : null),
            ],
          ),
          txt(c, '点一条原话可修改、切换说话人、在下方补录或移除。', size: 14, tone: muted),
          for (var i = 0; i < lines.length; i++)
            line(
              c,
              lines[i].text,
              '${lines[i].speaker}说的',
              tap: idle ? () => editLine(i) : null,
            ),
          line(
            c,
            manualSection == null
                ? '只保存原话'
                : (ProfileSection.byKey(manualSection)?.title ??
                      manualSection!),
            '或指定档案板块直接入册',
            tap: idle
                ? () async {
                    final v = await choose(c, '保存位置', {
                      'none': '只保存原话',
                      for (final s in extractableSections) s.name: s.title,
                    });
                    if (mounted && v != null) {
                      setState(() => manualSection = v == 'none' ? null : v);
                    }
                  }
                : null,
          ),
          if (manualSection == null)
            line(
              c,
              '保存后进入 AI 提炼',
              autoExtractOnSave ? '已开启：保存后自动跳转提炼入档' : '关闭：先只存原话',
              end: CupertinoSwitch(
                value: autoExtractOnSave,
                onChanged: idle
                    ? (v) => setState(() => autoExtractOnSave = v)
                    : null,
              ),
              tap: idle
                  ? () =>
                        setState(() => autoExtractOnSave = !autoExtractOnSave)
                  : null,
            ),
          const SizedBox(height: 20),
          primary(
            task == _CaptureTask.saving
                ? '正在保存…'
                : '保存到$personName的手帐',
            idle ? () => guard(c, () => saveScreenshots(j)) : null,
            loading: task == _CaptureTask.saving,
          ),
        ],
      ],
    ]);
  }
}

/// 跨 isolate 解析入参，包含文件文本与文件名提示。
List<Conversation> _parseInBackground((String, String?) args) =>
    parseExport(args.$1, fileName: args.$2);

/// 多平台大批量历史聊天记录导入向导（适配微信 Moect/WeFlow、抖音 ChatLab/DouyinDataReview、小红书 JSON/TXT）。
class ImportPage extends StatefulWidget {
  const ImportPage(this.who, {super.key});
  final String who;

  @override
  State<ImportPage> createState() => _ImportState();
}

class _ImportState extends State<ImportPage> {
  List<Conversation> chats = [];
  Conversation? chat;
  String? self;
  String fileName = '';
  String dateRange = '日期未知';
  int existingCount = 0;
  bool showGuide = false;
  bool hasShare = false, hasPlainMessage = false;
  bool loading = false, committing = false;
  Map<String, String> links = {};

  /// 选中一段会话后计算日期跨度与本地已存在条数预览，自动匹配本人身份。
  void pick(Journal j, Conversation v) {
    String? earliest, latest;
    var share = false, plain = false, dup = 0;
    final mapped = j.get('', 'mapping', v.key);
    final targetWho = str(mapped?['person']).isEmpty
        ? widget.who
        : str(mapped?['person']);

    for (final m in v.messages) {
      final t = str(m['time']);
      if (t.isNotEmpty) {
        if (earliest == null || t.compareTo(earliest) < 0) earliest = t;
        if (latest == null || t.compareTo(latest) > 0) latest = t;
      }
      if (j.get(targetWho, 'message', str(m['id'])) != null) dup++;
      if (m['share'] == true) {
        share = true;
      } else {
        plain = true;
      }
    }
    setState(() {
      chat = v;
      links = {};
      existingCount = dup;
      self = str(mapped?['self']).isNotEmpty ? mapped!['self'] : v.suggestedMe;
      dateRange = earliest == null
          ? '日期未知'
          : '${dateLabel(earliest)} — ${dateLabel(latest)}';
      hasShare = share;
      hasPlainMessage = plain;
    });
  }

  /// 选择并异步解析聊天记录导出文件。
  Future<void> read(Journal j) async {
    setState(() => loading = true);
    try {
      ({String name, String content})? picked;
      if (demo) {
        picked = (
          name: '楠宝_moect.jsonl',
          content: [
            jsonEncode({
              'metadata': {
                'application': 'Moect',
                'session': 'wxid_demo',
                'name': '演示好友',
              },
            }),
            jsonEncode({
              'server_id': '1001',
              'create_time': 1792200000,
              'sender': '我',
              'sender_wxid': 'wxid_me',
              'is_sender': true,
              'text': '周五我来订位。',
              'kind': 'text',
            }),
            jsonEncode({
              'server_id': '1002',
              'create_time': 1792200100,
              'sender': '演示好友',
              'sender_wxid': 'wxid_demo',
              'is_sender': false,
              'text': '我喜欢桂花乌龙，不要香菜哦。',
              'kind': 'text',
            }),
          ].join('\n'),
        );
      } else {
        picked = await pickChatExportFile();
      }
      if (picked == null) return;
      final result = kIsWeb
          ? parseExport(picked.content, fileName: picked.name)
          : await compute(_parseInBackground, (picked.content, picked.name));
      if (!mounted) return;
      setState(() {
        fileName = picked!.name;
        chats = result;
      });
      pick(j, result.first);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// 手动补充留言与分享卡片的引用关联。
  Future<void> link(Conversation v) async {
    final msgs = v.messages.where((m) => m['share'] != true).toList(),
        shares = v.messages.where((m) => m['share'] == true).toList();
    final a = await push<Doc>(context, MessagePicker('选一条留言', msgs));
    if (!mounted || a == null) return;
    final b = await push<Doc>(context, MessagePicker('这句话提到哪个分享？', shares));
    if (b != null && mounted) setState(() => links[a['id']] = b['id']);
  }

  /// 提交幂等去重入库，完成后直接引导进入分幕整理。
  Future<void> commit(Journal j, Conversation v) async {
    if (self == null) throw const FormatException('请先确认哪个账号是你本人。');
    final mapped = j.get('', 'mapping', v.key),
        target = str(mapped?['person']).isEmpty
            ? widget.who
            : str(mapped?['person']);
    if (loading || committing) return;
    setState(() => committing = true);
    final List<Doc> rows;
    final int added;
    try {
      rows = v.resolve(self!);
      for (final m in rows) {
        if (links.containsKey(m['id'])) m['reply'] = links[m['id']];
      }
      added = await j.importMessages(
        target,
        rows,
        manualLinks: links,
        mapping: {'id': v.key, 'self': self, 'person': target},
      );
      if (target != j.current) await j.select(target);
    } finally {
      if (mounted) setState(() => committing = false);
    }
    if (!mounted) return;
    final unorgCount = j.unorganizedMessages(target).length;
    final go = await confirm(
      context,
      '成功导入 $added 条新原话',
      '已自动跳过 ${rows.length - added} 条重复消息。当前共有 $unorgCount 条未整理原话，是否立即按对话幕提炼到档案？',
      yes: '去分幕整理',
    );
    if (!mounted) return;
    if (go) {
      await Navigator.of(context).pushReplacement(
        CupertinoPageRoute(builder: (_) => OrganizePage(target)),
      );
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), v = chat;
    final assigned = v == null
        ? ''
        : str(j.get('', 'mapping', v.key)?['person']);
    final newEstimate = v == null ? 0 : (v.messages.length - existingCount);

    return sheet(c, '导入历史聊天', [
      txt(c, '批量导入微信 / 抖音 / 小红书记录', size: 24, weight: FontWeight.bold),
      const SizedBox(height: 8),
      txt(
        c,
        '支持重复或增量导入自动去重；大体积导出文件中的内嵌图片会自动清理压缩，保留全部文字、引用回复、合并转发与分享链接。',
        size: 14,
        tone: muted,
      ),
      line(
        c,
        '查看三平台推荐导出方式',
        showGuide ? '点击收起说明' : '微信 Moect · 抖音 ChatLab · 小红书 JSON/TXT',
        end: Icon(
          showGuide ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
          size: 14,
          color: col(c, muted),
        ),
        tap: () => setState(() => showGuide = !showGuide),
      ),
      if (showGuide)
        paperCard(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              txt(c, '1. 微信（推荐 Moect）', size: 15, weight: FontWeight.w600, tone: rust),
              txt(c, '电脑登录微信 4.x 后打开 Moect，选择与她的单人私聊，格式选 JSONL（几万条长记录首选）或 JSON，勾选快速导出跳过音视频资源即可；同时兼容旧版 WeFlow JSON。', size: 14, tone: muted),
              const SizedBox(height: 10),
              txt(c, '2. 抖音（推荐 douyin-chat-export）', size: 15, weight: FontWeight.w600, tone: rust),
              txt(c, '导出为 ChatLab 标准格式的 .jsonl 或 .json 文件；同时兼容 DouyinDataReview 好友聊天导出。', size: 14, tone: muted),
              const SizedBox(height: 10),
              txt(c, '3. 小红书', size: 15, weight: FontWeight.w600, tone: rust),
              txt(c, '支持网页版私信导出脚本生成的 JSON 或带时间戳的 TXT 文本文件；少量日常对话也可用「记一条」识别长截图。', size: 14, tone: muted),
            ],
          ),
        ),
      const SizedBox(height: 16),
      primary(
        loading
            ? '正在解析聊天记录…'
            : demo
            ? '载入 Moect 演示导出文件'
            : '选择导出文件（.jsonl / .json / .txt）',
        loading || committing ? null : () => guard(c, () => read(j)),
        loading: loading,
      ),
      if (v != null) ...[
        heading(c, '核对导入信息'),
        paperCard(
          c,
          Column(
            children: [
              line(
                c,
                v.name,
                '${v.platform}${v.sourceFormat.isNotEmpty ? ' (${v.sourceFormat})' : ''} · 共 ${v.messages.length} 条（预计新增 $newEstimate 条）',
                tap: chats.length < 2
                    ? null
                    : () async {
                        final id = await choose(c, '选择要导入的单聊会话', {
                          for (final x in chats)
                            x.chat: '${x.name}（${x.messages.length} 条）',
                        });
                        if (id != null && mounted) {
                          pick(j, chats.firstWhere((x) => x.chat == id));
                        }
                      },
              ),
              line(
                c,
                '归入档案：${j.get('', 'person', assigned.isEmpty ? widget.who : assigned)?['name']}',
                dateRange,
              ),
              line(
                c,
                self == null
                    ? '点击选择哪个账号是你本人'
                    : '本人账号：${v.accounts[self] ?? '未在片段发言的本人'}',
                '对方发言将自动标记为“她”',
                tap: () async {
                  final id = await choose(c, '哪个账号是你本人？', {
                    for (final a in v.accounts.entries)
                      a.key: '${a.value}（${a.key}）',
                    if (v.accounts.length == 1) '@absent': '我没有在这段对话里发言',
                  });
                  if (id != null && mounted) setState(() => self = id);
                },
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        heading(c, '原话预览（前 4 条）'),
        for (final m in v.messages.take(4))
          line(
            c,
            str(m['text']),
            '${v.accounts[m['account']]} · ${dateTimeLabel(m['time'])}',
          ),
        if (v.skipped > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: txt(
              c,
              '已自动过滤 ${v.skipped} 条纯系统通知或空记录。',
              tone: muted,
              size: 13,
            ),
          ),
        if (hasShare && hasPlainMessage)
          act('手动关联分享与留言（${links.length}）', () => link(v)),
        const SizedBox(height: 18),
        primary(
          committing ? '正在写入本地数据库…' : '确认导入这批记录',
          self == null || loading || committing
              ? null
              : () => guard(c, () => commit(j, v)),
          loading: committing,
        ),
      ],
    ]);
  }
}

/// 搜索选择单条消息（用于手动关联分享卡片与留言）。
class MessagePicker extends StatefulWidget {
  const MessagePicker(this.title, this.items, {super.key});
  final String title;
  final List<Doc> items;

  @override
  State<MessagePicker> createState() => _PickerState();
}

class _PickerState extends State<MessagePicker> {
  String q = '';

  @override
  Widget build(BuildContext c) {
    final needle = q.trim().toLowerCase();
    final matches = needle.isEmpty
        ? widget.items
        : widget.items
              .where(
                (v) => '${v['text']} ${v['title']}'
                    .toLowerCase()
                    .contains(needle),
              )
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
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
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

/// 整理范围模式：增量未整理、按时间跨度或精细手动挑选。
enum _OrganizeScope { unorganized, recentDays, manual }

/// 通用分幕整理控制台：本地过滤寒暄噪音 -> 时间窗分幕 -> 任意已配置文本模型断点续传提取。
class OrganizePage extends StatefulWidget {
  const OrganizePage(this.who, {this.initial, this.importIds, super.key});
  final String who;
  final String? initial;
  final Set<String>? importIds;

  @override
  State<OrganizePage> createState() => _OrganizeState();
}

class _OrganizeState extends State<OrganizePage> {
  final _scroll = ScrollController();
  late _OrganizeScope scope =
      widget.initial != null || widget.importIds != null
      ? _OrganizeScope.manual
      : _OrganizeScope.unorganized;
  int recentDays = 30;
  late Set<String> manualIds = widget.initial != null
      ? {widget.initial!}
      : (widget.importIds != null ? {...widget.importIds!} : <String>{});
  String q = '';

  bool initialized = false, runningLoop = false, disposedFlag = false;
  String? issue;
  Doc? loadedConfig;
  late Journal journal;

  @override
  void initState() {
    super.initState();
    _refreshModelConfig();
  }

  Future<void> _refreshModelConfig() async {
    try {
      final cfg = await readConfig(ModelFeature.batch);
      if (mounted) setState(() => loadedConfig = cfg);
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    journal = Shelf.of(context);
    if (initialized) return;
    initialized = true;
    // 若用户没传特定单句且该人物已无未整理新消息，则默认切到手动挑选以便随时复盘旧片段。
    if (scope == _OrganizeScope.unorganized &&
        journal.unorganizedMessages(widget.who).isEmpty) {
      scope = _OrganizeScope.manual;
    }
    if (journal.organizeTask?['phase'] == 'running') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) driveRunner();
      });
    }
  }

  @override
  void dispose() {
    disposedFlag = true;
    _scroll.dispose();
    super.dispose();
  }

  /// 打开「档案整理」模型配置页。
  Future<void> openModelSettings() async {
    final config = await readConfig(ModelFeature.batch);
    if (!mounted) return;
    await push(
      context,
      _FeatureModelSettings(feature: ModelFeature.batch, initial: config),
    );
    await _refreshModelConfig();
  }

  /// 驱动本机分幕提取器运行，支持暂停、继续与失败幕单独重试。
  Future<void> driveRunner({bool resumeFirst = false, Doc? explicitConfig}) async {
    final job = journal.organizeTask;
    if (runningLoop || job == null || !mounted) return;
    runningLoop = true;
    setState(() => issue = null);
    try {
      final cfg = explicitConfig ?? await readConfig(ModelFeature.batch);
      if (str(cfg['key']).trim().isEmpty || str(cfg['model']).trim().isEmpty) {
        throw const FormatException('请先在「设置 → 档案整理」配置可用的文本模型和 API Key。');
      }
      final runner = OrganizeTask(
        journal,
        ModelService({
          ...cfg,
          if (str(job['model']).isNotEmpty) 'model': job['model'],
          if (str(job['base']).isNotEmpty) 'base': job['base'],
        }),
      );
      if (resumeFirst) await runner.resume(job);
      await runner.advance(isCancelled: () => disposedFlag);
    } catch (e) {
      if (mounted) {
        setState(
          () => issue = e is FormatException
              ? e.message
              : '整理中断，已完成进度均已保存，请检查网络后继续。',
        );
      }
    } finally {
      runningLoop = false;
      if (mounted) setState(() {});
    }
  }

  /// 计算当前所选模式命中的原话列表（按时间正序）。
  List<Doc> _targetMessages(Journal j) {
    final all = ordered(j, widget.who);
    switch (scope) {
      case _OrganizeScope.unorganized:
        return j.unorganizedMessages(widget.who);
      case _OrganizeScope.recentDays:
        final cutoff = DateTime.now().toUtc().subtract(
          Duration(days: recentDays),
        );
        return [
          for (final m in all)
            if (m['share'] != true &&
                (DateTime.tryParse(str(m['time']))?.isAfter(cutoff) ?? false))
              m,
        ];
      case _OrganizeScope.manual:
        return [for (final m in all) if (manualIds.contains(m['id'])) m];
    }
  }

  /// 启动新的分幕整理任务。
  Future<void> startOrganize(
    Journal j,
    List<Doc> selectedMessages,
    List<List<Doc>> scenes,
  ) async {
    if (demo) {
      throw const FormatException('当前为纯演示编译模式。本地或真机正常运行即可调用真实模型整理。');
    }
    if (runningLoop || j.organizeTask != null) return;
    final config = await readConfig(ModelFeature.batch);
    if (!mounted) return;
    if (str(config['key']).trim().isEmpty ||
        str(config['model']).trim().isEmpty) {
      if (await confirm(
            context,
            '请先配置档案整理模型',
            '支持 DeepSeek、Gemini、阿里云百炼、OpenAI 或自定义兼容接口的任意文本对话模型。',
            yes: '去配置',
          ) &&
          mounted) {
        await openModelSettings();
      }
      return;
    }
    if (scenes.isEmpty) {
      // 所选原话全部为纯表情或系统占位噪音时，直接标记为已整理无需浪费 Token。
      await j.archive(widget.who, selectedMessages, const []);
      if (mounted) {
        await notice(context, '已完成预筛', '所选记录均为纯表情或系统提示，无需消耗模型额度，已标记处理完毕。');
        if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      }
      return;
    }
    final host = modelUri(str(config['base'])).host;
    if (!await confirm(
          context,
          '开始分幕提炼 ${scenes.length} 幕对话？',
          '已从 ${selectedMessages.length} 条原话中剔除纯表情与系统噪音，将发往 $host（${config['model']}）逐幕提炼个人简介、喜好、忌口、雷点与相处原则。中途可随时暂停。',
          yes: '开始提炼',
        ) ||
        !mounted) {
      return;
    }
    await OrganizeTask.start(j, widget.who, scenes, config);
    if (mounted) await driveRunner(explicitConfig: config);
  }

  /// 渲染正在执行、已暂停或已完成的任务状态看板。
  Widget _statusBoard(BuildContext c, Doc job) {
    final phase = str(job['phase']);
    final doneCount = (job['done'] as List? ?? const []).length;
    final failedCount = (job['failed'] as List? ?? const []).length;
    final totalScenes = job['count'] as int? ?? 0;
    final factsAdded = job['factsAdded'] as int? ?? 0;
    final pendingAdded = job['pendingAdded'] as int? ?? 0;
    final isRunning = phase == 'running' && runningLoop;
    final isComplete = phase == 'complete';
    final isPaused = phase == 'paused' || (phase == 'running' && !runningLoop);
    final isPartial = phase == 'partial';

    final titleText = issue ??
        switch (phase) {
          'complete' => '分幕提炼已完成',
          'paused' => '已暂停在安全检查点',
          'partial' => '已完成 $doneCount 幕，$failedCount 幕待重试',
          _ => isRunning ? '正在提炼对话幕 ($doneCount / $totalScenes)…' : '准备继续提炼…',
        };

    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      navigationBar: const CupertinoNavigationBar(middle: Text('整理到手帐')),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: paperCard(
              c,
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isRunning)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: CupertinoActivityIndicator(radius: 13),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Icon(
                        isComplete
                            ? CupertinoIcons.checkmark_seal_fill
                            : CupertinoIcons.pause_circle,
                        size: 40,
                        color: col(c, rust),
                      ),
                    ),
                  txt(c, titleText, size: 19, weight: FontWeight.bold),
                  const SizedBox(height: 8),
                  txt(
                    c,
                    '模型：${job['model']} · 进度：$doneCount / $totalScenes 幕',
                    size: 14,
                    tone: muted,
                  ),
                  const SizedBox(height: 6),
                  txt(
                    c,
                    '本次新增档案 $factsAdded 条 · 待确认 $pendingAdded 条',
                    size: 15,
                    tone: rust,
                  ),
                  if (job['reason'] != null && issue == null) ...[
                    const SizedBox(height: 8),
                    txt(c, str(job['reason']), size: 13, tone: muted),
                  ],
                  const SizedBox(height: 20),
                  if (isRunning)
                    act(
                      '暂停（跑完当前幕后停住）',
                      () => guard(
                        c,
                        () => OrganizeTask(
                          journal,
                          ModelService(loadedConfig ?? const {}),
                        ).pause(job),
                      ),
                      icon: CupertinoIcons.pause,
                    ),
                  if (!isRunning && (isPaused || isPartial || issue != null)) ...[
                    primary(
                      isPartial
                          ? '仅重试剩余 ${totalScenes - doneCount} 幕'
                          : '继续提炼剩余 ${totalScenes - doneCount} 幕',
                      () => driveRunner(resumeFirst: true),
                    ),
                    const SizedBox(height: 8),
                    act('更换或检查整理模型', openModelSettings),
                  ],
                  if (!isRunning) ...[
                    if (isComplete && pendingAdded > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: primary('去处理待确认记录', () async {
                          await journal.checkpoint(job, null);
                          if (c.mounted) {
                            await Navigator.of(c).pushReplacement(
                              CupertinoPageRoute(
                                builder: (_) => PendingFacts(str(job['who'])),
                              ),
                            );
                          }
                        }),
                      ),
                    act(
                      isComplete ? '完成并返回手帐' : '结束本次任务（保留已入档结果）',
                      () => guard(c, () async {
                        if (!isComplete &&
                            !await confirm(
                              c,
                              '结束当前整理任务？',
                              '已完成各幕提取出的档案与已整理标记均会保留，剩余原话下次仍可增量整理。',
                              yes: '结束任务',
                            )) {
                          return;
                        }
                        await journal.checkpoint(job, null);
                        if (mounted) setState(() => issue = null);
                        if (c.mounted && Navigator.canPop(c)) Navigator.pop(c);
                      }),
                    ),
                  ],
                ],
              ),
              padding: const EdgeInsets.all(22),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final activeJob = j.organizeTask;
    if (activeJob != null) return _statusBoard(c, activeJob);

    final all = ordered(
      j,
      widget.who,
    ).where((m) => widget.importIds?.contains(m['id']) ?? true).toList();
    final unorgCount = j.unorganizedMessages(widget.who).length;
    final targetMsgs = _targetMessages(j);
    final scenes = buildSceneWindows(targetMsgs);
    final modelText = str(loadedConfig?['model']).isEmpty
        ? '未配置（点击设置）'
        : '${ModelProvider.fromBase(str(loadedConfig?['base']))?.label ?? '兼容服务'} · ${loadedConfig!['model']}';

    final needle = q.trim().toLowerCase();
    final shownManual = needle.isEmpty
        ? all.reversed.toList()
        : all.reversed
              .where((m) => str(m['text']).toLowerCase().contains(needle))
              .toList();

    return CupertinoPageScaffold(
      backgroundColor: col(c, paper),
      navigationBar: CupertinoNavigationBar(
        backgroundColor: col(c, paper),
        middle: const Text('整理到手帐'),
        trailing: act('模型', openModelSettings),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CupertinoSlidingSegmentedControl<_OrganizeScope>(
                groupValue: scope,
                children: {
                  _OrganizeScope.unorganized: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('未整理 ($unorgCount)'),
                  ),
                  _OrganizeScope.recentDays: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('按时间段'),
                  ),
                  _OrganizeScope.manual: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('手动挑选'),
                  ),
                },
                onValueChanged: (v) {
                  if (v != null) setState(() => scope = v);
                },
              ),
              const SizedBox(height: 8),
              txt(c, '当前整理模型：$modelText', size: 13, tone: muted),

              if (scope == _OrganizeScope.unorganized)
                Expanded(
                  child: Center(
                    child: paperCard(
                      c,
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          txt(
                            c,
                            unorgCount == 0
                                ? '所有原话均已整理完毕'
                                : '增量整理 $unorgCount 条新原话',
                            size: 19,
                            weight: FontWeight.bold,
                          ),
                          const SizedBox(height: 8),
                          txt(
                            c,
                            unorgCount == 0
                                ? '再次导入更新的微信 / 抖音 / 小红书记录后，新增部分会自动出现在这里；你也可以切换到「按时间段」或「手动挑选」重新提炼。'
                                : '系统已自动过滤纯表情、纯图片与系统提示，按 90 分钟对话间隔切分为 ${scenes.length} 幕连贯对话，完整保留吵架和好、喜好讨论与承诺的前因后果。',
                            size: 14,
                            tone: muted,
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(18),
                    ),
                  ),
                )
              else if (scope == _OrganizeScope.recentDays)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final d in [7, 30, 90, 365, 3650])
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              color: col(c, recentDays == d ? rust : panel),
                              borderRadius: BorderRadius.circular(18),
                              onPressed: () => setState(() => recentDays = d),
                              child: Text(
                                d >= 3650 ? '全部历史' : '最近 $d 天',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: recentDays == d
                                      ? CupertinoColors.white
                                      : col(c, ink),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      paperCard(
                        c,
                        txt(
                          c,
                          '命中 ${targetMsgs.length} 条原话 → 过滤纯寒暄占位后共 ${scenes.length} 幕连续对话。已人工锁定的档案条目不会被覆盖。',
                          size: 15,
                          tone: muted,
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                const SizedBox(height: 8),
                CupertinoSearchTextField(
                  placeholder: '筛选要发给模型的片段',
                  onChanged: (v) => setState(() => q = v),
                ),
                Row(
                  children: [
                    act(
                      '选中筛选结果',
                      () => setState(
                        () => manualIds.addAll(
                          shownManual.map((v) => v['id'] as String),
                        ),
                      ),
                    ),
                    const Spacer(),
                    txt(
                      c,
                      '共 ${shownManual.length} 条 · 已选 ${manualIds.length} 条',
                      size: 13,
                      tone: muted,
                    ),
                    const SizedBox(width: 4),
                    act('清空', () => setState(manualIds.clear)),
                  ],
                ),
                Expanded(
                  child: CupertinoScrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(
                        c,
                      ).copyWith(scrollbars: false),
                      child: ListView.builder(
                        controller: _scroll,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.only(right: 12),
                        itemCount: shownManual.length,
                        itemBuilder: (c, i) {
                          final m = shownManual[i];
                          return line(
                            c,
                            str(m['text']),
                            '${m['speaker']} · ${m['platform']} · ${dateLabel(m['time'])}',
                            end: Icon(
                              manualIds.contains(m['id'])
                                  ? CupertinoIcons.check_mark_circled_solid
                                  : CupertinoIcons.circle,
                            ),
                            tap: () => setState(() {
                              if (!manualIds.remove(m['id'])) {
                                manualIds.add(str(m['id']));
                              }
                            }),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              primary(
                targetMsgs.isEmpty
                    ? '没有待整理的所选原话'
                    : '开始提炼（${targetMsgs.length} 条原话 · ${scenes.length} 幕）',
                targetMsgs.isEmpty
                    ? null
                    : () => guard(
                        c,
                        () => startOrganize(j, targetMsgs, scenes),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
