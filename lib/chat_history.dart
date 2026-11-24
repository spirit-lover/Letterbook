part of 'app.dart';

typedef _ChatKey = (String platform, String chat);

/// 区分不同平台上名称或标识相同的会话。
_ChatKey _chatKey(Doc message) =>
    (str(message['platform']), str(message['chat']));

/// 分享只有标题时仍有可阅读的消息正文。
String _chatText(Doc message) {
  final body = str(message['text']), title = str(message['title']);
  return body.isNotEmpty ? body : (title.isNotEmpty ? title : '分享内容');
}

const _chatSurface = CupertinoDynamicColor.withBrightness(
  color: Color(0xfff1eee5),
  darkColor: Color(0xff282621),
);
const _ownBubble = CupertinoDynamicColor.withBrightness(
  color: Color(0xffe3ead9),
  darkColor: Color(0xff353f30),
);

/// 以消息为锚点向两侧懒加载，可直接打开长会话的任意位置。
class _ChatHistory extends StatefulWidget {
  const _ChatHistory({
    required this.messages,
    required this.itemBuilder,
    this.startAt = -1,
    super.key,
  });

  final List<Doc> messages;
  final Widget Function(BuildContext, Doc) itemBuilder;
  final int startAt;

  /// 一次定位对应一套滚动状态，普通勾选保持当前位置。
  @override
  State<_ChatHistory> createState() => _ChatHistoryState();
}

class _ChatHistoryState extends State<_ChatHistory> {
  final _center = GlobalKey();
  final _scroll = ScrollController(keepScrollOffset: false);

  /// 释放列表与滚动条共用的控制器。
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 在当天第一条消息上方显示日期，贴着锚点的列表也沿用这一顺序。
  Widget _messageAt(BuildContext c, int index) {
    final list = widget.messages, message = list[index];
    final date = dateLabel(message['time']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          if (index == 0 || date != dateLabel(list[index - 1]['time']))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: txt(c, date, size: 13, tone: muted),
            ),
          widget.itemBuilder(c, message),
        ],
      ),
    );
  }

  /// 锚点之前的 sliver 从最近的一条向上布局，之后按时间正序布局。
  @override
  Widget build(BuildContext c) {
    final count = widget.messages.length;
    final startAt = widget.startAt;
    final pivot = startAt >= 0 ? startAt : (count > 4 ? count : 0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: col(c, _chatSurface),
        border: Border.all(color: col(c, rule)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: CupertinoScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            scrollBehavior: ScrollConfiguration.of(
              c,
            ).copyWith(scrollbars: false),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            center: _center,
            anchor: pivot == 0 ? 0 : (startAt >= 0 ? .34 : 1),
            semanticChildCount: count,
            slivers: [
              if (pivot > 0)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (c, i) => _messageAt(c, pivot - i - 1),
                    childCount: pivot,
                    semanticIndexCallback: (_, i) => pivot - i - 1,
                  ),
                ),
              SliverList(
                key: _center,
                delegate: SliverChildBuilderDelegate(
                  (c, i) => _messageAt(c, pivot + i),
                  childCount: count - pivot,
                  semanticIndexOffset: pivot,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 同一气泡可用于阅读、标记当前原话或勾选回复参考。
Widget _chatBubble(
  BuildContext c,
  String name,
  Doc message, {
  bool current = false,
  bool? checked,
  bool showOrigin = false,
  VoidCallback? onTap,
  Widget? attachment,
}) {
  final own = message['speaker'] == me;
  final side = own ? Alignment.centerRight : Alignment.centerLeft;
  final time = DateTime.tryParse(str(message['time']))?.toLocal();
  final body = Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
    decoration: BoxDecoration(
      color: col(c, own ? _ownBubble : panel),
      border: Border.all(
        color: col(c, current || checked == true ? rust : rule),
      ),
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(own ? 14 : 4),
        topRight: Radius.circular(own ? 4 : 14),
        bottomLeft: const Radius.circular(14),
        bottomRight: const Radius.circular(14),
      ),
    ),
    child: txt(c, _chatText(message), size: 16),
  );
  final bubble = Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 5),
        child: Wrap(
          alignment: own ? WrapAlignment.end : WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [
            txt(
              c,
              own ? me : (name.isEmpty ? '对方' : name),
              size: 13,
              tone: muted,
              weight: FontWeight.w600,
            ),
            if (showOrigin)
              txt(
                c,
                '${message['platform']} · ${dateLabel(message['time'])}',
                size: 13,
                tone: muted,
              ),
            if (time != null)
              txt(
                c,
                '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                size: 13,
                tone: muted,
              ),
            if (current)
              txt(c, '当前消息', size: 13, tone: rust, weight: FontWeight.w600),
            if (checked != null)
              Icon(
                checked
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.circle,
                size: 16,
                color: col(c, checked ? rust : muted),
              ),
          ],
        ),
      ),
      body,
    ],
  );
  final tapTarget = onTap == null
      ? bubble
      : Semantics(
          selected: checked ?? current,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: onTap,
            child: bubble,
          ),
        );
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: LayoutBuilder(
      builder: (c, bounds) => Align(
        alignment: side,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bounds.maxWidth * .86),
          child: attachment == null
              ? tapTarget
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: own
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [tapTarget, attachment],
                ),
        ),
      ),
    ),
  );
}
