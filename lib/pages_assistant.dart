part of 'app.dart';

/// 智能回复工作台：持久保留草稿防丢失、自动挂载人物活文档画像（雷点/改进项/哄人指南/喜好）、支持沟通场景与单条微调。
class ReplyPage extends StatefulWidget {
  const ReplyPage(this.who, {super.key, this.source, this.standalone = false});
  final String who;
  final Doc? source;
  final bool standalone;

  @override
  State<ReplyPage> createState() => _ReplyState();
}

class _ReplyState extends State<ReplyPage> {
  final input = TextEditingController(), notes = TextEditingController();
  final editInput = TextEditingController();
  final screenshots = <Uint8List>[];
  http.Client? replyClient;
  int? editing;
  int? refiningIndex;
  bool pickingImages = false;
  String persona = 'direct', scene = 'auto', generatedFor = '';
  bool autoProfile = true, autoRecent = true;
  List<Doc> options = [];
  Set<String> contextIds = {}, memoryIds = {};
  bool loaded = false, busy = false;
  late Journal j;

  @override
  void initState() {
    super.initState();
    // 进入页面默认不自动弹出键盘，保持阅读视野整洁。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  /// 初始化恢复当前人物的持久草稿：切页签、选参考或切去微信复制消息返回后内容均完好保留。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    j = Shelf.of(context);
    if (loaded) return;
    loaded = true;
    final d = j.get(widget.who, 'draft', 'reply');
    persona = str(d?['persona']).isEmpty ? 'direct' : str(d!['persona']);
    scene = replyScenes.containsKey(d?['scene']) ? str(d!['scene']) : 'auto';
    autoProfile = d?['autoProfile'] != false;
    autoRecent = d?['autoRecent'] != false;
    contextIds = Set<String>.from(d?['context'] as List? ?? const []);
    memoryIds = Set<String>.from(d?['memories'] as List? ?? const []);

    if (widget.source != null) {
      input.text = str(widget.source!['text']);
      notes.clear();
      options = [];
      // 从具体某条聊天点「帮我回」进入时，默认以该条所在会话的前置紧邻对话为背景。
      contextIds.clear();
    } else {
      input.text = str(d?['input']);
      notes.text = str(d?['notes']);
      final savedOpts = d?['options'];
      if (savedOpts is List) {
        options = [
          for (final item in savedOpts)
            if (item is Map) Map<String, dynamic>.from(item),
        ];
      }
      generatedFor = str(d?['generatedFor']);
    }
  }

  @override
  void dispose() {
    replyClient?.close();
    replyClient = null;
    input.dispose();
    notes.dispose();
    editInput.dispose();
    super.dispose();
  }

  /// 持久化当前回复工作台状态（含输入文本、备注、人设、场景与候选结果）。
  Future<void> persist() => j.saveDraft(widget.who, {
    'persona': persona,
    'scene': scene,
    'autoProfile': autoProfile,
    'autoRecent': autoRecent,
    'context': contextIds.toList(),
    'memories': memoryIds.toList(),
    if (!widget.standalone) ...{
      'input': input.text,
      'notes': notes.text,
      'options': options,
      'generatedFor': generatedFor,
    },
  });

  /// 用户主动点击「清空本轮」时重置输入框、备注、截图与候选结果，保留人设与偏好开关。
  Future<void> clearCurrentRound() async {
    FocusManager.instance.primaryFocus?.unfocus();
    replyClient?.close();
    setState(() {
      replyClient = null;
      busy = false;
      refiningIndex = null;
      editing = null;
      input.clear();
      notes.clear();
      editInput.clear();
      screenshots.clear();
      options = [];
      generatedFor = '';
    });
    await persist();
  }

  /// 选择额外参考的跨会话原话或单条记忆，返回后保留已输入的对方消息与截图。
  Future<void> selectContext() async {
    await persist();
    if (!mounted) return;
    final result = await push<({Set<String> msgs, Set<String> facts})>(
      context,
      ContextPage(
        widget.who,
        contextIds,
        memoryIds,
        source: widget.source?['id'] as String?,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      contextIds = result.msgs;
      memoryIds = result.facts;
    });
    await persist();
  }

  /// 添加聊天截图附件（不清空已有输入与备注）。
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

  /// 计算本次自动附带的近期会话上下文（避免没有手选参考时 AI 缺乏前因后果）。
  List<Doc> _effectiveContextMessages() {
    final all = ordered(j, widget.who);
    if (contextIds.isNotEmpty) {
      return [for (final m in all) if (contextIds.contains(m['id'])) m];
    }
    if (!autoRecent || all.isEmpty) return const [];
    if (widget.source != null) {
      final key = _chatKey(widget.source!);
      final thread = all.where((m) => _chatKey(m) == key).toList();
      final idx = thread.indexWhere((m) => m['id'] == widget.source!['id']);
      if (idx > 0) {
        final start = idx - 6 < 0 ? 0 : idx - 6;
        return thread.sublist(start, idx);
      }
      return const [];
    }
    final latestKey = _chatKey(all.last);
    final recentThread = all.where((m) => _chatKey(m) == latestKey).toList();
    return recentThread.length <= 6
        ? recentThread
        : recentThread.sublist(recentThread.length - 6);
  }

