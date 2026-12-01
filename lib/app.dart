import 'dart:async';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'domain.dart';
import 'journal.dart';
import 'memory_rules.dart';
import 'organize_task.dart';
import 'services.dart';

part 'chat_history.dart';
part 'pages_library.dart';
part 'pages_capture.dart';
part 'pages_assistant.dart';

/// 仅在 `--dart-define=DEMO=true` 时进入纯演示模式，解开本地网页端真实功能。
const demo = bool.fromEnvironment('DEMO');

const paper = CupertinoDynamicColor.withBrightness(
  color: Color(0xfffaf7f0),
  darkColor: Color(0xff211f1c),
);
const panel = CupertinoDynamicColor.withBrightness(
  color: Color(0xfffffdf8),
  darkColor: Color(0xff2c2925),
);
const ink = CupertinoDynamicColor.withBrightness(
  color: Color(0xff272821),
  darkColor: Color(0xfff3eee2),
);
const muted = CupertinoDynamicColor.withBrightness(
  color: Color(0xff666459),
  darkColor: Color(0xffc3bdb0),
);
const rust = CupertinoDynamicColor.withBrightness(
  color: Color(0xff914b36),
  darkColor: Color(0xffe8a48d),
);
const rule = CupertinoDynamicColor.withBrightness(
  color: Color(0xffdcd6c8),
  darkColor: Color(0xff48433a),
);

/// 在浅色纸面和深色夜读之间跟随系统切换。
Color col(BuildContext c, CupertinoDynamicColor color) => color.resolveFrom(c);

/// 文本组件显式解析语义色，遵循设备字体大小。
Widget txt(
  BuildContext c,
  String s, {
  double size = 17,
  CupertinoDynamicColor tone = ink,
  FontWeight weight = FontWeight.normal,
  int? lines,
  bool strikethrough = false,
}) => Text(
  s,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  style: TextStyle(
    color: col(c, tone),
    fontFamily: kIsWeb ? 'Roboto' : null,
    fontSize: size,
    fontWeight: weight,
    height: 1.38,
    decoration: strikethrough
        ? TextDecoration.lineThrough
        : TextDecoration.none,
  ),
);

/// 行内轻操作保留至少 44pt 触控面积。
Widget act(
  String label,
  VoidCallback? onTap, {
  IconData? icon,
  bool loading = false,
  bool destructive = false,
}) => CupertinoButton(
  padding: const EdgeInsets.symmetric(horizontal: 6),
  onPressed: loading ? null : onTap,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (loading)
        const Padding(
          padding: EdgeInsets.only(right: 7),
          child: CupertinoActivityIndicator(radius: 8),
        )
      else if (icon != null)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Icon(
            icon,
            size: 18,
            color: destructive ? CupertinoColors.systemRed : null,
          ),
        ),
      Flexible(
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: destructive
              ? const TextStyle(color: CupertinoColors.systemRed)
              : null,
        ),
      ),
    ],
  ),
);

/// 全宽主按钮用于提交当前页面的核心动作。
Widget primary(String label, VoidCallback? fn, {bool loading = false}) =>
    SizedBox(
      width: double.infinity,
      child: CupertinoButton.filled(
        onPressed: loading ? null : fn,
        child: loading
            ? Semantics(
                liveRegion: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CupertinoActivityIndicator(radius: 9),
                    const SizedBox(width: 8),
                    Flexible(child: Text(label, textAlign: TextAlign.center)),
                  ],
                ),
              )
            : Text(label, textAlign: TextAlign.center),
      ),
    );

/// 纸面卡片容器，维持统一的圆角与细边线质感。
Widget paperCard(
  BuildContext c,
  Widget child, {
  EdgeInsetsGeometry padding = const EdgeInsets.all(14),
  EdgeInsetsGeometry margin = const EdgeInsets.only(top: 6),
  bool accentBorder = false,
}) => Container(
  margin: margin,
  padding: padding,
  decoration: BoxDecoration(
    color: col(c, panel),
    borderRadius: BorderRadius.circular(11),
    border: Border.all(
      color: col(c, accentBorder ? rust : rule),
      width: accentBorder ? 1.2 : 1,
    ),
  ),
  child: child,
);

