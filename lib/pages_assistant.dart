part of 'app.dart';

/// 每人的输入、选中资料、人设和候选回复组成独立草稿。
class ReplyPage extends StatefulWidget {
  const ReplyPage(this.who, {super.key, this.source, this.standalone = false});
  final String who;
  final Doc? source;
  final bool standalone;

  /// 编辑器绑定当前人物。
  @override
  State<ReplyPage> createState() => _ReplyState();
}

class _ReplyState extends State<ReplyPage> {
  final input = TextEditingController();
  final screenshots = <Uint8List>[];
  bool pickingImages = false;
  String persona = 'direct', generatedFor = '';
  List<Doc> options = [];
  Set<String> contextIds = {}, memoryIds = {};
  bool loaded = false, busy = false;
  late Journal j;

  /// 首次进入读回草稿；从原话进入时优先使用选中的原文。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    j = Shelf.of(context);
    if (loaded) {
      final draft = j.get(widget.who, 'draft', 'reply');
      options = List<Doc>.from(draft?['options'] ?? []);
      generatedFor = str(draft?['generatedFor']);
      return;
    }
    loaded = true;
    final d = j.get(widget.who, 'draft', 'reply');
    persona = str(d?['persona']).isEmpty ? 'direct' : d!['persona'];
    input.text = str(widget.source?['text'] ?? d?['input']);
    options = List<Doc>.from(d?['options'] ?? []);
    generatedFor = str(d?['generatedFor']);
    contextIds = Set<String>.from(d?['context'] ?? []);
    memoryIds = Set<String>.from(d?['memories'] ?? []);
    if (widget.source != null) {
      contextIds.clear();
      options = [];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) guard(context, () => persist(reset: true));
      });
    }
  }

  /// 页面切换时释放输入控制器。
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  /// 按编辑顺序保存到本地；生成失败不会清除输入或上次候选。
  Future<void> persist({bool reset = false}) => j.saveDraft(widget.who, {
    'input': input.text,
    'persona': persona,
    'context': contextIds.toList(),
    'memories': memoryIds.toList(),
    if (reset) 'options': <Doc>[],
    if (reset) 'generatedFor': '',
  });

  /// 勾选范围来自当前人物，点完成后才应用改变。
  Future<void> selectContext() async {
    final result = await push<({Set<String> msgs, Set<String> facts})>(
      context,
      ContextPage(widget.who, contextIds, memoryIds),
    );
    if (result == null || !mounted) return;
    setState(() {
      contextIds = result.msgs;
      memoryIds = result.facts;
    });
    await persist();
  }

  /// 多次选择按顺序追加，取消不会替换或清空原有截图。
  Future<void> chooseScreenshots() async {
    if (pickingImages || busy) return;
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

  /// 使用当前输入和勾选项生成候选。演示明确标明固定样例。
  Future<void> generate(Doc p) async {
    if (busy || pickingImages) return;
    final images = List<Uint8List>.of(screenshots);
    if (input.text.trim().isEmpty && images.isEmpty) {
      throw const FormatException('先写下她的消息，或选择聊天截图。');
    }
    final who = widget.who;
    final prompt = input.text,
        ctx = ordered(
          j,
          widget.who,
        ).where((m) => contextIds.contains(m['id'])).toList(),
        facts = j
            .rows(widget.who, 'memory')
            .where((f) => memoryIds.contains(f['id']) && f['status'] == 'saved')
            .toList();
    setState(() => busy = true);
    try {
      await persist();
      if (!mounted) return;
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
        if (str(config['key']).isEmpty) {
          throw const FormatException('请先在「设置 → 回复助手」配置模型。');
        }
        if (images.isNotEmpty) {
          if (!mounted) return;
          setState(() => busy = false);
          if (!mounted ||
              !await confirm(
                context,
                '发送 ${images.length} 张截图并拟回复？',
                '按顺序选中的完整截图、文字及参考内容将发给 ${modelUri(config['base']).host} 的 ${config['model']}。',
                yes: '生成回复',
              )) {
            return;
          }
        }
        if (!mounted) return;
        setState(() => busy = true);
        result = await ModelService(
          config,
        ).replies(p, prompt, ctx, facts, screenshots: images);
      }
      // 即使用户切回原话或另一人物，也把结果存入发起请求的手帐。
      await j.saveDraft(who, {
        'options': result,
        'generatedFor': [
          p['name'],
          if (images.isNotEmpty) '${images.length} 张聊天截图',
          if (prompt.isNotEmpty) prompt,
        ].join(' · '),
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 手动编辑一个候选，复制只写剪贴板。
  Future<void> edit(int index) async {
    final value = await push<String>(
      context,
      TextEditor('编辑候选回复', options[index]['text']),
    );
    if (value == null || !mounted) return;
    final edited = [...options];
    edited[index] = {...edited[index], 'text': value};
    await j.saveDraft(widget.who, {'options': edited});
  }

  /// 输入、人设和启用的材料置于生成按钮之前。
  @override
  Widget build(BuildContext c) {
    final profiles = j.rows('', 'persona'),
        p = j.get('', 'persona', persona) ?? profiles.first;
    final sections = <Widget>[
      if (!widget.standalone) txt(c, '回复助手', size: 32, weight: FontWeight.bold),
      heading(c, '她的消息'),
      field(
        c,
        input,
        screenshots.isEmpty ? '粘贴她的消息，或在下方选截图' : '可补充想回复的重点',
        lines: 3,
        onChange: (_) => guard(c, persist),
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
        txt(
          c,
          screenshots.isEmpty ? '只参考上面的消息和当前人设。' : '将参考聊天截图、文字补充和当前人设。',
          size: 15,
          tone: muted,
        ),
      for (final m
          in j
              .rows(widget.who, 'message')
              .where((m) => contextIds.contains(m['id'])))
        txt(c, '${m['speaker']} · ${m['text']}', size: 15),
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
                txt(c, options[i]['text']),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    act('编辑', () => guard(c, () => edit(i))),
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
    return widget.standalone
        ? sheet(c, '帮我回', sections)
        : ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: sections,
          );
  }
}

/// 勾选上下文时可以按正文搜索，永远只列出当前手帐。
class ContextPage extends StatefulWidget {
  const ContextPage(this.who, this.msgs, this.facts, {super.key});
  final String who;
  final Set<String> msgs, facts;

  /// 取消选择不会覆盖原有草稿。
  @override
  State<ContextPage> createState() => _ContextState();
}

class _ContextState extends State<ContextPage> {
  late final msgs = {...widget.msgs}, facts = {...widget.facts};
  bool showFacts = false;
  String q = '';

  /// 懒加载可勾选项，选中状态同时用图标表达。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c), selected = showFacts ? facts : msgs;
    final list =
        (showFacts
                ? j
                      .rows(widget.who, 'memory')
                      .where((v) => v['status'] == 'saved')
                : ordered(j, widget.who).reversed)
            .where((v) => str(v[showFacts ? 'summary' : 'text']).contains(q))
            .toList();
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
              CupertinoSearchTextField(onChanged: (v) => setState(() => q = v)),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (c, i) {
                    final d = list[i];
                    return line(
                      c,
                      str(d[showFacts ? 'summary' : 'text']),
                      '${d['speaker']} · ${d[showFacts ? 'topic' : 'platform']}',
                      end: Icon(
                        selected.contains(d['id'])
                            ? CupertinoIcons.check_mark_circled_solid
                            : CupertinoIcons.circle,
                      ),
                      tap: () => setState(() {
                        if (!selected.remove(d['id'])) selected.add(d['id']);
                      }),
                    );
                  },
                ),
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
  });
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
  }, client: client).availableModels();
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
              return Center(child: txt(c, '当前账号的目录中，没有可确认同时支持文字对话和识图的通用模型。'));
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
                  '共 ${all.length} 个通用多模态模型，支持文字对话和识图。',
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