  /// 弹窗预览当前自动挂载给 AI 的结构化人物画像摘要，确保雷点与改进项一目了然。
  Future<void> previewDigest(Doc digest) async {
    final lines = <String>[];
    void addGroup(String label, Object? val) {
      if (val is String && val.isNotEmpty) {
        lines.add('【$label】\n$val');
      } else if (val is List && val.isNotEmpty) {
        lines.add('【$label】\n${val.map((e) => '· $e').join('\n')}');
      }
    }

    addGroup('核心守护目标', digest['coreMotto']);
    addGroup('绝对雷点红线（严禁触碰）', digest['strictTaboos']);
    addGroup('我的沟通改进项与承诺', digest['myCommunicationRules']);
    addGroup('哄她流程与相处原则', digest['coaxAndConflictGuide']);
    addGroup('个人简介', digest['basicProfile']);
    addGroup('她的喜好', digest['likes']);
    addGroup('不喜欢与忌口', digest['dislikesAndAllergies']);
    addGroup('重要日子', digest['importantDates']);
    addGroup('待实现心愿', digest['pendingWishes']);
    addGroup('社交圈与重要的人', digest['socialCircle']);

    await push<void>(
      context,
      sheet(context, '已关联的档案画像', [
        txt(
          context,
          lines.isEmpty
              ? '当前人物档案尚无已保存条目。整理聊天记录或手动添加雷点、喜好、改进项后，回复助手会自动参考。'
              : lines.join('\n\n'),
          size: 15,
        ),
      ]),
    );
  }