/// 活文档顶部的核心守护引言块（如“你要带她走出自我怀疑泥潭…”）。
Widget docMottoBanner(BuildContext c, String motto, VoidCallback onEdit) {
  final empty = motto.trim().isEmpty;
  return Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: CupertinoButton(
      padding: EdgeInsets.zero,
      onPressed: onEdit,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: col(c, panel),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: col(c, rule), width: 0.8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9.5),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: col(c, rust)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                    child: Row(
                      children: [
                        Expanded(
                          child: txt(
                            c,
                            empty ? '＋ 写一句给自己的核心相处提醒或守护目标…' : motto,
                            size: empty ? 14 : 16,
                            tone: empty ? muted : ink,
                            weight: empty ? FontWeight.normal : FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          CupertinoIcons.pencil,
                          size: 16,
                          color: col(c, muted),
                        ),
                      ],
                    ),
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

/// 活文档章节标题（仿 Markdown 二级标题，右侧附轻量新增入口）。
Widget docSectionHeader(
  BuildContext c,
  String title, {
  VoidCallback? onAdd,
  String? badge,
}) => Padding(
  padding: const EdgeInsets.only(top: 20, bottom: 6),
  child: Row(
    children: [
      Expanded(
        child: Row(
          children: [
            Flexible(child: txt(c, title, size: 20, weight: FontWeight.w700)),
            if (badge != null) ...[
              const SizedBox(width: 8),
              txt(c, badge, size: 13, tone: muted),
            ],
          ],
        ),
      ),
      if (onAdd != null)
        CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          minimumSize: const Size(32, 32),
          onPressed: onAdd,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.add, size: 15, color: col(c, rust)),
              const SizedBox(width: 2),
              txt(c, '添加', size: 14, tone: rust),
            ],
          ),
        ),
    ],
  ),
);

/// 还原《女朋友.md》双栏表格效果的纸面网格组件，不截断多行内容，雷点板块带暖红警示边。
Widget docTable(
  BuildContext c,
  List<({String slot, String summary, VoidCallback onTap})> items, {
  bool danger = false,
}) => Container(
  decoration: BoxDecoration(
    color: col(c, panel),
    borderRadius: BorderRadius.circular(10),
    border: Border.all(
      color: col(c, danger ? rust : rule),
      width: danger ? 1.2 : 1,
    ),
  ),
  child: ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (danger) Container(width: 3.5, color: col(c, rust)),
          Expanded(
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++)
                  Container(
                    decoration: BoxDecoration(
                      border: i == items.length - 1
                          ? null
                          : Border(
                              bottom: BorderSide(color: col(c, rule), width: 0.7),
                            ),
                    ),
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: items[i].onTap,
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              width: 96,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  right: BorderSide(
                                    color: col(c, rule),
                                    width: 0.7,
                                  ),
                                ),
                              ),
                              alignment: Alignment.topLeft,
                              child: txt(
                                c,
                                items[i].slot,
                                size: 15,
                                tone: danger ? rust : muted,
                                weight: FontWeight.w600,
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: txt(c, items[i].summary, size: 16),
                                ),
                              ),
                            ),
                          ],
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
  ),
);

/// 还原《女朋友.md》`- [ ]` / `- [x]` 任务清单的可勾选行（左点打勾，右点查看详情或编辑）。
Widget docChecklistRow(
  BuildContext c, {
  required String summary,
  required bool done,
  required VoidCallback onToggle,
  required VoidCallback onTap,
  bool showBorder = true,
}) => Container(
  decoration: BoxDecoration(
    border: showBorder
        ? Border(bottom: BorderSide(color: col(c, rule), width: 0.6))
        : null,
  ),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      CupertinoButton(
        padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
        onPressed: onToggle,
        child: Icon(
          done
              ? CupertinoIcons.checkmark_square_fill
              : CupertinoIcons.square,
          size: 21,
          color: col(c, done ? rust : muted),
        ),
      ),
      Expanded(
        child: CupertinoButton(
          padding: const EdgeInsets.fromLTRB(2, 10, 12, 10),
          alignment: Alignment.centerLeft,
          onPressed: onTap,
          child: txt(
            c,
            summary,
            size: 16,
            tone: done ? muted : ink,
            strikethrough: done,
          ),
        ),
      ),
    ],
  ),
);

/// 打开原图并支持双指缩放和平移，长截图也能逐段阅读。
Future<void> previewImage(BuildContext c, ImageProvider image, String title) =>
    push<void>(
      c,
      CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(middle: Text(title)),
        child: SafeArea(
          child: SizedBox.expand(
            child: InteractiveViewer(
              maxScale: 8,
              child: Image(
                image: image,
                fit: BoxFit.contain,
                semanticLabel: title,
                errorBuilder: (c, _, _) => Center(child: txt(c, '图片加载失败')),
              ),
            ),
          ),
        ),
      ),
    );

