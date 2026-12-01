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

const _jpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKQAP//Z';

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

Future<void> press(WidgetTester t, String label) async {
  final found = find.text(label).last;
  await t.ensureVisible(found);
  await t.pumpAndSettle();
  await t.tap(found);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('回复全流程闭环：自动挂载雷点与改进准则、支持哄她场景、纯文本模型协同识图与单条微调', (t) async {
    await t.binding.setSurfaceSize(const Size(680, 1500));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'pickChatScreenshots') {
        return [base64Decode(_jpeg)];
      }
      if (call.method == 'readConfig') {
        final f = (call.arguments as Map?)?['feature'];
        if (f == 'reply') {
          // 模拟回复助手使用纯文本强模型 deepseek-chat。
          return jsonEncode({
            'base': ModelProvider.deepseek.base,
            'model': 'deepseek-chat',
            'key': 'ds-key',
          });
        }
        if (f == 'screenshot') {
          return jsonEncode({
            'base': ModelProvider.google.base,
            'model': 'gemini-2.5-flash',
            'key': 'gm-key',
          });
        }
        return null;
      }
      throw MissingPluginException(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));

    final j = await Journal.open(memory: true);
    await j.addPerson('楠宝', motto: '带楠宝走出自我怀疑泥潭');
    final who = j.current;
    await j.upsertMemory(
      who,
      section: ProfileSection.taboos,
      slot: '骗人',
      summary: '无论任何事都不能骗亚楠',
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.todos,
      slot: '表情习惯',
      summary: '发文字时最后不要加emoji表情',
      done: true,
    );
    await j.upsertMemory(
      who,
      section: ProfileSection.guide,
      slot: '哄她流程',
      summary: '先承认错误，接住委屈，提出送满天星补偿',
    );

    await t.pumpWidget(LetterApp(j));
    await press(t, '回复');

    // 验证页面显示已关联雷点与准则。
    expect(find.textContaining('含 1 条雷点红线 · 2 条相处与改进准则'), findsOneWidget);

    await t.enterText(find.byType(CupertinoTextField).first, '你刚刚是不是又敷衍我了');
    await t.enterText(find.byType(CupertinoTextField).last, '诚恳道歉');
    await t.pumpAndSettle();

    // 选择「哄她安抚」场景并添加一张截图。
    await press(t, '哄她安抚');
    await press(t, '添加聊天截图');

    // 验证打开「管理人设」再返回后，输入内容、备注和截图 100% 保留不丢失！
    await press(t, '管理人设');
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('你刚刚是不是又敷衍我了'), findsOneWidget);
    expect(find.text('诚恳道歉'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    var visionCalled = 0, replyCalled = 0, refineCalled = 0;
    await http.runWithClient(
      () async {
        await press(t, '生成三种回复');
        expect(find.textContaining('先用「截图识别」模型'), findsOneWidget);
        await press(t, '生成回复');
        expect(find.text('对不起宝宝，刚刚是我没接好你的话，让你受委屈了'), findsOneWidget);

        // 对第 1 条执行「微调」重写。
        await t.tap(find.text('微调').first);
        await t.pumpAndSettle();
        await press(t, '更温柔共情一点，先安抚情绪');
        expect(find.text('微调后的温柔道歉正文'), findsOneWidget);
      },
      () => MockClient((req) async {
        if (req.url.host == 'generativelanguage.googleapis.com') {
          visionCalled++;
          return answer({
            'messages': [
              {'side': 'left', 'text': '我真的很不喜欢这种感觉'},
            ],
          });
        }
        expect(req.url.host, 'api.deepseek.com');
        final body = jsonDecode(utf8.decode(req.bodyBytes));
        final payload = jsonDecode(body['messages'].last['content']);
        if (payload.containsKey('tweak')) {
          refineCalled++;
          expect(payload['profile']['strictTaboos'], contains('骗人：无论任何事都不能骗亚楠'));
          return answer({'text': '微调后的温柔道歉正文'});
        }
        replyCalled++;
        // 验证自动注入了雷点、我的沟通改进规则、哄她流程以及转写出的截图文字。
        expect(payload['message'], contains('我真的很不喜欢这种感觉'));
        expect(payload['scene'], contains('哄她安抚'));
        expect(payload['profile']['strictTaboos'], contains('骗人：无论任何事都不能骗亚楠'));
        expect(
          payload['profile']['myCommunicationRules'].single,
          contains('发文字时最后不要加emoji表情'),
        );
        expect(
          payload['profile']['coaxAndConflictGuide'].single,
          contains('先承认错误'),
        );
        return answer({
          'replies': [
            {
              'label': '诚恳认错',
              'tip': '先接住情绪不辩解',
              'text': '对不起宝宝，刚刚是我没接好你的话，让你受委屈了',
            },
            {
              'label': '给足安全感',
              'tip': '明确态度并补偿',
              'text': '以后我说话一定先过脑子，下班给你带束满天星赔罪好不好',
            },
            {
              'label': '温柔陪伴',
              'tip': '不讲道理先哄好',
              'text': '别生我气啦，我现在就过来抱抱你',
            },
          ],
        });
      }),
    );

    expect([visionCalled, replyCalled, refineCalled], [1, 1, 1]);

    // 切到「手帐」页签再切回「回复」，候选与草稿依然完好保留；点「清空本轮」才清空。
    await press(t, '手帐');
    await press(t, '回复');
    expect(find.text('微调后的温柔道歉正文'), findsOneWidget);

    await press(t, '清空本轮');
    expect(find.text('微调后的温柔道歉正文'), findsNothing);
    expect(find.text('你刚刚是不是又敷衍我了'), findsNothing);
  }, skip: demo);

  testWidgets('导入 Moect 文件 → 自动识别本人账号 → 一键衔接分幕整理完整走通', (t) async {
    await t.binding.setSurfaceSize(const Size(640, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'pickJSON') {
        return {
          'name': '楠宝_moect.json',
          'content': jsonEncode({
            'metadata': {
              'application': 'Moect',
              'session': 'wxid_her',
              'name': '楠宝',
            },
            'messages': [
              {
                'server_id': '501',
                'create_time': 1762000000,
                'sender': '楠宝',
                'sender_wxid': 'wxid_her',
                'is_sender': false,
                'text': '我火锅只吃麻酱碟',
                'kind': 'text',
              },
              {
                'server_id': '502',
                'create_time': 1762000030,
                'sender': '我',
                'sender_wxid': 'wxid_me',
                'is_sender': true,
                'text': '记住啦',
                'kind': 'text',
              },
            ],
          }),
        };
      }
      if (call.method == 'readConfig') {
        return jsonEncode({
          'base': ModelProvider.deepseek.base,
          'model': 'deepseek-chat',
          'key': 'ds-batch',
        });
      }
      throw MissingPluginException(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));

    final j = await Journal.open(memory: true);
    await j.addPerson('楠宝');
    final who = j.current;

    await t.pumpWidget(
      Shelf(
        journal: j,
        child: CupertinoApp(home: ImportPage(who)),
      ),
    );

    await t.runAsync(() async {
      await t.tap(find.textContaining('选择导出文件'));
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await t.pump();
        if (find.text('确认导入这批记录').evaluate().isNotEmpty) break;
      }
    });
    await t.pumpAndSettle();
    expect(find.textContaining('微信 (Moect)'), findsOneWidget);
    expect(find.textContaining('本人账号：我'), findsOneWidget);

    await press(t, '确认导入这批记录');
    await press(t, '去分幕整理');
    expect(find.textContaining('增量整理 2 条新原话'), findsOneWidget);

    await http.runWithClient(
      () async {
        await press(t, '开始提炼（2 条原话 · 1 幕）');
        await press(t, '开始提炼');
        expect(find.text('分幕提炼已完成'), findsOneWidget);
        await press(t, '完成并返回手帐');
      },
      () => MockClient(
        (_) async => answer({
          'facts': [
            {
              'source': 'm1',
              'section': 'likes',
              'slot': '火锅',
              'summary': '麻酱碟',
              'subject': 'speaker',
              'clear': true,
            },
          ],
        }),
      ),
    );
    expect(j.rows(who, 'memory').single['summary'], '麻酱碟');
    expect(j.unorganizedMessages(who), isEmpty);
  }, skip: demo);
}