  /// 生成三条候选回复：支持直接多模态看图，也支持纯文本强模型（如 DeepSeek）借由截图识别协同转写后拟稿。
  Future<void> generate(Doc p) async {
    if (replyClient != null || pickingImages || refiningIndex != null) return;
    final images = List<Uint8List>.of(screenshots);
    if (input.text.trim().isEmpty && images.isEmpty) {
      throw const FormatException('请先粘贴或输入她的消息，或添加聊天截图。');
    }
    final person = j.get('', 'person', widget.who);
    final allMem = j.rows(widget.who, 'memory');
    final digest = autoProfile ? buildProfileDigest(person, allMem) : const <String, dynamic>{};
    final ctx = _effectiveContextMessages();
    final manualFacts = allMem
        .where((f) => memoryIds.contains(f['id']) && f['status'] == 'saved')
        .toList();

    var promptText = input.text.trim();
    final noteText = notes.text.trim();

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
            'label': scene == 'coax' ? '先接住情绪' : '自然回应',
            'tip': '先肯定她的感受，遵守句末不加老气表情的要求',
            'text': p['id'] == 'playful'
                ? '辛苦啦，今天的大脑可以先下班歇会儿了'
                : p['id'] == 'warm'
                ? '听起来今天真的挺累的，先别想那么多，好好歇一歇'
                : '辛苦了，先放松歇一会儿吧',
          },
          {
            'label': '体贴追问',
            'tip': '顺着她的话给台阶，让她愿意多倾诉',
            'text': '今天哪件事最耗你精力呀，跟我说说',
          },
          {
            'label': '行动陪伴',
            'tip': '给出具体安稳的陪伴感',
            'text': '晚点想吃点酸辣开胃的还是喝杯果茶，我给你点好',
          },
        ];
      } else {
        final config = await readConfig(ModelFeature.reply);
        if (replyClient != client) return;
        if (str(config['key']).trim().isEmpty ||
            str(config['model']).trim().isEmpty) {
          throw const FormatException('请先在「设置 → 回复助手」配置模型和 API Key。');
        }

        var directImages = images;
        if (images.isNotEmpty) {
          final canDirectVision = configSupportsDirectVision(config);
          Doc? visionFallbackConfig;
          if (!canDirectVision) {
            final sCfg = await readConfig(ModelFeature.screenshot);
            if (str(sCfg['key']).trim().isNotEmpty &&
                str(sCfg['model']).trim().isNotEmpty) {
              visionFallbackConfig = sCfg;
            } else {
              throw const FormatException(
                '当前回复模型（如 DeepSeek 纯文本模型）不支持直接看图。请先在「设置 → 截图识别」配置一个视觉模型以自动协同识图，或更换支持看图的回复模型。',
              );
            }
          }
          if (!mounted) return;
          setState(() => busy = false);
          final desc = visionFallbackConfig == null
              ? '将所选截图、原话、场景及档案画像发给 ${modelUri(str(config['base'])).host}（${config['model']}）拟稿。'
              : '将先用「截图识别」模型（${visionFallbackConfig['model']}）提取图中对话，再交由 ${config['model']} 结合档案画像生成回复。';
          if (!await confirm(
            context,
            '发送 ${images.length} 张截图并生成回复？',
            desc,
            yes: '生成回复',
          )) {
            return;
          }
          if (replyClient != client) return;
          setState(() => busy = true);

          if (visionFallbackConfig != null) {
            final visionSvc = ModelService(visionFallbackConfig, client: client);
            final transcribed = <String>[];
            for (final img in images) {
              final bubbles = await visionSvc.chatBubbles(img, '微信');
              for (final b in bubbles) {
                transcribed.add('${b.speaker}：${b.text}');
              }
            }
            if (transcribed.isNotEmpty) {
              final joined = '【聊天截图对话记录】\n${transcribed.join('\n')}';
              promptText = promptText.isEmpty ? joined : '$joined\n\n【补充消息】\n$promptText';
            }
            directImages = const [];
          }
        }

        result = await ModelService(config, client: client).replies(
          p,
          promptText,
          ctx,
          manualFacts,
          screenshots: directImages,
          notes: noteText,
          scene: scene,
          profileDigest: digest,
        );
      }

      if (replyClient != client) return;
      final sceneLabel = replyScenes[scene]?.label ?? '智能判断';
      setState(() {
        options = [for (final r in result) Map<String, dynamic>.from(r)];
        editing = null;
        editInput.clear();
        generatedFor = [
          p['name'],
          sceneLabel,
          if (autoProfile && digest.isNotEmpty) '含档案画像',
          if (images.isNotEmpty) '${images.length} 张截图',
        ].join(' · ');
      });
      await persist();
    } catch (_) {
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

  /// 对单条候选回复执行快捷或自定义微调重写。
  Future<void> refineCandidate(int index, Doc p) async {
    if (busy || refiningIndex != null) return;
    final choice = await choose(context, '微调这条回复', const {
      'warmer': '更温柔共情一点，先安抚情绪',
      'shorter': '再简短自然一点，像随口聊天',
      'no_emoji': '去掉所有表情符号和波浪号',
      'humorous': '加一点轻松俏皮感，不要太沉重',
      'custom': '输入自定义修改意见…',
    });
    if (!mounted || choice == null) return;
    String? instruction;
    if (choice == 'custom') {
      instruction = await askText(
        context,
        '想怎么微调这条回复？',
        hint: '例如：加上周末带她去吃火锅的提议',
      );
    } else {
      instruction = const {
        'warmer': '语气更温柔真诚一点，先接住她的情绪和委屈',
        'shorter': '改得更简短自然一点，去掉书面腔和多余字句',
        'no_emoji': '去掉所有 emoji 表情符号和多余语气标点，保持干净自然',
        'humorous': '适当轻松俏皮一点，缓解紧绷气氛，但绝不敷衍',
      }[choice];
    }
    if (!mounted || instruction == null || instruction.trim().isEmpty) return;

    if (demo) {
      setState(() {
        options[index] = {
          ...options[index],
          'text': '${options[index]['text']}（已按“$instruction”微调）',
        };
      });
      await persist();
      return;
    }

    final config = await readConfig(ModelFeature.reply);
    if (str(config['key']).trim().isEmpty) {
      throw const FormatException('请先在「设置 → 回复助手」配置模型。');
    }
    final digest = autoProfile
        ? buildProfileDigest(
            j.get('', 'person', widget.who),
            j.rows(widget.who, 'memory'),
          )
        : null;

    setState(() => refiningIndex = index);
    try {
      final refined = await ModelService(config).refineReply(
        persona: p,
        originalText: str(options[index]['text']),
        tweakInstruction: instruction,
        incomingMessage: input.text,
        profileDigest: digest,
      );
      if (!mounted) return;
      setState(() {
        options[index] = {...options[index], 'text': refined};
      });
      await persist();
    } finally {
      if (mounted) setState(() => refiningIndex = null);
    }
  }

  void edit(int index) => setState(() {
    editing = index;
    editInput.text = str(options[index]['text']);
  });

  Future<void> finishEdit({required bool save}) async {
    if (save && editInput.text.trim().isEmpty) return;
    setState(() {
      if (save) {
        options[editing!] = {...options[editing!], 'text': editInput.text};
      }
      editing = null;
      editInput.clear();
    });
    if (save) await persist();
  }

  @override
  Widget build(BuildContext c) {
    final profiles = j.rows('', 'persona');
    final p = j.get('', 'persona', persona) ?? profiles.first;
    final person = j.get('', 'person', widget.who);
    final name = str(person?['name']);
    final allMemories = j.rows(widget.who, 'memory');
    final savedMemories = allMemories
        .where((f) => f['status'] == 'saved')
        .toList();
    final tabooCount = savedMemories
        .where((f) => sectionOf(f) == ProfileSection.taboos)
        .length;
    final ruleCount = savedMemories
        .where(
          (f) =>
              sectionOf(f) == ProfileSection.todos ||
              sectionOf(f) == ProfileSection.guide,
        )
        .length;
    final digest = buildProfileDigest(person, savedMemories);
    final ctxMessages = _effectiveContextMessages();
    final hasAnyDraft =
        input.text.isNotEmpty ||
        notes.text.isNotEmpty ||
        screenshots.isNotEmpty ||
        options.isNotEmpty;

    final sections = <Widget>[
      if (!widget.standalone)
        Row(
          children: [
            Expanded(
              child: txt(c, '回复助手', size: 30, weight: FontWeight.bold),
            ),
            if (hasAnyDraft)
              act(
                '清空本轮',
                busy ? null : () => guard(c, clearCurrentRound),
                icon: CupertinoIcons.refresh,
              ),
          ],
        ),

      heading(c, '她的消息'),
      field(
        c,
        input,
        screenshots.isEmpty ? '粘贴或输入她发来的话，或在下方添加聊天截图' : '可补充截图之外她刚说的话',
        lines: 3,
        onChange: (_) => persist(),
      ),
      if (screenshots.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: screenshotStrip(
            c,
            screenshots,
            busy || pickingImages
                ? null
                : (i) => setState(() => screenshots.removeAt(i)),
          ),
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

      heading(c, '沟通场景'),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final entry in replyScenes.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  minimumSize: Size.zero,
                  color: col(c, scene == entry.key ? rust : panel),
                  borderRadius: BorderRadius.circular(18),
                  onPressed: () {
                    setState(() => scene = entry.key);
                    persist();
                  },
                  child: Text(
                    entry.value.label,
                    style: TextStyle(
                      fontSize: 14,
                      color: scene == entry.key
                          ? CupertinoColors.white
                          : col(c, ink),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),

      heading(c, '给 AI 的备注（选填）'),
      field(
        c,
        notes,
        '补充当前前因后果、你的真实想法，或嘱咐 AI 怎么接话',
        lines: 2,
        onChange: (_) => persist(),
      ),

      heading(
        c,
        '参考与人设',
        trailing: '管理人设',
        onTap: () => push(c, const Personas()),
      ),
      paperCard(
        c,
        Column(
          children: [
            line(
              c,
              '我的人设：${p['name']}',
              str(p['instruction']),
              tap: () async {
                final id = await choose(c, '切换说话人设', {
                  for (final x in profiles) x['id']: str(x['name']),
                });
                if (id != null && mounted) {
                  setState(() => persona = id);
                  await persist();
                }
              },
            ),
            line(
              c,
              '自动挂载她的档案画像',
              autoProfile
                  ? (digest.isEmpty
                        ? '档案暂无条目（录入后自动避开雷点与忌口）'
                        : '已关联 · 含 $tabooCount 条雷点红线 · $ruleCount 条相处与改进准则')
                  : '已关闭（仅使用下方勾选内容）',
              end: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (autoProfile && digest.isNotEmpty)
                    CupertinoButton(
                      padding: const EdgeInsets.only(right: 8),
                      minimumSize: Size.zero,
                      onPressed: () => previewDigest(digest),
                      child: txt(c, '预览', size: 13, tone: rust),
                    ),
                  CupertinoSwitch(
                    value: autoProfile,
                    onChanged: (v) {
                      setState(() => autoProfile = v);
                      persist();
                    },
                  ),
                ],
              ),
              tap: () {
                setState(() => autoProfile = !autoProfile);
                persist();
              },
            ),
            line(
              c,
              contextIds.isEmpty ? '自动附带最近对话语境' : '已手动指定 ${contextIds.length} 条对话参考',
              contextIds.isEmpty
                  ? (autoRecent
                        ? '已开启（当前附带最近 ${ctxMessages.length} 条原话）'
                        : '已关闭')
                  : '点击修改或增补参考原话',
              end: contextIds.isEmpty
                  ? CupertinoSwitch(
                      value: autoRecent,
                      onChanged: (v) {
                        setState(() => autoRecent = v);
                        persist();
                      },
                    )
                  : null,
              tap: contextIds.isEmpty
                  ? () {
                      setState(() => autoRecent = !autoRecent);
                      persist();
                    }
                  : () => guard(c, selectContext),
            ),
            line(
              c,
              '本次额外指定参考',
              contextIds.isEmpty && memoryIds.isEmpty
                  ? '可跨会话搜索勾选特定原话或记忆'
                  : '已选 ${contextIds.length} 条原话 · ${memoryIds.length} 条记忆',
              tap: () => guard(c, selectContext),
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),

      if (contextIds.isNotEmpty) ...[
        const SizedBox(height: 8),
        for (final m in ctxMessages) _chatBubble(c, name, m, showOrigin: true),
      ],

      const SizedBox(height: 20),
      primary(
        busy
            ? '正在结合档案拟回复…'
            : demo
            ? '查看演示回复'
            : options.isEmpty
            ? '生成三种回复'
            : '重新生成三种回复',
        busy || pickingImages || refiningIndex != null
            ? null
            : () => guard(c, () => generate(p)),
        loading: busy,
      ),

      if (options.isNotEmpty) ...[
        heading(c, demo ? '演示候选' : '候选回复'),
        if (generatedFor.isNotEmpty)
          txt(c, generatedFor, size: 13, tone: muted, lines: 2),
        for (var i = 0; i < options.length; i++)
          paperCard(
            c,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: txt(
                        c,
                        str(options[i]['label']),
                        tone: rust,
                        size: 14,
                        weight: FontWeight.w600,
                      ),
                    ),
                    if (refiningIndex == i)
                      const CupertinoActivityIndicator(radius: 7),
                  ],
                ),
                if (str(options[i]['tip']).trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: txt(
                      c,
                      str(options[i]['tip']),
                      size: 12,
                      tone: muted,
                    ),
                  ),
                const SizedBox(height: 8),
                if (editing == i)
                  field(c, editInput, '编辑候选回复', lines: 3)
                else
                  txt(c, str(options[i]['text']), size: 17),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: editing == i
                      ? [
                          act('取消', () => finishEdit(save: false)),
                          act('保存', () => finishEdit(save: true)),
                        ]
                      : [
                          act(
                            '微调',
                            busy || refiningIndex != null
                                ? null
                                : () => guard(c, () => refineCandidate(i, p)),
                            icon: CupertinoIcons.wand_stars,
                            loading: refiningIndex == i,
                          ),
                          act('编辑', () => edit(i)),
                          act(
                            '复制',
                            () => guard(c, () async {
                              await Clipboard.setData(
                                ClipboardData(text: str(options[i]['text'])),
                              );
                              if (c.mounted) await notice(c, '已复制到剪贴板');
                            }),
                          ),
                        ],
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(15, 12, 12, 2),
            margin: const EdgeInsets.only(top: 12),
          ),
      ],
    ];

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: widget.standalone
          ? sheet(
              c,
              '帮我回',
              sections,
              action: hasAnyDraft
                  ? act('清空', () => guard(c, clearCurrentRound))
                  : null,
            )
          : ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: sections,
            ),
    );
  }
}