/// 缩略图按发送顺序和小尺寸解码，点击预览原图。
Widget screenshotStrip(
  BuildContext c,
  List<Uint8List> images,
  ValueChanged<int>? remove,
) => SizedBox(
  height: 126,
  child: ListView.separated(
    scrollDirection: Axis.horizontal,
    itemCount: images.length,
    separatorBuilder: (_, _) => const SizedBox(width: 8),
    itemBuilder: (c, i) => Column(
      children: [
        CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () =>
              previewImage(c, MemoryImage(images[i]), '第 ${i + 1} 张截图'),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.memory(
              images[i],
              width: 85,
              height: 78,
              cacheWidth: 170,
              fit: BoxFit.cover,
              semanticLabel: '预览第 ${i + 1} 张截图',
              errorBuilder: (_, _, _) => const SizedBox(
                width: 85,
                height: 78,
                child: Icon(CupertinoIcons.photo),
              ),
            ),
          ),
        ),
        act('移除第 ${i + 1} 张', remove == null ? null : () => remove(i)),
      ],
    ),
  ),
);

/// 让搜索、表单、输入草稿保持一致的纸面质感。
Widget field(
  BuildContext c,
  TextEditingController ctrl,
  String hint, {
  int lines = 1,
  bool secret = false,
  ValueChanged<String>? onChange,
}) => CupertinoTextField(
  controller: ctrl,
  placeholder: hint,
  minLines: lines,
  maxLines: lines == 1 ? 1 : null,
  obscureText: secret,
  autocorrect: !secret,
  enableSuggestions: !secret,
  onChanged: onChange,
  padding: const EdgeInsets.all(13),
  style: TextStyle(fontSize: 17, color: col(c, ink)),
  decoration: BoxDecoration(
    color: col(c, panel),
    borderRadius: BorderRadius.circular(10),
    border: Border.all(color: col(c, rule)),
  ),
);

/// 分组标题既适用于静态分组，也支持右侧轻动作。
Widget heading(
  BuildContext c,
  String label, {
  VoidCallback? onTap,
  String? trailing,
}) {
  final row = Row(
    children: [
      Expanded(child: txt(c, label, size: 19, weight: FontWeight.w600)),
      if (onTap != null) txt(c, trailing ?? '查看全部', size: 14, tone: rust),
    ],
  );
  return Padding(
    padding: const EdgeInsets.only(top: 17, bottom: 3),
    child: onTap == null
        ? row
        : CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: onTap,
            child: row,
          ),
  );
}

/// 带说明的标准列表行。
Widget line(
  BuildContext c,
  String title,
  String subtitle, {
  VoidCallback? tap,
  Widget? leading,
  Widget? end,
}) => Container(
  decoration: BoxDecoration(
    border: Border(bottom: BorderSide(color: col(c, rule), width: .6)),
  ),
  child: CupertinoButton(
    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 2),
    onPressed: tap ?? () {},
    child: Row(
      children: [
        if (leading != null)
          Padding(padding: const EdgeInsets.only(right: 12), child: leading),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              txt(c, title, weight: FontWeight.w500),
              if (subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: txt(c, subtitle, size: 13, tone: muted),
                ),
            ],
          ),
        ),
        if (end != null)
          end
        else if (tap != null)
          Icon(CupertinoIcons.chevron_right, size: 14, color: col(c, muted)),
      ],
    ),
  ),
);

/// 新页面使用 iOS 导航手势并保留上页状态。
Future<T?> push<T>(BuildContext c, Widget page) =>
    Navigator.of(c).push<T>(CupertinoPageRoute(builder: (_) => page));

/// 表单和明细页的统一导航与键盘避让。
Widget sheet(
  BuildContext c,
  String title,
  List<Widget> content, {
  Widget? action,
}) => CupertinoPageScaffold(
  backgroundColor: col(c, paper),
  navigationBar: CupertinoNavigationBar(
    middle: Text(title),
    trailing: action,
    backgroundColor: col(c, paper),
  ),
  child: SafeArea(
    child: ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
      children: content,
    ),
  ),
);

/// 二次确认弹窗，用户取消时不做任何写入或删除。
Future<bool> confirm(
  BuildContext c,
  String title,
  String detail, {
  String yes = '确定',
  bool destructive = false,
}) async =>
    await showCupertinoDialog<bool>(
      context: c,
      builder: (x) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(detail),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(x, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: !destructive,
            isDestructiveAction: destructive,
            onPressed: () => Navigator.pop(x, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// 统一显示失败或成功的明确反馈。
Future<void> notice(BuildContext c, String title, [String body = '']) =>
    showCupertinoDialog<void>(
      context: c,
      builder: (x) => CupertinoAlertDialog(
        title: Text(title),
        content: body.isEmpty ? null : Text(body),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(x),
            child: const Text('好'),
          ),
        ],
      ),
    );

/// 捕获业务或平台异常并展示友好中文提示，保留当前页面草稿。
Future<void> guard(BuildContext c, Future<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    if (c.mounted) {
      await notice(
        c,
        '操作未完成',
        e is FormatException
            ? e.message
            : e is PlatformException
            ? (e.message ?? '设备操作失败')
            : '操作失败，请检查数据或网络后重试。',
      );
    }
  }
}

