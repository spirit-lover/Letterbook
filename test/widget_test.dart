import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';

void main() {
  testWidgets('点分享封面预览原图，返回后点文字进入双向聊天历史', (t) async {
    const url = 'https://fixture.invalid/cover.jpg';
    final j = await Journal.open(memory: true);
    await j.addPerson('禾');
    final message = manualMessage('抖音', her, '去露营吧', title: '营地')
      ..['cover'] = url;
    await j.importMessages(j.current, [message]);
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
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('去露营吧'));
    await t.pumpAndSettle();
    expect(find.byType(QuotePage), findsOneWidget);
  });

  testWidgets('整理页手动挑选模式使用同一控制器显示右侧常驻滚动条', (t) async {
    final j = await Journal.open(memory: true);
    await j.addPerson('阿禾');
    final who = j.current;
    final msgs = [
      for (var i = 0; i < 40; i++) manualMessage('微信', her, '原话 $i'),
    ];
    await j.importMessages(who, msgs);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(
          home: OrganizePage(who, initial: str(msgs.first['id'])),
        ),
      ),
    );
    await t.pumpAndSettle();
    final bar = find.byType(CupertinoScrollbar);
    final list = find.byType(ListView);
    expect(bar, findsOneWidget);
    final scrollbar = t.widget<CupertinoScrollbar>(bar);
    final controller = t.widget<ListView>(list).controller!;
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.controller, same(controller));
  });

  testWidgets('手帐活文档首页：展示个人简介、喜好/忌口/雷点表格、可直接打勾 Checklist 并溯源聊天上下文', (t) async {
    await t.binding.setSurfaceSize(const Size(430, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final j = await Journal.open(memory: true);
    await seedDemo(j);
    await t.pumpWidget(LetterApp(j));
    await t.pumpAndSettle();

    // 验证《女朋友.md》同款板块在首页一页通读展现。
    expect(find.text('多给她笃定的安全感，有情绪先抱抱安抚再谈事情。'), findsOneWidget);
    expect(find.text('个人简介'), findsOneWidget);
    expect(find.text('喜好'), findsOneWidget);
    expect(find.text('不喜欢'), findsOneWidget);
    expect(find.text('雷点'), findsOneWidget);
    expect(find.text('需要改进的点'), findsOneWidget);
    expect(find.text('相处原则与哄人指南'), findsOneWidget);

    // 验证在首页直接轻点复选框即可完成打勾 [x]。
    expect(find.byIcon(CupertinoIcons.checkmark_square_fill), findsNothing);
    final firstSquare = find.byIcon(CupertinoIcons.square).first;
    await t.ensureVisible(firstSquare);
    await t.tap(firstSquare);
    await t.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.checkmark_square_fill), findsOneWidget);

    // 点击心愿条目进入详情页，再点击原话依据进入双向聊天历史并定位分享。
    final camp = find.text('天凉了想一起去山里露营');
    await t.scrollUntilVisible(
      camp,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(camp);
    await t.pumpAndSettle();
    await t.tap(find.text('等天气凉一点，我们也去这里露营吧。'));
    await t.pumpAndSettle();
    expect(find.text('关联的分享与留言'), findsOneWidget);
    await t.tap(find.text('关联的分享与留言'));
    await t.pumpAndSettle();
    await t.tap(find.text('这个营地有小溪。').last);
    await t.pumpAndSettle();
    expect(find.text('溪边的周末露营地'), findsOneWidget);
  });

  testWidgets('聊天历史双向定位：对方在左本人在右，深色放大字号下准确对齐当前消息', (t) async {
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
    await j.importMessages(who, [before, current, after]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: QuotePage(who, str(current['id']))),
      ),
    );
    await t.pumpAndSettle();
    expect(t.getCenter(find.text(str(before['text']))).dx, lessThan(375 / 2));
    expect(t.getCenter(find.text(str(current['text']))).dx, greaterThan(375 / 2));
    expect(
      t.getCenter(find.text(str(current['text']))).dy,
      lessThan(t.getCenter(find.text(str(after['text']))).dy),
    );
  });
}
