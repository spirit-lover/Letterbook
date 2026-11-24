import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';

/// 通过用户能点到的入口验证四条主路径。
void main() {
  testWidgets('新建手帐后从截图开始录入', (t) async {
    final j = await Journal.open(memory: true);
    await t.pumpWidget(LetterApp(j));
    await t.tap(find.text('新建人物档案'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoTextField), '阿禾');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.text('阿禾'), findsOneWidget);
    await t.tap(find.text('记一条'));
    await t.pumpAndSettle();
    expect(find.text('选择聊天截图'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.textContaining('保存到阿禾'), findsNothing);
    expect(j.rows(j.current, 'message'), isEmpty);
  });
  testWidgets('手帐分类、身份切换和原视频关联可达', (t) async {
    final j = await Journal.open(memory: true);
    await seedDemo(j);
    await t.pumpWidget(LetterApp(j));
    await t.pumpAndSettle();
    expect(find.text('能吃辣，不喜欢香菜'), findsOneWidget);
    await t.tap(find.text('我说过'));
    await t.pumpAndSettle();
    expect(find.text('我来订餐厅'), findsOneWidget);
    await t.tap(find.text('她说过'));
    await t.pumpAndSettle();
    final camp = find.text('天凉了想一起去山里露营');
    await t.scrollUntilVisible(
      camp,
      175,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(camp);
    await t.pumpAndSettle();
    await t.tap(find.text('等天气凉一点，我们也去这里露营吧。'));
    await t.pumpAndSettle();
    expect(find.text('关联的分享与留言'), findsOneWidget);
    await t.tap(find.text('这个营地有小溪。').first);
    await t.pumpAndSettle();
    expect(find.text('溪边的周末露营地'), findsOneWidget);
  });
  testWidgets('聊天上下文左右分列，按时间显示并可切换当前消息', (t) async {
    await t.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final j = await Journal.open(memory: true);
    await j.addPerson('阿禾');
    final who = j.current;
    final before = manualMessage(
      '微信',
      her,
      '明天要去看展吗？',
      time: '2025-01-01T13:15:00',
    );
    final current = manualMessage(
      '微信',
      me,
      '好呀，下午见。',
      time: '2025-01-02T14:30:00',
    );
    final after = manualMessage(
      '微信',
      her,
      '我来买票。',
      time: '2025-01-02T15:00:00',
    );
    await j.importMessages(who, [
      after,
      current,
      before,
      {
        ...before,
        'id': 'another-chat',
        'chat': 'another-chat',
        'text': '另一段会话',
      },
      manualMessage('抖音', her, '另一平台消息', time: '2025-01-02T15:00:00'),
    ]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: QuotePage(who, current['id'])),
      ),
    );
    await t.pumpAndSettle();
    final left = t.getCenter(find.text(before['text']));
    final right = t.getCenter(find.text(current['text']));
    expect(left.dx, lessThan(375 / 2));
    expect(right.dx, greaterThan(375 / 2));
    expect(left.dy, lessThan(right.dy));
    expect(right.dy, lessThan(t.getCenter(find.text(after['text'])).dy));
    expect(find.text('2025.01.02'), findsOneWidget);
    expect(find.text('另一段会话'), findsNothing);
    expect(find.text('另一平台消息'), findsNothing);
    expect(t.getCenter(find.text('当前消息')).dx, greaterThan(375 / 2));

    await t.tap(find.text(after['text']));
    await t.pumpAndSettle();
    expect(t.getCenter(find.text('当前消息')).dx, lessThan(375 / 2));
    expect(t.takeException(), isNull);
  });

  testWidgets('深色横屏放大文字时，打开详情能定位到长前文后的当前消息', (t) async {
    await t.binding.setSurfaceSize(const Size(812, 375));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final j = await Journal.open(memory: true);
    await j.addPerson('阿禾');
    final who = j.current;
    final current = manualMessage(
      '微信',
      me,
      '收到，等你消息。',
      time: '2025-01-02T14:31:00',
    );
    await j.importMessages(who, [
      manualMessage('微信', her, '这是需要保留的前文。' * 80, time: '2025-01-02T14:30:00'),
      current,
    ]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(
          theme: const CupertinoThemeData(brightness: Brightness.dark),
          home: QuotePage(who, current['id']),
        ),
      ),
    );
    await t.pumpAndSettle();
    final anchor = t.getCenter(find.text('当前消息'));
    expect(anchor.dy, inInclusiveRange(44, 350));
    expect(t.getCenter(find.text(current['text'])).dy, lessThan(375));
    expect(t.takeException(), isNull);
  });

  testWidgets('换人设保留消息，草稿不会写进聊天', (t) async {
    final j = await Journal.open(memory: true);
    await seedDemo(j);
    final n = j.rows(j.current, 'message').length;
    await t.pumpWidget(LetterApp(j));
    await t.tap(find.text('回复'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoTextField), '今天开了好久的会');
    await t.pumpAndSettle();
    await t.tap(find.text('自然直接'));
    await t.pumpAndSettle();
    await t.tap(find.text('轻松幽默'));
    await t.pumpAndSettle();
    expect(j.get(j.current, 'draft', 'reply')?['persona'], 'playful');
    expect(find.text('今天开了好久的会'), findsOneWidget);
    if (demo) {
      final gen = find.text('查看演示回复');
      await t.ensureVisible(gen);
      await t.tap(gen);
      await t.pumpAndSettle();
      expect(j.get(j.current, 'draft', 'reply')?['options'], hasLength(3));
    }
    expect(j.rows(j.current, 'message'), hasLength(n));
  });
}