/// 设置总览同时展示三项功能的有效模型，模型密钥只出现在对应的编辑表单。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// 在返回总览后更新刚保存的功能。
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  bool exporting = false, restoring = false;
  late Future<Map<ModelFeature, Doc>> configs = loadConfigs();

  /// 各功能分别读取设置，兼容只有一个全局模型的老版本。
  Future<Map<ModelFeature, Doc>> loadConfigs() async => Map.fromEntries(
    await Future.wait(
      ModelFeature.values.map((f) async => MapEntry(f, await readConfig(f))),
    ),
  );

  /// 在总览显示厂家和模型名，不泄露密钥。
  String modelLabel(Doc config) {
    final model = str(config['model']);
    if (model.isEmpty) return '未配置';
    return '${ModelProvider.fromBase(str(config['base']))?.label ?? '自定义兼容服务'} · $model';
  }

  /// 只有明确保存才刷新总览，离开未保存的表单不影响有效设置。
  Future<void> edit(ModelFeature feature, Doc current) async {
    final saved = await push<bool>(
      context,
      _FeatureModelSettings(feature: feature, initial: current),
    );
    if (saved == true && mounted) {
      setState(() {
        configs = loadConfigs();
      });
    }
  }

  /// 先显示写入状态，再序列化本机手帐，文件选择器取消后恢复按钮。
  Future<void> exportBackup(Journal j) async {
    if (demo) throw const FormatException('请在 iPhone 上导出本机备份。');
    if (exporting || restoring) return;
    setState(() => exporting = true);
    bool? saved;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      saved = await native.invokeMethod<bool>('saveJSON', j.backup());
    } finally {
      if (mounted) setState(() => exporting = false);
    }
    if (saved == true && mounted) await notice(context, '备份已保存');
  }

  /// 标记文件读取和实际恢复阶段，用户确认后才替换本机数据。
  Future<void> restore(Journal j) async {
    if (demo) throw const FormatException('请在 iPhone 上从「文件」选择备份。');
    if (exporting || restoring) return;
    setState(() => restoring = true);
    try {
      final file = await native.invokeMethod<String>('pickJSON');
      if (file == null || !mounted) return;
      setState(() => restoring = false);
      if (!await confirm(
            context,
            '恢复并替换当前手帐？',
            '请先导出现有备份。恢复将替换所有本机人物、消息、记忆、人设和草稿，模型密钥保留。',
            yes: '恢复备份',
          ) ||
          !mounted) {
        return;
      }
      setState(() => restoring = true);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await j.restore(file);
      if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  /// 模型绑定、人设与数据备份共享原有的设置入口。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '设置', [
      heading(c, 'AI 功能模型'),
      FutureBuilder<Map<ModelFeature, Doc>>(
        future: configs,
        builder: (c, s) {
          if (s.hasError) {
            return line(
              c,
              '读取模型配置失败',
              '轻点重新读取本机配置',
              tap: () => setState(() {
                configs = loadConfigs();
              }),
            );
          }
          if (!s.hasData) return const CupertinoActivityIndicator();
          final entries = s.data!;
          return Column(
            children: [
              for (final f in ModelFeature.values)
                line(
                  c,
                  f.label,
                  modelLabel(entries[f]!),
                  tap: () => edit(f, entries[f]!),
                ),
            ],
          );
        },
      ),
      heading(c, '回复'),
      line(c, '管理人设', '编辑语气、称呼和说话习惯', tap: () => push(c, const Personas())),
      heading(c, '数据备份'),
      txt(c, '备份是明文 JSON，包含私人原话，请存到你信任的位置。', tone: muted, size: 14),
      line(
        c,
        exporting ? '正在导出备份…' : '导出完整备份',
        '包含人物、原话、记忆、人设和草稿',
        end: exporting ? const CupertinoActivityIndicator() : null,
        tap: exporting || restoring
            ? null
            : () => guard(c, () => exportBackup(j)),
      ),
      line(
        c,
        restoring ? '正在处理备份…' : '恢复备份',
        '从文件恢复全部手帐',
        end: restoring ? const CupertinoActivityIndicator() : null,
        tap: exporting || restoring ? null : () => guard(c, () => restore(j)),
      ),
    ]);
  }
}