/// 跨会话搜索并勾选额外参考的原话与档案记忆。
class ContextPage extends StatefulWidget {
  const ContextPage(this.who, this.msgs, this.facts, {this.source, super.key});
  final String who;
  final String? source;
  final Set<String> msgs, facts;

  @override
  State<ContextPage> createState() => _ContextState();
}

class _ContextState extends State<ContextPage> {
  late final msgs = {...widget.msgs}, facts = {...widget.facts};
  late List<Doc> _history;
  _ChatKey? _chat;
  bool showFacts = false;
  String q = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _history = ordered(Shelf.of(context), widget.who);
  }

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
              act('清空已选 (${msgs.length})', () => setState(msgs.clear)),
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
                if (!msgs.remove(m['id'])) msgs.add(str(m['id']));
              }),
            ),
          ),
        ),
      ],
    );
  }

  Widget _memoryChoices(BuildContext c, Journal j) {
    final needle = q.trim().toLowerCase();
    final list = j
        .rows(widget.who, 'memory')
        .where(
          (v) =>
              v['status'] == 'saved' &&
              (needle.isEmpty ||
                  str(v['summary']).toLowerCase().contains(needle) ||
                  str(v['slot']).toLowerCase().contains(needle)),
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
          '${sectionOf(d).title} · ${d['slot']}',
          end: Icon(
            facts.contains(d['id'])
                ? CupertinoIcons.check_mark_circled_solid
                : CupertinoIcons.circle,
          ),
          tap: () => setState(() {
            if (!facts.remove(d['id'])) facts.add(str(d['id']));
          }),
        );
      },
    );
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('本次额外参考'),
        trailing: act(
          '完成',
          () => Navigator.pop(c, (msgs: msgs, facts: facts)),
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              CupertinoSlidingSegmentedControl<bool>(
                groupValue: showFacts,
                children: const {false: Text('聊天原话'), true: Text('特定档案条目')},
                onValueChanged: (v) => setState(() => showFacts = v ?? false),
              ),
              const SizedBox(height: 10),
              CupertinoSearchTextField(
                placeholder: showFacts ? '搜索档案条目' : '搜索聊天原话或分享标题',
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

/// 通用多行文本编辑器。
class TextEditor extends StatefulWidget {
  const TextEditor(this.title, this.value, {super.key});
  final String title, value;

  @override
  State<TextEditor> createState() => _TextEditState();
}

class _TextEditState extends State<TextEditor> {
  late final ctrl = TextEditingController(text: widget.value);

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => sheet(c, widget.title, [
    field(c, ctrl, '写点什么', lines: 4),
    const SizedBox(height: 20),
    primary('保存', () {
      if (ctrl.text.trim().isNotEmpty) Navigator.pop(c, ctrl.text);
    }),
  ]);
}

/// 管理回复说话人设。
class Personas extends StatelessWidget {
  const Personas({super.key});

  @override
  Widget build(BuildContext c) => sheet(c, '我的人设', [
    for (final p in Shelf.of(c).rows('', 'persona'))
      line(
        c,
        str(p['name']),
        str(p['instruction']),
        tap: () => push(c, PersonaEdit(p)),
      ),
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

  @override
  State<PersonaEdit> createState() => _PersonaState();
}

class _PersonaState extends State<PersonaEdit> {
  late final name = TextEditingController(text: str(widget.p?['name'])),
      instruction = TextEditingController(text: str(widget.p?['instruction']));

  @override
  void dispose() {
    name.dispose();
    instruction.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    final isCustom =
        widget.p != null &&
        !builtinPersonas.any((b) => b['id'] == widget.p!['id']);
    return sheet(c, widget.p == null ? '新建人设' : '编辑人设', [
      heading(c, '人设名称'),
      field(c, name, '例如：平时的我'),
      heading(c, '说话习惯与语气'),
      field(c, instruction, '例如：短句自然、叫她宝宝、句尾不加老气表情', lines: 4),
      const SizedBox(height: 18),
      primary(
        '保存人设',
        () => guard(c, () async {
          if (name.text.trim().isEmpty || instruction.text.trim().isEmpty) {
            throw const FormatException('请填写人设名称和说话习惯。');
          }
          await j.save([
            change('', 'persona', {
              'id': widget.p?['id'] ?? uid(),
              'name': name.text.trim(),
              'instruction': instruction.text.trim(),
            }),
          ]);
          if (c.mounted) Navigator.pop(c);
        }),
      ),
      if (isCustom && j.rows('', 'persona').length > 1)
        act(
          '删除此自定义人设',
          () => guard(c, () async {
            if (await confirm(
              c,
              '删除这个人设？',
              '删除后不可恢复。',
              yes: '删除',
              destructive: true,
            )) {
              await j.save(const []);
              if (c.mounted) Navigator.pop(c);
            }
          }),
          destructive: true,
        ),
    ]);
  }
}

/// 在线查询并搜索账号可见的模型目录（按场景自动区分是否要求图片视觉能力）。
class _ModelCatalog extends StatefulWidget {
  const _ModelCatalog({
    required this.base,
    required this.apiKey,
    required this.selected,
    this.requireVision = false,
  });
  final bool requireVision;
  final String base, apiKey, selected;

  @override
  State<_ModelCatalog> createState() => _ModelCatalogState();
}

class _ModelCatalogState extends State<_ModelCatalog> {
  final client = http.Client();
  late final catalog = ModelService({
    'base': widget.base,
    'key': widget.apiKey,
  }, client: client).availableModels(requireVision: widget.requireVision);
  String query = '';

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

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
                  err is FormatException
                      ? err.message
                      : '读取模型目录失败，可返回直接手动填写模型 ID。',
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
                  widget.requireVision
                      ? '当前账号目录中没有可确认支持图片识别的多模态模型，可返回手动填写模型 ID。'
                      : '当前账号未返回可用对话模型，可返回手动输入模型 ID。',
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
                  widget.requireVision
                      ? '共 ${all.length} 个支持图片输入的视觉对话模型。'
                      : '共 ${all.length} 个可用对话模型（支持纯文本与多模态）。',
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

typedef _SettingsData = ({
  Map<ModelProvider, Doc> providers,
  Map<ModelFeature, Doc> features,
});

/// 设置中心：包含「服务商 API Key」「AI 功能模型」「回复人设」与分级安全的「数据管理与清理」（不设备份导出）。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  late Future<_SettingsData> configs = loadConfigs();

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

  String modelLabel(Doc config) {
    final model = str(config['model']);
    if (model.isEmpty) return '未配置';
    return '${ModelProvider.fromBase(str(config['base']))?.label ?? '自定义兼容服务'} · $model';
  }

  String providerStatus(ModelProvider provider, Doc config) {
    final hasKey = str(config['key']).isNotEmpty;
    if (!hasKey) return '未配置';
    if (provider == ModelProvider.custom) {
      final host = Uri.tryParse(str(config['base']))?.host ?? '';
      return host.isEmpty ? '已配置' : '已配置 · $host';
    }
    return '已配置 API Key';
  }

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

  /// 构建分级数据清理卡片，明确影响范围并强制二次确认。
  Widget _dataCleanupSection(BuildContext c, Journal j) {
    final who = j.current;
    final person = who.isEmpty ? null : j.get('', 'person', who);
    final pName = str(person?['name']);
    final msgCount = who.isEmpty ? 0 : j.rows(who, 'message').length;
    final allMem = who.isEmpty ? const <Doc>[] : j.rows(who, 'memory');
    final savedCount = allMem
        .where(
          (f) => f['status'] == 'saved' && sectionOf(f) != ProfileSection.shares,
        )
        .length;
    final pendingCount = allMem.where((f) => f['status'] == 'pending').length;
    final peopleCount = j.rows('', 'person').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(c, '数据管理与清理'),
        txt(
          c,
          person == null
              ? '当前尚无人物档案。所有清理操作均在本机执行且不可撤销。'
              : '当前档案「$pName」：聊天原话 $msgCount 条 · 档案条目 $savedCount 条 · 待确认 $pendingCount 条。',
          size: 13,
          tone: muted,
        ),
        _card(c, [
          if (person != null) ...[
            line(
              c,
              '清理待确认队列',
              pendingCount == 0
                  ? '当前没有待确认记录'
                  : '清空「$pName」尚未处理的 $pendingCount 条待确认候选，不影响已有档案和原话',
              tap: pendingCount == 0
                  ? null
                  : () => guard(c, () async {
                      if (!await confirm(
                        c,
                        '清空 $pendingCount 条待确认记录？',
                        '已保存的人物档案和聊天原话不受影响。',
                        yes: '确认清空',
                        destructive: true,
                      )) {
                        return;
                      }
                      final n = await j.clearPendingMemories(who);
                      if (c.mounted) await notice(c, '已清理 $n 条待确认记录');
                    }),
            ),
            line(
              c,
              '重置自动提取的档案（保留原话）',
              '清除 AI 提取记录并重置原话“已整理”标记，保留手写记录与全部原话以便换模型重整',
              tap: () => guard(c, () async {
                if (!await confirm(
                  c,
                  '重置「$pName」的自动提取档案？',
                  '手动录入的档案与全部聊天原话会完整保留，重置后可随时重新执行分幕提炼。',
                  yes: '确认重置',
                  destructive: true,
                )) {
                  return;
                }
                final n = await j.clearExtractedMemories(who, keepManual: true);
                if (c.mounted) {
                  await notice(c, '已清理 $n 条自动提取记录', '原话已恢复为未整理状态。');
                }
              }),
            ),
            line(
              c,
              '清理聊天原话历史',
              msgCount == 0
                  ? '当前没有已导入的聊天原话'
                  : '清空「$pName」的 $msgCount 条底层聊天消息以释放空间，保留已整理的个人档案文档',
              tap: msgCount == 0
                  ? null
                  : () => guard(c, () async {
                      if (!await confirm(
                        c,
                        '清空 $msgCount 条聊天原话？',
                        '清空后无法再点开查看历史聊天气泡，但已整理到首页的个人档案文字会完整保留。',
                        yes: '清空原话',
                        destructive: true,
                      )) {
                        return;
                      }
                      final n = await j.clearChatHistory(who);
                      if (c.mounted) await notice(c, '已清空 $n 条聊天原话');
                    }),
            ),
            line(
              c,
              '删除当前人物档案（「$pName」）',
              '彻底删除该人物的全部档案、原话与草稿（不可恢复）',
              tap: () => guard(c, () async {
                if (!await confirm(
                  c,
                  '彻底删除「$pName」？',
                  '该人物名下的全部个人档案、聊天原话与草稿都将被永久删除，无法恢复。',
                  yes: '永久删除',
                  destructive: true,
                )) {
                  return;
                }
                await j.deletePersonArchive(who);
                if (c.mounted) await notice(c, '已删除「$pName」档案');
              }),
            ),
          ],
          line(
            c,
            '清空全部本机数据',
            peopleCount == 0
                ? '重置全部本机缓存与模型配置'
                : '彻底清空全部 $peopleCount 个人物档案、聊天记录与任务状态',
            tap: () => guard(c, () async {
              final choice = await choose(c, '选择清空范围', const {
                'data_only': '清空全部人物与聊天数据（保留 API Key）',
                'everything': '彻底清空全部数据及已保存的 API Key',
              });
              if (!c.mounted || choice == null) return;
              final wipeKeys = choice == 'everything';
              if (!await confirm(
                c,
                '确认执行全量清空？',
                wipeKeys
                    ? '本机所有人物档案、聊天原话及全部服务商 API Key 都将被永久清除，无法恢复。'
                    : '本机所有人物档案与聊天原话都将被永久清除，已配置的 API Key 将保留。',
                yes: '确认清空',
                destructive: true,
              )) {
                return;
              }
              await j.clearAllLocalData();
              if (wipeKeys) {
                await clearAllSavedModelConfigs();
                if (mounted) {
                  setState(() {
                    configs = loadConfigs();
                  });
                }
              }
              if (c.mounted) await notice(c, '本机数据已清空');
            }),
          ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final j = Shelf.of(c);
    return sheet(c, '设置', [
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
                '按服务商统一保存 API Key，下方三大功能可直接复用（支持 DeepSeek、Gemini、百炼、OpenAI 及兼容网关）。',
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
              txt(
                c,
                '截图识别需视觉模型；回复助手与档案整理支持任意文本或视觉模型（如 deepseek-chat、gemini-2.5-pro、gpt-4.1、qwen-max）。',
                size: 13,
                tone: muted,
              ),
              _card(c, [
                for (final f in activeModelFeatures)
                  line(
                    c,
                    f.label,
                    modelLabel(data.features[f]!),
                    tap: () =>
                        editFeature(f, data.features[f]!, data.providers),
                  ),
              ]),
            ],
          );
        },
      ),
      heading(c, '回复偏好'),
      _card(c, [
        line(c, '管理人设', '编辑你的说话语气、称呼习惯', tap: () => push(c, const Personas())),
      ]),
      _dataCleanupSection(c, j),
    ]);
  }
}

/// 单个服务商 API Key 配置页。
class _ProviderKeySettings extends StatefulWidget {
  const _ProviderKeySettings({required this.provider, required this.initial});
  final ModelProvider provider;
  final Doc initial;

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

  @override
  void dispose() {
    base.dispose();
    keyInput.dispose();
    super.dispose();
  }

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

  @override
  Widget build(BuildContext c) {
    final isCustom = widget.provider == ModelProvider.custom;
    final hasExisting = str(widget.initial['key']).isNotEmpty;
    final hint = switch (widget.provider) {
      ModelProvider.google => '输入 Google AI Studio 的 Gemini API Key',
      ModelProvider.deepseek => '输入 DeepSeek 官方 API Key',
      ModelProvider.openai => '输入 OpenAI API Key',
      _ => '输入此服务商的 API Key',
    };
    return sheet(c, widget.provider.label, [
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
                        '清除后将不再自动填充。',
                        yes: '清除',
                        destructive: true,
                      ) &&
                      mounted) {
                    await saveKey(clear: true);
                  }
                }),
          destructive: true,
        ),
    ]);
  }
}

