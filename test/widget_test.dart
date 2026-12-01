import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';

/// 通过用户能点到的入口验证四条主路径。
void main() {
  testWidgets('点分享封面预览原图，返回后点文字仍进入聊天历史', (t) async {
    const url = 'https://fixture.invalid/cover.jpg';
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final message = manualMessage('抖音', her, '去露营吧', title: '营地')
      ..['cover'] = url;
    await j.importMessages(j.current, [message]);
    // 预置图片缓存，验证生产用的 HTTPS 封面入口而无需访问远端。
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(2, 2);
    picture.dispose();
    const provider = NetworkImage(url);
    PaintingBinding.instance.imageCache.putIfAbsent(
      provider,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
    );
    addTearDown(provider.evict);
    await t.pumpWidget(LetterApp(j));
    await t.tap(find.text('原话'));
    await t.pumpAndSettle();
    await t.tap(find.byType(Image));
    await t.pumpAndSettle();
    expect(find.text('分享封面'), findsOneWidget);
    expect(t.widget<Image>(find.byType(Image)).image, provider);
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('去露营吧'));
    await t.pumpAndSettle();
    expect(find.byType(QuotePage), findsOneWidget);
  });

  testWidgets('整理列表使用同一控制器显示右侧常驻滚动条', (t) async {
    final j = await Journal.open(memory: true);
    await j.addPerson('阿禾');
    final who = j.current;
    await j.importMessages(who, [
      for (var i = 0; i < 40; i++) manualMessage('微信', her, '原话 $i'),
    ]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: OrganizePage(who)),
      ),
    );
    final bar = find.byType(CupertinoScrollbar);
    final list = find.byType(ListView);
    expect(bar, findsOneWidget);
    final scrollbar = t.widget<CupertinoScrollbar>(bar);
    final controller = t.widget<ListView>(list).controller!;
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.controller, same(controller));
    await t.drag(list, const Offset(0, -250));
    await t.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(t.takeException(), isNull);
  });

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
    final conversation = t.state(find.byType(QuotePage));
    expect(find.text('关联的分享与留言'), findsOneWidget);
    await t.tap(find.text('关联的分享与留言'));
    await t.pumpAndSettle();
    await t.tap(find.text('这个营地有小溪。').last);
    await t.pumpAndSettle();
    expect(t.state(find.byType(QuotePage)), same(conversation));
    expect(find.text('溪边的周末露营地'), findsOneWidget);
  });
  testWidgets('聊天历史从当前原话向两侧滚动，选中气泡保持在同一页', (t) async {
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
      for (var i = 0; i < 45; i++)
        manualMessage(
          '微信',
          her,
          '旧记录 $i',
          time: DateTime(2025, 1, 1, 10, i).toIso8601String(),
        ),
      after,
      current,
      before,
      for (var i = 0; i < 45; i++)
        manualMessage(
          '微信',
          me,
          '新记录 $i',
          time: DateTime(2025, 1, 2, 17, i).toIso8601String(),
        ),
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

    final conversation = t.state(find.byType(QuotePage));
    final scroll = find.byType(Scrollable);
    final position = t.state<ScrollableState>(scroll).position;
    final initial = position.pixels;
    await t.tap(find.text(after['text']));
    await t.pumpAndSettle();
    expect(t.state(find.byType(QuotePage)), same(conversation));
    expect(position.pixels, initial);
    expect(t.getCenter(find.text('当前消息')).dx, lessThan(375 / 2));
    await t.scrollUntilVisible(find.text('旧记录 0'), -400, scrollable: scroll);
    await t.pumpAndSettle();
    expect(find.text('旧记录 0').hitTestable(), findsOneWidget);
    await t.tap(find.text('定位当前'));
    await t.pumpAndSettle();
    expect(find.text(after['text']).hitTestable(), findsOneWidget);
    await t.scrollUntilVisible(find.text('新记录 44'), 400, scrollable: scroll);
    await t.pumpAndSettle();
    expect(find.text('新记录 44').hitTestable(), findsOneWidget);
    expect(find.text('另一平台消息'), findsNothing);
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

  testWidgets('回复参考以会话气泡勾选，切会话和搜索保留已选原话', (t) async {
    await t.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final j = await Journal.open(memory: true);
    await j.addPerson('阿禾');
    final who = j.current;
    final left = manualMessage(
      '微信',
      her,
      '一起去书店？',
      time: '2025-01-01T12:00:00',
    );
    final right = manualMessage(
      '微信',
      me,
      '我下午有空。',
      time: '2025-01-01T12:05:00',
    );
    final other = manualMessage(
      '抖音',
      her,
      '这段剪辑不错。',
      time: '2025-01-02T12:00:00',
    );
    final imported = {
      ...left,
      'id': 'imported-only',
      'chat': 'imported',
      'text': '另有一条取书信息',
    };
    await j.importMessages(who, [left, right, other, imported]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(
          home: ReplyPage(who, source: right, standalone: true),
        ),
      ),
    );
    await t.ensureVisible(find.text('选择'));
    await t.tap(find.text('选择'));
    await t.pumpAndSettle();
    expect(t.getCenter(find.text(left['text'])).dx, lessThan(375 / 2));
    expect(t.getCenter(find.text(right['text'])).dx, greaterThan(375 / 2));
    expect(find.text(other['text']), findsNothing);
    await t.tap(find.byIcon(CupertinoIcons.circle).first);
    await t.pumpAndSettle();
    await t.tap(find.text('微信 · 本地手记'));
    await t.pumpAndSettle();
    await t.tap(find.text('抖音 · 本地手记'));
    await t.pumpAndSettle();
    await t.tap(find.text(other['text']));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoSearchTextField), '取书');
    await t.pumpAndSettle();
    await t.tap(find.text(imported['text']));
    await t.pumpAndSettle();
    expect(find.text('已选 3 条'), findsOneWidget);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(j.get(who, 'draft', 'reply')?['context'], [
      left['id'],
      other['id'],
      imported['id'],
    ]);
  });

  testWidgets('回复页默认不聚焦，离开后清空输入框与候选，换人设保留消息且草稿不入聊', (t) async {
    await t.binding.setSurfaceSize(const Size(680, 1500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final j = await Journal.open(memory: true);
    await seedDemo(j);
    final n = j.rows(j.current, 'message').length;
    await t.pumpWidget(LetterApp(j));
    await t.tap(find.text('回复'));
    await t.pumpAndSettle();
    // 进入回复页默认不聚焦任何输入框。
    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNot(isA<EditableText>()),
    );
    await t.enterText(find.byType(CupertinoTextField).first, '今天开了好久的会');
    await t.enterText(find.byType(CupertinoTextField).last, '回复简短一点');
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
      expect(find.text('编辑'), findsNWidgets(3));
      await t.tap(find.text('编辑').first);
      await t.pumpAndSettle();
      await t.enterText(find.byType(CupertinoTextField).last, '今晚早点休息');
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(find.text('今晚早点休息'), findsOneWidget);
      // 离开回复页（含进入本次参考）严格清空输入框、备注与候选。
      await t.tap(find.text('选择'));
      await t.pumpAndSettle();
      await t.tap(find.text('完成'));
      await t.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      expect(find.text('今天开了好久的会'), findsNothing);
      expect(find.text('回复简短一点'), findsNothing);
      await t.enterText(find.byType(CupertinoTextField).first, '刚下班有点累');
      await t.pumpAndSettle();
      await t.tap(gen);
      await t.pumpAndSettle();
      expect(find.text('编辑'), findsNWidgets(3));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      expect(find.text('刚下班有点累'), findsNothing);
      expect(j.get(j.current, 'draft', 'reply')?['options'], isEmpty);
    }
    await t.enterText(find.byType(CupertinoTextField).first, '待会儿再回');
    await t.pumpAndSettle();
    await t.tap(find.text('手帐'));
    await t.pumpAndSettle();
    await t.tap(find.text('回复'));
    await t.pumpAndSettle();
    // 切回回复页后输入框为空且不自动聚焦。
    expect(find.text('待会儿再回'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNot(isA<EditableText>()),
    );
    expect(j.rows(j.current, 'message'), hasLength(n));
  });
}
