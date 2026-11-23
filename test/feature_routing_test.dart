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

// 2×2 灰色 JPEG，只用于验证附件选择、预览和传输。
const _jpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKQAP//Z';

/// 分别给三个功能提供不同域名、模型与测试凭据；第二次选图模拟取消更换。
void mockDevice(List<String> reads) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var picks = 0;
  messenger.setMockMethodCallHandler(native, (call) async {
    if (call.method == 'pickChatScreenshots') {
      return ++picks == 1
          ? [
              base64Decode(_jpeg),
              Uint8List.fromList([...base64Decode(_jpeg), 0]),
            ]
          : <Uint8List>[];
    }
    if (call.method == 'readConfig') {
      final feature = (call.arguments as Map)['feature'] as String;
      reads.add(feature);
      return jsonEncode({
        'base': 'https://$feature.example/v1',
        'model': '$feature-model',
        'key': 'test-$feature',
      });
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
}

/// 验证请求确实使用当前功能配置的服务地址、模型和凭据。
Map bodyFor(http.Request r, String feature) {
  expect(r.url.toString(), 'https://$feature.example/v1/chat/completions');
  expect(r.headers['Authorization'], 'Bearer test-$feature');
  final Map body = jsonDecode(utf8.decode(r.bodyBytes));
  expect(body['model'], '$feature-model');
  return body;
}

/// 仅返回测试用的 Chat Completions JSON 信封。
http.Response answer(Map value) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'choices': [
        {
          'message': {'content': jsonEncode(value)},
        },
      ],
    }),
  ),
  200,
);

/// 点击正常 UI 按钮，等待页面动画和异步响应结束。
Future<void> press(WidgetTester t, String label) async {
  final found = find.text(label).last;
  await t.ensureVisible(found);
  await t.pumpAndSettle();
  await t.tap(found);
  await t.pumpAndSettle();
}

/// 验证截图、参考材料及失败草稿都只属于发起操作的人物与功能。
void main() {
  testWidgets('回复助手直接接收截图及选中上下文；取消、失败、重试都不会污染原话', (t) async {
    await t.binding.setSurfaceSize(const Size(680, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final reads = <String>[];
    mockDevice(reads);
    final j = await Journal.open(memory: true);
    await j.addPerson('甲');
    final who = j.current, m = manualMessage('微信', her, '明天再聊');
    await j.importMessages(who, [m], manualTopic: topics.first);
    await j.saveDraft(who, {
      'context': [m['id']],
      'memories': [j.rows(who, 'memory').single['id']],
    });
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: ReplyPage(who, standalone: true)),
      ),
    );
    await press(t, '添加聊天截图');
    expect(find.byType(Image), findsNWidgets(2));
    expect(reads, isEmpty);
    await press(t, '继续添加截图');
    expect(find.byType(Image), findsNWidgets(2));
    var calls = 0;
    await http.runWithClient(
      () async {
        await press(t, '生成三种回复');
        expect(find.textContaining('reply.example'), findsOneWidget);
        await press(t, '取消');
        expect(calls, 0);
        await press(t, '生成三种回复');
        await press(t, '生成回复');
        expect(find.textContaining('HTTP 503'), findsOneWidget);
        await press(t, '好');
        expect(find.byType(Image), findsNWidgets(2));
        await press(t, '生成三种回复');
        await press(t, '生成回复');
      },
      () => MockClient((req) async {
        calls++;
        final body = bodyFor(req, 'reply'),
            parts = body['messages'].last['content'] as List;
        expect(parts, hasLength(3));
        expect(parts[1]['image_url']['url'], 'data:image/jpeg;base64,$_jpeg');
        expect(
          parts[2]['image_url']['url'],
          'data:image/jpeg;base64,${base64Encode([...base64Decode(_jpeg), 0])}',
        );
        final payload = jsonDecode(parts[0]['text']);
        expect(payload['message'], '');
        expect(payload['context'].single['text'], '明天再聊');
        expect(payload['memories'].single['summary'], '明天再聊');
        expect(payload['persona'], isNotEmpty);
        return calls == 1
            ? http.Response('{}', 503)
            : answer({
                'replies': [
                  for (var i = 1; i <= 3; i++)
                    {'label': '接法$i', 'text': '建议$i'},
                ],
              });
      }),
    );
    expect(calls, 2);
    expect(reads.toSet(), {'reply'});
    expect(j.rows(who, 'message'), hasLength(1));
    expect(j.get(who, 'draft', 'reply')!['options'], hasLength(3));
    expect(j.backup(), isNot(contains(_jpeg)));
    await press(t, '移除第 2 张');
    await press(t, '移除第 1 张');
    expect(find.byType(Image), findsNothing);
    await press(t, '生成三种回复');
    expect(find.textContaining('先写下她的消息，或选择聊天截图'), findsOneWidget);
  }, skip: demo);

  testWidgets('整理原话仅请求记忆整理配置，纯文字请求不含截图', (t) async {
    final reads = <String>[];
    mockDevice(reads);
    final j = await Journal.open(memory: true);
    await j.addPerson('乙');
    final m = manualMessage('微信', her, '喜欢乌龙茶');
    await j.importMessages(j.current, [m]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: OrganizePage(j.current, initial: m['id'])),
      ),
    );
    var calls = 0;
    await http.runWithClient(
      () async {
        await press(t, '整理所选 1 条');
        expect(find.textContaining('memory.example'), findsOneWidget);
        await press(t, '开始整理');
      },
      () => MockClient((req) async {
        calls++;
        final body = bodyFor(req, 'memory');
        expect(body['messages'].last['content'], isA<String>());
        return answer({
          'facts': [
            {
              'source': 'm1',
              'topic': '喜好与忌口',
              'slot': '饮品',
              'summary': '喜欢乌龙茶',
              'subject': 'speaker',
              'clear': true,
            },
          ],
        });
      }),
    );
    expect(calls, 1);
    expect(reads, ['memory']);
    expect(j.rows(j.current, 'memory').single['summary'], '喜欢乌龙茶');
  }, skip: demo);
}
