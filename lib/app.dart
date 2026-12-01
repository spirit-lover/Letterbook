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

const demo = kIsWeb || bool.fromEnvironment('DEMO');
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

/// 在手帐和深色纸面之间跟随系统切换。
Color col(BuildContext c, CupertinoDynamicColor color) => color.resolveFrom(c);

/// 文本组件显式解析语义色，遵循设备字体大小。
Widget txt(
  BuildContext c,
  String s, {
  double size = 17,
  CupertinoDynamicColor tone = ink,
  FontWeight weight = FontWeight.normal,
  int? lines,
}) => Text(
  s,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  style: TextStyle(
    color: col(c, tone),
    fontFamily: kIsWeb ? 'Roboto' : null,
    fontSize: size,
    fontWeight: weight,
    height: 1.34,
    decoration: TextDecoration.none,
  ),
);

/// 行内轻操作保留至少 44pt 触控面积。
Widget act(
  String label,
  VoidCallback? onTap, {
  IconData? icon,
  bool loading = false,
}) => CupertinoButton(
  padding: const EdgeInsets.symmetric(horizontal: 5),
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
          child: Icon(icon, size: 19),
        ),
      Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
    ],
  ),
);

/// 全宽按钮用于提交当前页面的主要动作。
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

/// 打开原图并支持缩放和平移，长截图也能逐段阅读。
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

/// 缩略图按发送顺序和小尺寸解码，预览使用所选原图。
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

/// 分组标题既适用于静态分组，也支持点击查看完整分类。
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

/// 带说明的行可以点入证据，也支持无操作的静态说明。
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
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
      children: content,
    ),
  ),
);

/// 用户明确取消时不做任何写入。
Future<bool> confirm(
  BuildContext c,
  String title,
  String detail, {
  String yes = '确定',
}) async =>
    await showCupertinoDialog<bool>(
      context: c,
      builder: (x) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(x, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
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

/// 不回显供应商响应或密钥，保留当前输入供重试。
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

/// 询问称呼，仅在用户确认后返回。
Future<String?> askText(
  BuildContext c,
  String title, {

  String hint = '',
}) async {
  var text = '';
  return showCupertinoDialog<String>(
    context: c,
    builder: (x) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          placeholder: hint,
          controller: null,
          autofocus: true,
          onChanged: (v) => text = v,
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(x),
          child: const Text('取消'),
        ),
        CupertinoDialogAction(
          onPressed: () {
            if (text.trim().isNotEmpty) Navigator.pop(x, text.trim());
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

/// 从少量选项中选一个，取消返回 null。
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

/// 页内读取变更后的数据库索引。
class Shelf extends InheritedNotifier<Journal> {
  const Shelf({super.key, required Journal journal, required super.child})
    : super(notifier: journal);

  /// 订阅当前事务后的变化。
  static Journal of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<Shelf>()!.notifier!;
}

/// iOS 主应用和演示共用所有页面。
class LetterApp extends StatelessWidget {
  const LetterApp(this.journal, {super.key});
  final Journal journal;

  /// 系统主题和导航栏继承同一组纸色。
  @override
  Widget build(BuildContext c) => Shelf(
    journal: journal,
    child: CupertinoApp(
      title: '记得',
      navigatorObservers: [_replyRoutes],
      debugShowCheckedModeBanner: false,
      theme: const CupertinoThemeData(
        primaryColor: rust,
        scaffoldBackgroundColor: paper,
        barBackgroundColor: paper,
      ),
      home: const Home(),
    ),
  );
}

/// 演示只写入内存，真机首次打开保持空白。
Future<void> seedDemo(Journal j) async {
  await j.addPerson('小禾');
  final p = j.current;
  final seeds = [
    [her, '微信', '我生日是 8 月 16 日。', '生日与日期', '生日', '8 月 16 日'],
    [her, '微信', '点桂花乌龙就好，我习惯喝三分糖。', '喜好与忌口', '喝奶茶', '桂花乌龙，习惯三分糖'],
    [her, '微信', '火锅我能吃辣，就是不喜欢香菜。', '喜好与忌口', '吃火锅', '能吃辣，不喜欢香菜'],
    [me, '微信', '周五我来订餐厅，订好告诉你。', '约定与承诺', '周五晚餐', '我来订餐厅'],
    [her, '抖音', '等天气凉一点，我们也去这里露营吧。', '想做的事', '露营', '天凉了想一起去山里露营'],
  ];
  final share = manualMessage(
    '抖音',
    her,
    '这个营地有小溪。',
    title: '溪边的周末露营地',
    url: '',
    time: '2026-10-18T06:10:00Z',
  );
  await j.importMessages(p, [share]);
  for (var i = 0; i < seeds.length; i++) {
    final v = seeds[i];
    final m = manualMessage(
      v[1],
      v[0],
      v[2],
      time: '2026-10-18T06:${20 + i}:00Z',
    );
    if (i == 4) m['reply'] = share['id'];
    await j.importMessages(p, [m]);
    await j.archive(
      p,
      [m],
      [
        {
          'source': m['id'],
          'quote': v[2],
          'topic': v[3],
          'slot': v[4],
          'summary': v[5],
          'subject': 'speaker',
          'clear': true,
        },
      ],
    );
  }
}
