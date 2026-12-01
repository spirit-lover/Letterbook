import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';

const _config = {
  'base': 'https://vision.example/v1',
  'key': 'test-only',
  'model': 'vision-fixture',
};
final _image = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKQAP//Z',
);
const _conversation = [
  {'side': 'left', 'text': '明天几点？'},
  {'side': 'right', 'text': '11:38'},
  {'side': 'left', 'text': '门口见。'},
  {'side': 'left', 'text': '门口见。'},
];

/// 延迟实际入库，核对保存按钮在事务完成前的反馈与防止重复保存行为。
class _DelayedSave extends Fake implements Journal {
  _DelayedSave(this.inner);
  final Journal inner;
  final done = Completer<void>();
  int calls = 0;

  /// 当前测试页面使用真实的人物档案。
  @override
  String get current => inner.current;

  /// 将页面的监听注册给实际存储。
  @override
  void addListener(VoidCallback listener) => inner.addListener(listener);

  /// 离开测试页时解除实际存储的监听。
  @override
  void removeListener(VoidCallback listener) => inner.removeListener(listener);

  /// 从真实档案读取姓名和原话。
  @override
  Doc? get(String scope, String kind, String id) => inner.get(scope, kind, id);

  /// 模拟尚未完成的磁盘写入，放行后仍由原有事务提交。
  @override
  Future<int> importMessages(
    String who,
    List<Doc> messages, {
    Doc? mapping,
    String? manualTopic,
    Map<String, String> manualLinks = const {},
  }) async {
    calls++;
    await done.future;
    return inner.importMessages(
      who,
      messages,
      mapping: mapping,
      manualTopic: manualTopic,
      manualLinks: manualLinks,
    );
  }
}

/// 生成虚构的模型响应；不将真实聊天或图片放进测试夹具。
http.Response responseFor(Object result) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'choices': [
        {
          'message': {'content': jsonEncode(result)},
        },
      ],
    }),
  ),
  200,
);

