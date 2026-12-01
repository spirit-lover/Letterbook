import 'dart:async';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/organize_task.dart';
import 'package:letterbook/services.dart';

// 2×2 灰色 JPEG，只用于验证附件选择、预览和传输。
const _jpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKQAP//Z';

/// 给各个功能提供独立的模型与测试凭据；第二次选图模拟取消更换。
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
    if (call.method == 'pickJSON') {
      return jsonEncode({
        'session': {'accountId': 'friend', 'displayName': '测试', 'type': '私聊'},
        'messages': [
          {
            'platformMessageId': '42',
            'senderUsername': 'self',
            'senderDisplayName': '我',
            'isSend': 1,
            'createTime': 1732000001,
            'content': '新导入的原话',
          },
        ],
      });
    }
    if (call.method == 'readConfig') {
      final feature = (call.arguments as Map)['feature'] as String;
      reads.add(feature);
      return jsonEncode({
        'base': feature == 'batch'
            ? ModelProvider.openai.base
            : 'https://$feature.example/v1',
        'model': feature == 'batch' ? 'gpt-6.2-sol' : '$feature-model',
        'key': 'test-$feature',
      });
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
}

/// 验证请求确实使用当前功能配置的服务地址、模型和凭据。
Map bodyFor(http.Request r, String feature) {
  expect(
    r.url.toString(),
    feature == 'batch'
        ? 'https://api.openai.com/v1/chat/completions'
        : 'https://$feature.example/v1/chat/completions',
  );
  expect(r.headers['Authorization'], 'Bearer test-$feature');
  final Map body = jsonDecode(utf8.decode(r.bodyBytes));
  expect(body['model'], feature == 'batch' ? 'gpt-6.2-sol' : '$feature-model');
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
    await t.tap(find.byType(Image).last);
    await t.pumpAndSettle();
    expect(find.text('第 2 张截图'), findsOneWidget);
    final preview = t.widget<Image>(
      find.descendant(
        of: find.byType(InteractiveViewer),
        matching: find.byType(Image),
      ),
    );
    expect((preview.image as MemoryImage).bytes, [...base64Decode(_jpeg), 0]);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byType(Image), findsNWidgets(2));
    await t.enterText(find.byType(CupertinoTextField).last, '明天有事，语气放轻松。');
    await t.pumpAndSettle();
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
        expect(payload['notes'], '明天有事，语气放轻松。');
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
    expect(find.text('建议3'), findsOneWidget);
    expect(j.get(who, 'draft', 'reply')!['options'], isEmpty);
    expect(jsonEncode(j.rows(who, 'message')), isNot(contains(_jpeg)));
    expect(jsonEncode(j.get(who, 'draft', 'reply')), isNot(contains(_jpeg)));
    await press(t, '移除第 2 张');
    await press(t, '移除第 1 张');
    expect(find.byType(Image), findsNothing);
    await press(t, '生成三种回复');
    expect(find.textContaining('先写下她的消息，或选择聊天截图'), findsOneWidget);
  }, skip: demo);

  testWidgets('离开回复页再返回，晚到的旧请求不会覆盖本页新回复', (t) async {
    await t.binding.setSurfaceSize(const Size(680, 1500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    mockDevice([]);
    final j = await Journal.open(memory: true);
    await j.addPerson('甲');
    await t.pumpWidget(LetterApp(j));
    await press(t, '回复');
    final old = Completer<http.Response>();
    var calls = 0;
    await http.runWithClient(
      () async {
        await t.enterText(find.byType(CupertinoTextField).first, '几点见？');
        await t.pumpAndSettle();
        await t.tap(find.text('生成三种回复'));
        await t.pump();
        expect(calls, 1);
        await t.tap(find.text('管理'));
        await t.pumpAndSettle();
        await t.pageBack();
        await t.pumpAndSettle();
        // 离开回复页返回后输入框已严格清空，需重新输入再发起新请求。
        expect(find.text('几点见？'), findsNothing);
        await t.enterText(find.byType(CupertinoTextField).first, '几点见？');
        await t.pumpAndSettle();
        await press(t, '生成三种回复');
        expect(find.text('新建议1'), findsOneWidget);
        old.complete(
          answer({
            'replies': [
              for (var i = 1; i <= 3; i++) {'label': '旧接法$i', 'text': '旧建议$i'},
            ],
          }),
        );
        await t.pumpAndSettle();
        expect(find.text('旧建议1'), findsNothing);
        expect(find.text('新建议1'), findsOneWidget);
        await press(t, '原话');
        await press(t, '回复');
        expect(find.text('新建议1'), findsNothing);
        expect(find.text('几点见？'), findsNothing);
      },
      () => MockClient((req) async {
        final payload = jsonDecode(
          bodyFor(req, 'reply')['messages'].last['content'],
        );
        expect(payload['message'], '几点见？');
        expect(payload.containsKey('notes'), isFalse);
        if (++calls == 1) return old.future;
        return answer({
          'replies': [
            for (var i = 1; i <= 3; i++) {'label': '新接法$i', 'text': '新建议$i'},
          ],
        });
      }),
    );
  }, skip: demo);

  testWidgets('整理原话仅请求批处理模型配置，纯文字请求不含截图', (t) async {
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
        expect(find.textContaining('gpt-6.2-sol'), findsOneWidget);
        await press(t, '开始整理');
      },
      () => MockClient((req) async {
        calls++;
        final body = bodyFor(req, 'batch');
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
    expect(reads, ['batch']);
    expect(j.rows(j.current, 'memory').single['summary'], '喜欢乌龙茶');
  }, skip: demo);

  testWidgets('四个整理入口分别使用同一批处理配置，原话列表多批提交到官方 Batch', (t) async {
    await t.binding.setSurfaceSize(const Size(620, 1100));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final reads = <String>[];
    mockDevice(reads);
    final j = await Journal.open(memory: true);
    await j.addPerson('测试');
    final who = j.current;
    final messages = [
      for (var i = 0; i < 11; i++) manualMessage('微信', her, '入口原话 $i'),
    ];
    await j.importMessages(who, messages);
    var instant = 0, uploads = 0, creates = 0;

    /// 各入口使用独立导航栈，与其他入口的上次选择互不影响。
    Future<void> open(Widget page) async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        Shelf(
          journal: j,
          child: CupertinoApp(home: CupertinoPageScaffold(child: page)),
        ),
      );
      await t.pumpAndSettle();
    }

    /// 用户在确认页可见实际模型，随后请求及结果页面均须完成。
    Future<void> submit(int count) async {
      await press(t, '整理所选 $count 条');
      expect(find.textContaining('gpt-6.2-sol'), findsOneWidget);
      await press(t, '开始整理');
      expect(find.text('整理完成'), findsOneWidget);
      await press(t, count > 10 ? '完成' : '好');
    }

    await http.runWithClient(
      () async {
        await open(Notebook(who));
        await press(t, '从原话整理');
        await press(t, '入口原话 10');
        await submit(1);

        await open(Sources(who));
        await press(t, '整理到手帐');
        await press(t, '选中筛选结果');
        await submit(11);

        await open(QuotePage(who, messages.first['id']));
        await press(t, '整理这句原话');
        await submit(1);

        await open(ImportPage(who));
        // 解析文件使用真实 isolate，交给真实事件循环完成解析再继续表单流程。
        await t.runAsync(() async {
          await t.tap(find.text('从「文件」选择 JSON'));
          for (var i = 0; i < 100; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await t.pump();
            if (find.text('确认导入').evaluate().isNotEmpty) break;
          }
        });
        await press(t, '确认导入');
        await press(t, '整理到手帐');
        await press(t, '选中筛选结果');
        await submit(1);
      },
      () => MockClient((r) async {
        expect(r.headers['Authorization'], 'Bearer test-batch');
        expect(r.url.host, 'api.openai.com');
        if (r.method == 'DELETE') return http.Response('{}', 200);
        switch (r.url.path) {
          case '/v1/chat/completions':
            instant++;
            bodyFor(r, 'batch');
            return answer({'facts': []});
          case '/v1/files':
            uploads++;
            final rows = const LineSplitter()
                .convert(utf8.decode(r.bodyBytes))
                .where((line) => line.startsWith('{"custom_id"'))
                .map(decodeModelJson);
            expect(rows.map((line) => line['body']['model']), [
              'gpt-6.2-sol',
              'gpt-6.2-sol',
            ]);
            return http.Response('{"id":"in"}', 200);
          case '/v1/batches':
            creates++;
            return http.Response('{"id":"job"}', 200);
          case '/v1/batches/job':
            return http.Response(
              '{"status":"completed","output_file_id":"out"}',
              200,
            );
          case '/v1/files/out/content':
            return http.Response(
              [
                for (var i = 0; i < 2; i++)
                  jsonEncode({
                    'custom_id': 'g$i',
                    'response': {
                      'status_code': 200,
                      'body': {
                        'choices': [
                          {
                            'message': {'content': '{"facts":[]}'},
                          },
                        ],
                      },
                    },
                  }),
              ].join('\n'),
              200,
            );
          default:
            throw StateError('未预期的端点 ${r.url.path}');
        }
      }),
    );
    expect([instant, uploads, creates], [3, 1, 1]);
    expect(reads, ['batch', 'batch', 'batch', 'batch']);
  }, skip: demo);

  testWidgets('首次未选批处理模型时保留勾选并可直达配置', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      final feature = (call.arguments as Map?)?['feature'];
      expect(
        feature,
        anyOf('batch', 'provider.openai', 'reply', 'screenshot', 'memory', isNull),
      );
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    final j = await Journal.open(memory: true);
    await j.addPerson('测试');
    final message = manualMessage('微信', her, '原话');
    await j.importMessages(j.current, [message]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(
          home: OrganizePage(j.current, initial: message['id']),
        ),
      ),
    );
    await press(t, '整理所选 1 条');
    await press(t, '去配置');
    expect(find.text('整理到手帐模型'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('整理所选 1 条'), findsOneWidget);
  }, skip: demo);

  testWidgets('冷启动接回任务，全屏锁定，后台不轮询，回前台自动取回远端结果', (t) async {
    final reads = <String>[];
    mockDevice(reads);
    final j = await Journal.open(memory: true);
    await j.addPerson('测试');
    final messages = [
      for (var i = 0; i < 11; i++) manualMessage('微信', her, '测试 $i'),
    ];
    await j.importMessages(j.current, messages);
    // 修改后的设置选择 6.2，旧任务已用 4.1 提交。
    await OrganizeTask.start(
      j,
      j.current,
      organizeGroups(messages),
      'gpt-4.1-mini',
    );
    final saved = j.organizeTask!;
    await j.checkpoint(saved, {
      ...saved,
      'phase': 'remote',
      'remote': 'batch-1',
      'file': 'in-1',
    });
    var polls = 0;
    final methods = <String>[];
    await http.runWithClient(
      () async {
        await t.pumpWidget(LetterApp(j));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        expect(find.text('OpenAI 已受理，可关闭 App'), findsOneWidget);
        expect(find.text('模型已处理 1 / 2 批'), findsOneWidget);
        expect(find.textContaining('gpt-4.1-mini'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OrganizePage),
            matching: find.byType(CupertinoSearchTextField),
          ),
          findsNothing,
        );
        await t.binding.handlePopRoute();
        await t.pump();
        expect(find.text('OpenAI 已受理，可关闭 App'), findsOneWidget);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pump(const Duration(seconds: 31));
        expect(polls, 1);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        expect(find.text('整理完成'), findsOneWidget);
        expect(find.textContaining('已保存 11 / 11 条'), findsOneWidget);
        await press(t, '完成');
        expect(j.organizeTask, isNull);
      },
      () => MockClient((r) async {
        methods.add(r.method);
        if (r.method == 'DELETE') return http.Response('{}', 200);
        if (r.url.path.endsWith('/content')) {
          return http.Response(
            [
              for (var i = 0; i < 2; i++)
                jsonEncode({
                  'custom_id': 'g$i',
                  'response': {
                    'status_code': 200,
                    'body': {
                      'choices': [
                        {
                          'message': {'content': '{"facts":[]}'},
                        },
                      ],
                    },
                  },
                }),
            ].join('\n'),
            200,
          );
        }
        return http.Response(
          jsonEncode(
            ++polls == 1
                ? {
                    'status': 'in_progress',
                    'request_counts': {'completed': 1, 'failed': 0},
                  }
                : {'status': 'completed', 'output_file_id': 'out-1'},
          ),
          200,
        );
      }),
    );
    expect(polls, 2);
    expect(methods, isNot(contains('POST')));
    expect(reads.toSet(), {'batch'});
  }, skip: demo);
  testWidgets('整理超限时缩小批次，中断后只继续未保存的原话', (t) async {
    mockDevice([]);
    final j = await Journal.open(memory: true);
    await j.addPerson('乙');
    final who = j.current;
    final messages = [
      for (var i = 0; i < 10; i++)
        manualMessage(
          '微信',
          her,
          '原话 $i',
          time: DateTime.utc(2025, 1, 1, 0, i).toIso8601String(),
        ),
    ];
    await j.importMessages(who, messages);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: OrganizePage(who)),
      ),
    );
    final sizes = <int>[], processed = <String>[];
    await http.runWithClient(
      () async {
        await press(t, '选中筛选结果');
        await press(t, '整理所选 10 条');
        await press(t, '开始整理');
        expect(find.textContaining('HTTP 429'), findsOneWidget);
        expect(sizes, [10, 5, 2, 1, 1]);
        expect(j.rows(who, 'memory').single['sources'], [messages.first['id']]);
        await press(t, '好');
        await press(t, '整理所选 9 条');
        await press(t, '开始整理');
        expect(find.text('整理完成'), findsOneWidget);
      },
      () => MockClient((req) async {
        final body = bodyFor(req, 'batch');
        final batch =
            (jsonDecode(body['messages'].last['content'])['messages'] as List);
        sizes.add(batch.length);
        switch (sizes.length) {
          case 1:
            return http.Response('Payload Too Large', 413);
          case 2:
            return http.Response(
              '{"error":{"code":"context_length_exceeded"}}',
              400,
            );
          case 3:
            return http.Response(
              '{"choices":[{"finish_reason":"length"}]}',
              200,
            );
          case 5:
            expect(j.rows(who, 'memory'), hasLength(1));
            return http.Response(
              '{"error":{"code":"rate_limit_exceeded"}}',
              429,
            );
          default:
            processed.addAll(batch.map((m) => m['text'] as String));
            return answer({
              'facts': [
                if (sizes.length == 4)
                  {
                    'source': 'm1',
                    'topic': '生活细节',
                    'slot': '测试记录',
                    'summary': '测试记录',
                    'subject': 'speaker',
                    'clear': true,
                  },
              ],
            });
        }
      }),
    );
    expect(sizes, [10, 5, 2, 1, 1, 9]);
    expect(processed, messages.map((m) => m['text']));
    expect(j.rows(who, 'message'), hasLength(10));
  }, skip: demo);

  testWidgets('整理允许慢响应，首批超时后缩小批次，单条超时保留选择', (t) async {
    mockDevice([]);
    final j = await Journal.open(memory: true);
    await j.addPerson('乙');
    final who = j.current;
    await j.importMessages(who, [
      manualMessage('微信', her, '原话一', time: '2025-01-01T12:00:00Z'),
      manualMessage('微信', me, '原话二', time: '2025-01-01T12:01:00Z'),
    ]);
    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: OrganizePage(who)),
      ),
    );
    final delayed = Completer<http.Response>();
    final sizes = <int>[];
    await http.runWithClient(
      () async {
        await press(t, '选中筛选结果');
        await press(t, '整理所选 2 条');
        await t.tap(find.text('开始整理'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump(const Duration(seconds: 61));
        expect(sizes, [2]);
        expect(find.text('正在整理 0 / 2 条'), findsOneWidget);

        await t.pump(const Duration(seconds: 60));
        await t.pumpAndSettle();
        expect(sizes, [2, 1, 1]);
        expect(find.textContaining('第 2 条原话单独整理仍然超时'), findsOneWidget);
        await press(t, '好');
        expect(find.text('整理所选 1 条'), findsOneWidget);
        expect(j.rows(who, 'message'), hasLength(2));
      },
      () => MockClient((req) async {
        final body = bodyFor(req, 'batch');
        final content = jsonDecode(body['messages'].last['content']);
        sizes.add((content['messages'] as List).length);
        return switch (sizes.length) {
          1 => delayed.future,
          2 => answer({'facts': []}),
          _ => http.Response('Gateway Timeout', 504),
        };
      }),
    );
    delayed.complete(answer({'facts': []}));
    await t.pump();
  }, skip: demo);
}
