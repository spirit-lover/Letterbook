part of 'app.dart';

/// 截图是新草稿的入口；识别结果可以逐条校对后再入册。
class CapturePage extends StatefulWidget {
  const CapturePage(this.who, {super.key});
  final String who;

  /// 当前页暂存待识别截图和已校对的气泡。
  @override
  State<CapturePage> createState() => _CaptureState();
}

enum _CaptureTask { picking, recognizing, saving }

class _CaptureState extends State<CapturePage> {
  String platform = '微信';
  String? topic;
  _CaptureTask? task;
  String scanLabel = '';
  final images = <Uint8List>[];
  final lines = <({String speaker, String text})>[];

  /// 可以一次多选或分多次追加；取消系统选图不会改变草稿。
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

  /// 确认后逐图识别。已成功的图片出队，失败时重试只处理剩余图片。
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
            '将按顺序发给 $host 的 ${config['model']}，每张调用一次。识别后可以逐条校对。',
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

  /// 只允许在已有识别结果上修订或补录，取消编辑保留原行和顺序。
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

  /// 批量移除只影响当前识别结果；清空后须再次识别才能补录。
  Future<void> clearAll() async {
    if (await confirm(
          context,
          '移除全部原话？',
          '清空本页尚未保存的 ${lines.length} 条原话。',
          yes: '全部移除',
        ) &&
        mounted) {
      setState(() {
        lines.clear();
      });
    }
  }