/// 将当前档案接入正常录入页面，模拟系统选图及 Keychain。
Future<Journal> openCapture(
  WidgetTester t, {
  Future<List<Uint8List>> Function()? onPick,
  Journal Function(Journal)? wrap,
}) async {
  await t.binding.setSurfaceSize(const Size(680, 1500));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(native, (call) async {
    if (call.method == 'readConfig') {
      expect(call.arguments, {'feature': 'screenshot'});
      return jsonEncode(_config);
    }
    if (call.method == 'pickChatScreenshots') {
      return onPick == null
          ? [
              _image,
              Uint8List.fromList([..._image, 0]),
            ]
          : await onPick();
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
  final j = await Journal.open(memory: true);
  await j.addPerson('测试手帐');
  await t.pumpWidget(
    Shelf(
      journal: wrap?.call(j) ?? j,
      child: CupertinoApp(home: CapturePage(j.current)),
    ),
  );
  return j;
}

/// 滚动到按钮，以用户能操作的入口触发操作。
Future<void> tapText(WidgetTester t, String text) async {
  if (find.text(text).evaluate().isEmpty) {
    await t.scrollUntilVisible(
      find.text(text),
      140,
      scrollable: find.byType(Scrollable).first,
    );
  }
  final found = find.text(text).last;
  await Scrollable.ensureVisible(t.element(found), alignment: 0.5);
  await t.pumpAndSettle();
  // 原话行数刚改变时，惰性列表会在首轮布局后更新可滚动范围。
  if (found.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(t.element(found), alignment: 0.5);
    await t.pumpAndSettle();
  }
  await t.tap(found);
  await t.pumpAndSettle();
}

/// 覆盖图片请求、发言归属、草稿追加、整批清空及失败时的草稿保护。
void main() {
  testWidgets('空白表单只能选图；识别后支持在指定位置增删改、切换说话人并保存', (t) async {
    final j = await openCapture(t);
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.text('全部移除'), findsNothing);
    expect(find.textContaining('保存到'), findsNothing);
    await tapText(t, '选择聊天截图');
    expect(find.text('识别 2 张截图'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    var n = 0;
    await http.runWithClient(
      () async {
        await tapText(t, '识别 2 张截图');
        expect(n, 0);
        await tapText(t, '识别对话');
      },
      () => MockClient((req) async {
        final parts = jsonDecode(
          utf8.decode(req.bodyBytes),
        )['messages'].last['content'];
        expect(parts, hasLength(2));
        expect(
          parts[1]['image_url']['url'],
          'data:image/jpeg;base64,${base64Encode(n == 0 ? _image : [..._image, 0])}',
        );
        return responseFor({
          'messages': _conversation.skip(n++ * 2).take(2).toList(),
        });
      }),
    );
    expect(n, 2);
    expect(j.rows(j.current, 'message'), isEmpty);
    expect(find.text('门口见。'), findsNWidgets(2));
    await tapText(t, '明天几点？');
    await tapText(t, '修改文字');
    await t.enterText(find.byType(CupertinoTextField), '明早几点？');
    await tapText(t, '保存');
    await tapText(t, '明早几点？');
    await tapText(t, '在下方补一条');
    await t.enterText(find.byType(CupertinoTextField), '十点吧');
    await tapText(t, '保存');
    await tapText(t, '十点吧');
    await tapText(t, '改为我说的');
    await tapText(t, '门口见。');
    await tapText(t, '移除此条');
    await tapText(t, '只保存原话');
    await tapText(t, '需要改进的点');
    await tapText(t, '保存到测试手帐的手帐');
    final saved = j.rows(j.current, 'message');
    expect(saved.map((m) => m['text']), ['明早几点？', '十点吧', '11:38', '门口见。']);
    expect(saved.map((m) => m['speaker']), [her, me, me, her]);
    expect(
      j.rows(j.current, 'memory').map((f) => f['section']),
      everyElement('todos'),
    );
  });

  testWidgets('选图期间显示进度；取消、逐张移除和未确认识别都不产生请求', (t) async {
    final gate = Completer<List<Uint8List>>();
    var picks = 0, calls = 0;
    await openCapture(t, onPick: () async => ++picks == 1 ? gate.future : []);
    await t.tap(find.text('选择聊天截图'));
    await t.pump();
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.text('正在读取截图…'), findsOneWidget);
    gate.complete([_image, _image]);
    await t.pumpAndSettle();
    await tapText(t, '继续添加截图');
    expect(find.text('识别 2 张截图'), findsOneWidget);
    await t.tap(find.byType(Image).first);
    await t.pumpAndSettle();
    expect(find.text('第 1 张截图'), findsOneWidget);
    final viewer = find.byType(InteractiveViewer);
    await t.sendEventToBinding(
      PointerScrollEvent(
        position: t.getCenter(viewer),
        scrollDelta: const Offset(0, -150),
      ),
    );
    await t.pumpAndSettle();
    final transform = t.widget<Transform>(
      find.descendant(of: viewer, matching: find.byType(Transform)).first,
    );
    expect(transform.transform.getMaxScaleOnAxis(), greaterThan(1));
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('识别 2 张截图'), findsOneWidget);
    await tapText(t, '移除第 2 张');
    expect(find.text('识别 1 张截图'), findsOneWidget);
    await http.runWithClient(
      () async {
        await tapText(t, '识别 1 张截图');
        await tapText(t, '取消');
      },
      () => MockClient((_) async {
        calls++;
        return responseFor({'messages': []});
      }),
    );
    expect(calls, 0);
    expect(find.text('识别 1 张截图'), findsOneWidget);
    await tapText(t, '移除第 1 张');
    expect(find.text('选择聊天截图'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
  });
  testWidgets('保存时按钮持续显示加载且不可重复点击', (t) async {
    late _DelayedSave slow;
    final j = await openCapture(
      t,
      onPick: () async => [_image],
      wrap: (j) => slow = _DelayedSave(j),
    );
    await tapText(t, '选择聊天截图');
    await http.runWithClient(
      () async {
        await tapText(t, '识别 1 张截图');
        await tapText(t, '识别对话');
      },
      () => MockClient(
        (_) async => responseFor({
          'messages': [_conversation.first],
        }),
      ),
    );
    await t.tap(find.text('保存到测试手帐的手帐'));
    await t.pump();
    final saving = find.widgetWithText(CupertinoButton, '正在保存…');
    expect(t.widget<CupertinoButton>(saving).onPressed, isNull);
    expect(
      find.descendant(
        of: saving,
        matching: find.byType(CupertinoActivityIndicator),
      ),
      findsOneWidget,
    );
    expect(slow.calls, 1);
    expect(j.rows(j.current, 'message'), isEmpty);
    slow.done.complete();
    await t.pumpAndSettle();
    expect(j.rows(j.current, 'message'), hasLength(1));
  });
  test('发送所选图片并保留气泡顺序、同侧连续发言和气泡内的时间', () async {
    final model = ModelService(
      _config,
      client: MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes));
        final parts = body['messages'].last['content'] as List;
        expect(
          parts.last['image_url']['url'],
          'data:image/jpeg;base64,${base64Encode(_image)}',
        );
        expect(parts.last['image_url']['detail'], 'high');
        expect(jsonDecode(parts.first['text']), {'platform': '微信'});
        return responseFor({'messages': _conversation});
      }),
    );
    final result = await model.chatBubbles(_image, '微信');
    expect(result.map((v) => v.speaker), [her, me, her, her]);
    expect(result.map((v) => v.text), ['明天几点？', '11:38', '门口见。', '门口见。']);
  });

  test('无气泡返回空结果，部分损坏的结果禁止写入', () async {
    for (final value in [
      <Object>[],
      [
        ..._conversation,
        {'side': 'unknown', 'text': '字'},
      ],
      null,
    ]) {
      final model = ModelService(
        _config,
        client: MockClient((_) async => responseFor({'messages': value})),
      );
      if (value?.isEmpty == true) {
        expect(await model.chatBubbles(_image, '抖音'), isEmpty);
      } else {
        await expectLater(
          model.chatBubbles(_image, '抖音'),
          throwsFormatException,
        );
      }
    }
  });

  testWidgets('逐图等待时显示进度，第二张失败后只重试剩余图，清空不影响已保存记录', (t) async {
    final j = await openCapture(t);
    await j.importMessages(j.current, [manualMessage('微信', her, '已保存记录')]);
    final gate = Completer<http.Response>();
    var calls = 0;
    await tapText(t, '选择聊天截图');
    await http.runWithClient(
      () async {
        await tapText(t, '识别 2 张截图');
        await t.tap(find.text('识别对话'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('正在识别第 2 / 2 张…'), findsOneWidget);
        expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
        expect(find.text('明天几点？'), findsOneWidget);
        expect(calls, 2);
        gate.complete(http.Response('{}', 503));
        await t.pumpAndSettle();
        expect(find.textContaining('第 2 / 2 张识别失败'), findsOneWidget);
        await tapText(t, '好');
        expect(find.text('识别 1 张截图'), findsOneWidget);
        await tapText(t, '识别 1 张截图');
        await tapText(t, '识别对话');
      },
      () => MockClient((r) async {
        calls++;
        if (calls == 2) return gate.future;
        return responseFor({
          'messages': [_conversation[calls == 1 ? 0 : 1]],
        });
      }),
    );
    expect(calls, 3);
    expect(find.text('明天几点？'), findsOneWidget);
    expect(find.text('11:38'), findsOneWidget);
    await tapText(t, '全部移除');
    await tapText(t, '取消');
    expect(find.text('11:38'), findsOneWidget);
    await tapText(t, '全部移除');
    await tapText(t, '全部移除');
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.text('全部移除'), findsNothing);
    expect(find.text('选择聊天截图'), findsOneWidget);
    expect(j.rows(j.current, 'message').single['text'], '已保存记录');
  });
  testWidgets('没有对话气泡时仍不能手动新建原话', (t) async {
    await openCapture(t, onPick: () async => [_image]);
    await tapText(t, '选择聊天截图');
    await http.runWithClient(() async {
      await tapText(t, '识别 1 张截图');
      await tapText(t, '识别对话');
    }, () => MockClient((_) async => responseFor({'messages': []})));
    await tapText(t, '好');
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.textContaining('保存到'), findsNothing);
    expect(find.text('选择聊天截图'), findsOneWidget);
  });
}