/// 询问单行文本输入（支持带初始默认值），仅在确认后返回。
Future<String?> askText(
  BuildContext c,
  String title, {
  String hint = '',
  String initial = '',
  bool allowEmpty = false,
}) async {
  final ctrl = TextEditingController(text: initial);
  return showCupertinoDialog<String>(
    context: c,
    builder: (x) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          placeholder: hint,
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(x),
          child: const Text('取消'),
        ),
        CupertinoDialogAction(
          onPressed: () {
            final v = ctrl.text.trim();
            if (allowEmpty || v.isNotEmpty) Navigator.pop(x, v);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

/// 从动作菜单选项中选一个，取消返回 null。
Future<String?> choose(
  BuildContext c,
  String title,
  Map<String, String> options,
) => showCupertinoModalPopup<String>(
  context: c,
  builder: (x) => CupertinoActionSheet(
    title: Text(title),
    actions: [
      for (final e in options.entries)
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(x, e.key),
          child: Text(e.value),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(x),
      child: const Text('取消'),
    ),
  ),
);

/// 页内订阅变更后的数据库索引。
class Shelf extends InheritedNotifier<Journal> {
  const Shelf({super.key, required Journal journal, required super.child})
    : super(notifier: journal);

  /// 获取当前 Journal 实例。
  static Journal of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<Shelf>()!.notifier!;
}

/// 根应用容器。
class LetterApp extends StatelessWidget {
  const LetterApp(this.journal, {super.key});
  final Journal journal;

  /// 系统主题和导航栏继承同一组温润纸色。
  @override
  Widget build(BuildContext c) => Shelf(
    journal: journal,
    child: const CupertinoApp(
      title: '记得',
      debugShowCheckedModeBanner: false,
      theme: CupertinoThemeData(
        primaryColor: rust,
        scaffoldBackgroundColor: paper,
        barBackgroundColor: paper,
      ),
      home: Home(),
    ),
  );
}

/// 演示模式种子数据（展示对齐《女朋友.md》的完整活文档板块与聊天溯源）。
Future<void> seedDemo(Journal j) async {
  await j.addPerson(
    '小禾',
    motto: '多给她笃定的安全感，有情绪先抱抱安抚再谈事情。',
  );
  final p = j.current;
  final share = manualMessage(
    '抖音',
    her,
    '这个营地有小溪。',
    title: '溪边的周末露营地',
    url: '',
    time: '2026-10-18T06:10:00Z',
  );
  final seeds = <(String, String, String, ProfileSection, String, String)>[
    (her, '微信', '我生日是 8 月 16 日，狮子座。', ProfileSection.profile, '生日与星座', '8 月 16 日，狮子座'),
    (her, '微信', '点桂花乌龙就好，我习惯喝三分糖。', ProfileSection.likes, '奶茶', '桂花乌龙，习惯三分糖'),
    (her, '微信', '火锅我喜欢吃辣，就是受不了香菜。', ProfileSection.dislikes, '食物', '香菜'),
    (her, '微信', '不管什么事都别瞒着我，我最讨厌被敷衍欺骗。', ProfileSection.taboos, '欺骗敷衍', '无论小事大事都坦诚沟通，绝不隐瞒欺骗'),
    (me, '微信', '周五我来订餐厅，以后发消息句末不加老气表情了。', ProfileSection.todos, '沟通习惯', '发文字末尾少加老气 emoji 表情'),
    (me, '微信', '答应周五提前订好餐厅。', ProfileSection.todos, '约定', '我来订餐厅'),
    (her, '抖音', '等天气凉一点，我们也去这里露营吧。', ProfileSection.wishes, '露营', '天凉了想一起去山里露营'),
  ];
  await j.importMessages(p, [share]);
  for (var i = 0; i < seeds.length; i++) {
    final v = seeds[i];
    final m = manualMessage(
      v.$2,
      v.$1,
      v.$3,
      time: '2026-10-18T06:${20 + i}:00Z',
    );
    if (i == seeds.length - 1) m['reply'] = share['id'];
    await j.importMessages(p, [m]);
    await j.archive(
      p,
      [m],
      [
        {
          'source': m['id'],
          'quote': v.$3,
          'section': v.$4.name,
          'slot': v.$5,
          'summary': v.$6,
          'subject': 'speaker',
          'clear': true,
        },
      ],
    );
  }
  await j.upsertMemory(
    p,
    section: ProfileSection.guide,
    slot: '哄她流程',
    summary: '先承认错误并接住委屈 → 回顾原因保证不再犯 → 准备小惊喜或一束花，等情绪平复后再复盘。',
  );
}