/// 单个 AI 功能模型分配页：支持所有服务商（含档案整理）、支持在线目录点选或直接手动填写模型 ID。
class _FeatureModelSettings extends StatefulWidget {
  const _FeatureModelSettings({
    required this.feature,
    required this.initial,
    this.providerConfigs = const {},
  });
  final ModelFeature feature;
  final Doc initial;
  final Map<ModelProvider, Doc> providerConfigs;

  @override
  State<_FeatureModelSettings> createState() => _FeatureModelSettingsState();
}

class _FeatureModelSettingsState extends State<_FeatureModelSettings> {
  bool saving = false;
  late final base = TextEditingController(text: str(widget.initial['base']));
  late final keyInput = TextEditingController(text: str(widget.initial['key']));
  late final modelCtrl = TextEditingController(
    text: str(widget.initial['model']),
  );
  late ModelProvider? provider = ModelProvider.fromBase(base.text);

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

  /// 切换服务商时自动带入已保存的该服务商 API Key。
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
      modelCtrl.clear();
      keyInput.text = str(saved['key']);
    });
  }

  /// 从在线目录获取并选择模型。
  Future<void> pickModel() async {
    modelUri(base.text);
    final value = await push<String>(
      context,
      _ModelCatalog(
        base: base.text,
        apiKey: keyInput.text,
        selected: modelCtrl.text.trim(),
        requireVision: widget.feature == ModelFeature.screenshot,
      ),
    );
    if (mounted && value != null) {
      setState(() => modelCtrl.text = value);
    }
  }

  @override
  void dispose() {
    base.dispose();
    keyInput.dispose();
    modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final selected = provider;
    final desc = switch (widget.feature) {
      ModelFeature.screenshot => '用于从微信 / 抖音 / 小红书聊天截图中识别双方原话气泡，需选择支持图片输入的视觉模型。',
      ModelFeature.reply => '用于结合她的个人档案（雷点、改进项、哄人流程、喜好）拟写三条回复。若选纯文本模型（如 deepseek-chat），发图时会自动协同截图识别模型。',
      ModelFeature.batch => '用于将导入的历史聊天按对话幕提炼为结构化个人档案，支持 DeepSeek、Gemini、百炼、OpenAI 等任意文本对话模型。',
      ModelFeature.memory => '',
    };

    return sheet(c, '${widget.feature.label}模型', [
      if (desc.isNotEmpty) txt(c, desc, size: 14, tone: muted),
      const SizedBox(height: 6),
      line(
        c,
        '模型厂家',
        selected?.label ?? '请选择厂家',
        tap: pickProvider,
      ),
      if (selected == ModelProvider.custom) ...[
        heading(c, '兼容接口地址'),
        field(
          c,
          base,
          'HTTPS 基础地址，例如 https://example.com/v1',
          onChange: (_) => setState(() {}),
        ),
      ],
      if (selected != null && base.text.trim().isNotEmpty) ...[
        heading(c, 'API Key'),
        field(
          c,
          keyInput,
          '自动复用服务商 Key，也可在此直接填写',
          secret: true,
          onChange: (_) => setState(() {}),
        ),
        heading(c, '模型名称（Model ID）'),
        field(
          c,
          modelCtrl,
          widget.feature == ModelFeature.screenshot
              ? '例如：gemini-2.5-flash / gpt-4o / qwen-vl-max'
              : '例如：deepseek-chat / gemini-2.5-pro / gpt-4.1-mini',
          onChange: (_) => setState(() {}),
        ),
        if (keyInput.text.trim().isNotEmpty)
          line(
            c,
            '从账号目录获取并选择模型',
            modelCtrl.text.trim().isEmpty
                ? '点击在线拉取可用型号列表'
                : '当前：${modelCtrl.text.trim()}',
            tap: () => guard(c, pickModel),
          ),
        const SizedBox(height: 16),
        primary(
          saving ? '正在保存…' : '保存模型配置',
          saving ||
                  modelCtrl.text.trim().isEmpty ||
                  keyInput.text.trim().isEmpty
              ? null
              : () => guard(c, () async {
                  if (saving) return;
                  setState(() => saving = true);
                  try {
                    await writeConfig(
                      widget.feature,
                      base.text,
                      modelCtrl.text,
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
