import 'dart:convert';

import 'package:flutter/cupertino.dart';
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
final _image = Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
const _conversation = [
  {'side': 'left', 'text': '明天几点？'},
  {'side': 'right', 'text': '11:38'},
  {'side': 'left', 'text': '门口见。'},
  {'side': 'left', 'text': '门口见。'},
];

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
Future<Journal> openCapture(WidgetTester t, {bool cancelPicker = false}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(native, (call) async {
    if (call.method == 'readConfig') {
      expect(call.arguments, {'feature': 'screenshot'});
      return jsonEncode(_config);
    }
    if (call.method == 'pickChatScreenshot') {
      return cancelPicker ? null : _image;
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
  final j = await Journal.open(memory: true);
  await j.addPerson('测试手帐');
  await t.pumpWidget(
    Shelf(
      journal: j,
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
  testWidgets('从空白表单识别，保存后按原顺序和发送方写入每个气泡', (t) async {
    final j = await openCapture(t);
    await http.runWithClient(() async {
      await tapText(t, '从截图识别');
      await tapText(t, '识别对话');
    }, () => MockClient((_) async => responseFor({'messages': _conversation})));
    expect(j.rows(j.current, 'message'), isEmpty);
    await tapText(t, '保存到测试手帐的手帐');
    final saved = j.rows(j.current, 'message');
    expect(saved.map((m) => m['speaker']), [her, me, her, her]);
    expect(saved.map((m) => m['text']), _conversation.map((b) => b['text']));
  }, skip: demo);

  testWidgets('取消选图保留手输内容，不出现传图确认', (t) async {
    await openCapture(t, cancelPicker: true);
    final input = find.byType(CupertinoTextField).first;
    await t.enterText(input, '手动输入');
    await tapText(t, '从截图识别');
    expect(find.text('识别对话'), findsNothing);
    expect(t.widget<CupertinoTextField>(input).controller!.text, '手动输入');
  }, skip: demo);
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

  testWidgets('确认后追加双方原话，点保存前不写入，全部移除仅清空本页', (t) async {
    final j = await openCapture(t);
    await j.importMessages(j.current, [manualMessage('微信', her, '历史原话')]);
    final inputs = find.byType(CupertinoTextField);
    await t.enterText(inputs.first, '已有草稿');
    var calls = 0;
    await http.runWithClient(
      () async {
        await tapText(t, '从截图识别');
        expect(calls, 0);
        await tapText(t, '识别对话');
        expect(calls, 1);
      },
      () => MockClient((_) async {
        calls++;
        return responseFor({'messages': _conversation});
      }),
    );
    expect(j.rows(j.current, 'message'), hasLength(1));
    expect(t.widget<CupertinoTextField>(inputs.first).controller!.text, '已有草稿');
    expect(find.text('11:38'), findsOneWidget);
    await tapText(t, '全部移除');
    await tapText(t, '取消');
    expect(find.text('明天几点？'), findsOneWidget);
    await tapText(t, '全部移除');
    await tapText(t, '全部移除');
    expect(inputs, findsNWidgets(2)); // 一个空白原话框，加上原有的分享标题框。
    expect(
      t.widget<CupertinoTextField>(inputs.first).controller!.text,
      isEmpty,
    );
    expect(j.rows(j.current, 'message').single['text'], '历史原话');
    await t.enterText(inputs.first, '重新填写');
    await tapText(t, '保存到测试手帐的手帐');
    expect(j.rows(j.current, 'message').map((m) => m['text']), [
      '历史原话',
      '重新填写',
    ]);
  }, skip: demo);

  testWidgets('取消发送不调用模型，认证失败保留原有输入', (t) async {
    await openCapture(t);
    final input = find.byType(CupertinoTextField).first;
    await t.enterText(input, '保留这一句');
    var calls = 0;
    await http.runWithClient(
      () async {
        await tapText(t, '从截图识别');
        await tapText(t, '取消');
        expect(calls, 0);
        await tapText(t, '从截图识别');
        await tapText(t, '识别对话');
        expect(calls, 1);
        expect(find.textContaining('HTTP 401'), findsOneWidget);
        await tapText(t, '好');
      },
      () => MockClient((_) async {
        calls++;
        return http.Response('{}', 401);
      }),
    );
    expect(t.widget<CupertinoTextField>(input).controller!.text, '保留这一句');
  }, skip: demo);
}
