import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/journal.dart';

/// 通过用户能点到的入口验证四条主路径。
void main() {
  testWidgets('新建手帐后可记下原话并离线分类', (t) async {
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
    await t.enterText(find.byType(CupertinoTextField).first, '我喜欢三分糖');
    await t.ensureVisible(find.text('只保存原话'));
    await t.tap(find.text('只保存原话'));
    await t.pumpAndSettle();
    await t.tap(find.text('喜好与忌口'));
    await t.pumpAndSettle();
    final btn = find.text('保存到阿禾的手帐');
    await t.ensureVisible(btn);
    await t.tap(btn);
    await t.pumpAndSettle();
    expect(find.text('我喜欢三分糖'), findsOneWidget);
    expect(j.rows(j.current, 'message').length, 1);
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
