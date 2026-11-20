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

  /// 使用当前输入和勾选项生成候选。演示明确标明固定样例。
  Future<void> generate(Doc p) async {
    if (input.text.trim().isEmpty) throw const FormatException('先写下她的消息。');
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
    await persist();
    if (!mounted) return;
    setState(() => busy = true);
    try {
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
        result = await ModelService(
          await readConfig(),
        ).replies(p, prompt, ctx, facts);
      }
      // 即使用户切回原话或另一人物，也把结果存入发起请求的手帐。
      await j.saveDraft(who, {
        'options': result,
        'generatedFor': '${p['name']} · $prompt',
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
        '粘贴想回复的那句话',
        lines: 3,
        onChange: (_) => guard(c, persist),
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
        txt(c, '只参考上面的消息和当前人设。', size: 15, tone: muted),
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
        busy ? null : () => guard(c, () => generate(p)),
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

/// 模型配置保存在 Keychain；导出备份不包含密钥。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// 设置控制器只在本页存活。
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  final base = TextEditingController(),
      model = TextEditingController(),
      keyInput = TextEditingController();
  String originalBase = '';
  bool ready = demo;

  /// 异步读取本机配置，错误只在页面挂载时显示。
  @override
  void initState() {
    super.initState();
    if (!demo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        guard(context, () async {
          final cfg = await readConfig();
          if (mounted) {
            setState(() {
              originalBase = str(cfg['base']);
              base.text = originalBase;
              model.text = str(cfg['model']);
              keyInput.text = str(cfg['key']);
              ready = true;
            });
          }
        });
      });
    }
  }

  /// 擦除编辑器中的明文引用。
  @override
  void dispose() {
    base.dispose();
    model.dispose();
    keyInput.dispose();
    super.dispose();
  }

  /// 备份覆盖前显式确认，数据库校验通过后才替换。
  Future<void> restore(Journal j) async {
    if (demo) throw const FormatException('请在 iPhone 上从「文件」选择备份。');
    final file = await native.invokeMethod<String>('pickJSON');
    if (file == null || !mounted) return;
    if (!await confirm(
      context,
      '恢复并替换当前手帐？',
      '请先导出现有备份。恢复将替换所有本机人物、消息、记忆、人设和草稿，模型密钥保留。',
      yes: '恢复备份',
    )) {
      return;
    }
    await j.restore(file);
    if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
  }

  /// 保存模型、管理人设和手动备份。
  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '设置', [
      heading(c, '模型接口'),
      if (demo) txt(c, '当前是虚构数据演示，关闭预览会清空改动。', tone: rust),
      const SizedBox(height: 8),
      field(
        c,
        base,
        'HTTPS 接口，例如 https://服务域名/v1',
        onChange: (v) {
          if (originalBase.isNotEmpty && v.trim() != originalBase) {
            keyInput.clear();
            originalBase = '';
          }
        },
      ),
      const SizedBox(height: 8),
      field(c, model, '模型名'),
      const SizedBox(height: 8),
      field(c, keyInput, 'API 密钥', secret: true),
      act(
        '保存到本机 Keychain',
        demo || !ready
            ? null
            : () => guard(c, () async {
                await writeConfig(base.text, model.text, keyInput.text);
                originalBase = base.text.trim();
                if (c.mounted) await notice(c, '模型配置已保存');
              }),
      ),
      heading(c, '回复'),
      line(c, '管理人设', '编辑语气、称呼和说话习惯', tap: () => push(c, const Personas())),
      heading(c, '数据备份'),
      txt(c, '备份是明文 JSON，包含私人原话，请存到你信任的位置。', tone: muted, size: 14),
      line(
        c,
        '导出完整备份',
        '包含人物、原话、记忆、人设和草稿',
        tap: () => guard(c, () async {
          if (demo) throw const FormatException('请在 iPhone 上导出本机备份。');
          final ok = await native.invokeMethod<bool>('saveJSON', j.backup());
          if (ok == true && c.mounted) await notice(c, '备份已保存');
        }),
      ),
      line(c, '恢复备份', '从文件恢复全部手帐', tap: () => guard(c, () => restore(j))),
    ]);
  }
}