  /// 已校对消息一次入库，保存失败后仍可继续处理当前草稿。
  Future<void> save(Journal j) async {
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
      final messages = <Doc>[];
      for (final row in lines) {
        final url = firstUrl(row.text);
        messages.add(manualMessage(platform, row.speaker, row.text, url: url));
      }
      await j.importMessages(widget.who, messages, manualTopic: topic);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => task = null);
    }
  }

  /// 空白草稿只显示平台和图片入口；编辑、补录、分类和保存依赖识别结果。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), idle = task == null;
    return sheet(c, '记一条', [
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
        txt(c, '点一条原话可修改、删除或在下方补录。', size: 14, tone: muted),
        for (var i = 0; i < lines.length; i++)
          line(
            c,
            lines[i].text,
            '${lines[i].speaker}说的',
            tap: idle ? () => editLine(i) : null,
          ),
        line(
          c,
          topic ?? '只保存原话',
          '可指定分类直接入册',
          tap: idle
              ? () async {
                  final v = await choose(c, '保存位置', {
                    'none': '只保存原话',
                    for (final t in topics.take(5)) t: t,
                  });
                  if (mounted && v != null) {
                    setState(() => topic = v == 'none' ? null : v);
                  }
                }
              : null,
        ),
        const SizedBox(height: 20),
        primary(
          task == _CaptureTask.saving
              ? '正在保存…'
              : '保存到${j.get('', 'person', widget.who)?['name']}的手帐',
          idle ? () => guard(c, () => save(j)) : null,
          loading: task == _CaptureTask.saving,
        ),
      ],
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
  String dateRange = '日期未知';
  bool hasShare = false, hasPlainMessage = false;
  bool loading = false, committing = false;
  Map<String, String> links = {};

  /// 采用已确认过的账号映射，并一次性缓存日期区间与分享标志，避免大文件重绘时反复排序。
  void pick(Journal j, Conversation v) {
    String? earliest, latest;
    var share = false, plain = false;
    for (final m in v.messages) {
      final t = str(m['time']);
      if (t.isNotEmpty) {
        if (earliest == null || t.compareTo(earliest) < 0) earliest = t;
        if (latest == null || t.compareTo(latest) > 0) latest = t;
      }
      if (m['share'] == true) {
        share = true;
      } else {
        plain = true;
      }
    }
    setState(() {
      chat = v;
      links = {};
      self = j.get('', 'mapping', v.key)?['self'] ?? v.suggestedMe;
      dateRange = earliest == null
          ? '日期未知'
          : '${dateLabel(earliest)} — ${dateLabel(latest)}';
      hasShare = share;
      hasPlainMessage = plain;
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
        loading || committing ? null : () => guard(c, () => read(j)),
        loading: loading,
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
          dateRange,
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
        if (hasShare && hasPlainMessage)
          act('关联分享与留言（${links.length}）', () => link(v)),
        const SizedBox(height: 18),
        primary(
          committing ? '正在导入…' : '确认导入',
          self == null || loading || committing
              ? null
              : () => guard(c, () => commit(j, v)),
          loading: committing,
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

  /// 逐行懒加载匹配结果，统一不区分大小写并在滑动时收起键盘。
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

/// 整理前核对待发送的原话，再按模型可接受的大小分批处理。
class OrganizePage extends StatefulWidget {
  const OrganizePage(this.who, {this.initial, this.importIds, super.key});
  final String who;
  final String? initial;
  final Set<String>? importIds;

  /// 可从详情以单句为初选，也可选整次导入。
  @override
  State<OrganizePage> createState() => _OrganizeState();
}

class _OrganizeState extends State<OrganizePage> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  late Set<String> ids = widget.initial == null ? {} : {widget.initial!};
  bool busy = false;
  String progress = '';
  String q = '';

  Timer? poll;
  bool initialized = false, foreground = true, advancing = false;
  String? issue;
  late Journal journal;

  /// 监听前后台切换；已被 OpenAI 受理的任务无需手机保持运行。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// 只在打开页面时接回一次，后续数据库通知仅用于刷新真实进度。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    journal = Shelf.of(context);
    if (initialized) return;
    initialized = true;
    if (journal.organizeTask != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) advance();
      });
    }
  }

  /// 后台停止轮询，前台立即核对一次；原有本地进度和远端任务一直保留。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    poll?.cancel();
    if (foreground &&
        journal.organizeTask != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      advance();
    }
  }

  /// 释放页面定时器及控制器，远端任务可由下一次打开时接续。
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// 打开独立批处理配置；当前选择留在原页面。
  Future<void> settings() async {
    final config = await readConfig(ModelFeature.batch);
    if (mounted) {
      await push(
        context,
        _FeatureModelSettings(feature: ModelFeature.batch, initial: config),
      );
    }
  }

  /// 恢复已确认的任务。每次仅有一个查询或入账操作在进行。
  Future<void> advance({
    bool retry = false,
    bool resubmit = false,
    Doc? config,
  }) async {
    final job = journal.organizeTask;
    if (advancing || job == null || !mounted) return;
    if (job['phase'] == 'complete' || (job['phase'] == 'partial' && !retry)) {
      return;
    }
    advancing = true;
    poll?.cancel();
    setState(() => issue = null);
    var retryRead = false;
    try {
      final saved = config ?? await readConfig(ModelFeature.batch);
      final runner = OrganizeTask(
        journal,
        BatchApi(ModelService({...saved, 'model': job['model']})),
      );
      if (retry) await runner.retry(job);
      if (resubmit) await runner.resubmitUnconfirmed(job);
      await runner.advance();
    } catch (e) {
      // 只自动重试已有任务的查询和下载；重发付费任务需核对受理结果。
      retryRead =
          (e is BatchConnectionError || e is BatchHttpError && e.retryable) &&
          [
            'remote',
            'import',
            'cleanup',
            'creating',
          ].contains(journal.organizeTask?['phase']);
      if (mounted) {
        setState(
          () => issue = e is FormatException
              ? e.message
              : e is PlatformException
              ? '无法读取批处理配置，请解锁后继续。'
              : '整理未完成，请检查网络或本机存储后继续。',
        );
      }
    } finally {
      advancing = false;
    }
    if (!mounted) return;
    setState(() {});
    if (foreground &&
        (retryRead ||
            (issue == null && journal.organizeTask?['phase'] == 'remote'))) {
      poll = Timer(const Duration(seconds: 30), advance);
    }
  }

  /// 提交前固定原话及模型，按实际分组数选择即时请求或远端 Batch。
  Future<void> run(Journal j, List<Doc> messages) async {
    if (demo) throw const FormatException('浏览器演示只展示虚构档案。真机配置模型后可整理所选原话。');
    if (busy || j.organizeTask != null) return;
    final who = widget.who;
    setState(() {
      busy = true;
      progress = '正在读取批处理模型…';
    });
    try {
      final config = await readConfig(ModelFeature.batch);
      if (!mounted) return;
      setState(() => busy = false);
      if (str(config['key']).isEmpty ||
          !supportsBatchModel(str(config['model'])) ||
          ModelProvider.fromBase(str(config['base'])) != ModelProvider.openai) {
        if (await confirm(
              context,
              '请先配置批处理模型',
              '在「设置 → AI 功能模型 → 批处理模型」选择 OpenAI 型号并保存。已选原话会为你保留。',
              yes: '去配置',
            ) &&
            mounted) {
          await settings();
        }
        return;
      }
      final groups = organizeGroups(messages), remote = groups.length > 1;
      if (!await confirm(
            context,
            '发送所选 ${messages.length} 条原话？',
            '将原文、说话人、日期与分享标题发送到 api.openai.com 的 ${config['model']}。'
                '${remote ? '共 ${groups.length} 批，将上传批处理文件。受理后可以关闭 App，处理窗口为 24 小时。' : '本次一批即可处理，结果将即时保存。'}',
            yes: '开始整理',
          ) ||
          !mounted) {
        return;
      }
      setState(() {
        busy = true;
        progress = '正在准备整理任务…';
      });
      if (remote) {
        await OrganizeTask.start(j, who, groups, str(config['model']));
        if (mounted) await advance(config: config);
        return;
      }
      var completed = 0;
      setState(() => progress = '正在整理 0 / ${messages.length} 条');
      await for (final batch in ModelService(config).extractBatches(messages)) {
        await j.archive(who, batch.messages, batch.facts);
        if (!mounted) return;
        completed += batch.messages.length;
        setState(() {
          ids.removeAll(batch.messages.map((m) => m['id']));
          progress = '正在整理 $completed / ${messages.length} 条';
        });
      }
      if (mounted) {
        setState(() => busy = false);
        await notice(context, '整理完成', '有明确依据的事实已收录。有歧义的内容可在手帐首页确认。');
        if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 任务期间替换整页并禁止手势返回；只在可恢复的错误或终态开放操作。
  Widget statusPage(BuildContext c, Doc? job) {
    final phase = job?['phase'];
    final complete = phase == 'complete', partial = phase == 'partial';
    final locked = advancing || (issue == null && !complete && !partial);
    final saved = job?['saved'] ?? 0, total = job?['total'] ?? 0;
    final label =
        issue ??
        switch (phase) {
          'upload' => '正在上传 $total 条原话',
          'ready' || 'creating' => '正在确认 OpenAI 是否受理',
          'remote' => 'OpenAI 已受理，可关闭 App',
          'import' => '正在保存整理结果',
          'cleanup' => '正在清理远端文件',
          'complete' => '整理完成',
          'partial' => '部分原话尚未整理。${job?['reason']}',
          _ => progress,
        };
    return PopScope(
      canPop: !locked,
      child: CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(
          automaticallyImplyLeading: !locked,
          middle: const Text('整理到手帐'),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (locked) const CupertinoActivityIndicator(),
                  const SizedBox(height: 12),
                  txt(c, label, weight: FontWeight.bold),
                  if (job != null) ...[
                    txt(
                      c,
                      '${job['model']} · 已保存 $saved / $total 条',
                      tone: muted,
                    ),
                    if (phase == 'remote' || phase == 'import')
                      txt(
                        c,
                        '模型已处理 ${(job['prior'] ?? 0) + (job['processed'] ?? 0)} / ${job['count']} 批',
                      ),
                    if (!locked && issue != null) ...[
                      act('继续核对并整理', () => advance()),
                      if (phase == 'creating')
                        act('重新提交', () async {
                          if (await confirm(
                                c,
                                '重新提交未确认的任务？',
                                '会再次查询 OpenAI。请确认此前未被受理，以免重复计费。',
                                yes: '核对并提交',
                              ) &&
                              mounted) {
                            await advance(resubmit: true);
                          }
                        }),
                      act('批处理模型设置', () => guard(c, settings)),
                    ],
                    if (!locked && partial)
                      primary(
                        '只重试剩余 ${total - saved} 条',
                        () => advance(retry: true),
                      ),
                    if (!locked &&
                        (complete ||
                            partial ||
                            (issue != null &&
                                (phase == 'ready' || phase == 'upload'))))
                      act(
                        complete ? '完成' : '结束本次整理',
                        () => guard(c, () async {
                          if (!complete &&
                              !await confirm(
                                c,
                                '结束本次整理？',
                                '已保存的记忆会保留，未完成的原话可重新选择。',
                                yes: '结束',
                              )) {
                            return;
                          }
                          // 受理前主动结束时清理已经上传的输入文件。
                          if (phase == 'ready') {
                            final config = await readConfig(ModelFeature.batch);
                            await BatchApi(
                              ModelService(config),
                            ).deleteFile(job['file']);
                          }
                          final groups = journal.organizeSources;
                          for (final index
                              in (job['done'] as List).cast<int>()) {
                            ids.removeAll(groups[index]);
                          }
                          await journal.checkpoint(job, null);
                          if (mounted) setState(() => issue = null);
                          if (c.mounted && Navigator.canPop(c)) {
                            Navigator.pop(c);
                          }
                        }),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 所有待发送原话在当前页可见，未选中的资料不会发送。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    if (busy || j.organizeTask != null) return statusPage(c, j.organizeTask);
    final all = ordered(
      j,
      widget.who,
    ).where((m) => widget.importIds?.contains(m['id']) ?? true).toList();
    final needle = q.trim().toLowerCase();
    final shown = needle.isEmpty
        ? all.reversed.toList()
        : all.reversed
              .where((m) => str(m['text']).toLowerCase().contains(needle))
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
                    () => setState(
                      () => ids.addAll(shown.map((v) => v['id'] as String)),
                    ),
                  ),
                  const Spacer(),
                  txt(
                    c,
                    '共 ${shown.length} 条 · 已选 ${ids.length} 条',
                    size: 13,
                    tone: muted,
                  ),
                  const SizedBox(width: 6),
                  act('清空', () => setState(() => ids.clear())),
                ],
              ),
              Expanded(
                child: CupertinoScrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ScrollConfiguration(
                    // 桌面默认滚动条会叠在这里，只保留与列表共用控制器的滚动条。
                    behavior: ScrollConfiguration.of(
                      c,
                    ).copyWith(scrollbars: false),
                    child: ListView.builder(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.only(right: 12),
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
                          tap: () => setState(() {
                            if (!ids.remove(m['id'])) ids.add(m['id']);
                          }),
                        );
                      },
                    ),
                  ),
                ),
              ),
              primary(
                '整理所选 ${ids.length} 条',
                ids.isEmpty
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