/// 编辑单个功能的厂家、模型及密钥，三项功能复用同一个多模态目录。
class _FeatureModelSettings extends StatefulWidget {
  const _FeatureModelSettings({required this.feature, required this.initial});
  final ModelFeature feature;
  final Doc initial;

  /// 新表单以当前功能的有效配置为初始草稿。
  @override
  State<_FeatureModelSettings> createState() => _FeatureModelSettingsState();
}

class _FeatureModelSettingsState extends State<_FeatureModelSettings> {
  bool saving = false;
  late final base = TextEditingController(text: str(widget.initial['base']));
  late final keyInput = TextEditingController(text: str(widget.initial['key']));
  late String model = str(widget.initial['model']);
  late ModelProvider? provider = ModelProvider.fromBase(base.text);

  /// 更换厂家时重置模型与未保存的密钥，取消选择或重选原厂家保留草稿。
  Future<void> pickProvider() async {
    final name = await choose(context, '选择模型厂家', {
      for (final item in ModelProvider.values) item.name: item.label,
    });
    if (!mounted || name == null || name == provider?.name) return;
    final next = ModelProvider.values.byName(name);
    setState(() {
      provider = next;
      base.text = next.base;
      model = '';
      keyInput.clear();
    });
  }

  /// 目录页独立持有这次请求，返回或查询失败时保留原表单。
  Future<void> pickModel() async {
    modelUri(base.text);
    final value = await push<String>(
      context,
      _ModelCatalog(base: base.text, apiKey: keyInput.text, selected: model),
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

  /// 选择其他功能或退出此页均不会把本页密钥复用到不同厂家。
  @override
  Widget build(BuildContext c) {
    final selected = provider;
    return sheet(c, '${widget.feature.label}模型', [
      if (kIsWeb)
        txt(c, '获取模型会向所选厂家验证 Key。配置仅保存在当前标签页，回复仍为演示。', size: 14, tone: muted),
      line(c, '模型厂家', selected?.label ?? '请选择厂家', tap: pickProvider),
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
          '输入此厂家的 API Key',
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
        act(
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
    ]);
  }
}
