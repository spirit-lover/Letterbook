import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/app.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';

/// 使用测试用 Keychain 替身走真实设置页，不发起网络请求。
Future<void> openSettings(
  WidgetTester t,
  Map<String, dynamic> stored, {
  bool failFirstRead = false,
  Map<String, dynamic>? features,
}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(native, (call) async {
    final args = call.arguments as Map?;
    if (call.method == 'readConfig') {
      if (failFirstRead) {
        failFirstRead = false;
        throw PlatformException(code: 'device', message: '钥匙串暂时不可用');
      }
      final value = args == null ? stored : features?[args['feature']];
      return value == null ? null : jsonEncode(value);
    }
    if (call.method == 'writeConfig') {
      final raw = args!['value'] as String;
      if (raw.isEmpty) {
        features!.remove(args['feature']);
      } else {
        features![args['feature']] = jsonDecode(raw);
      }
      return true;
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
  await t.binding.setSurfaceSize(const Size(680, 1200));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final journal = await Journal.open(memory: true);
  await t.pumpWidget(
    Shelf(
      journal: journal,
      child: const CupertinoApp(home: SettingsPage()),
    ),
  );
  await t.pumpAndSettle();
}

/// 从用户可见的行打开选择器，再选择指定项目或取消。
Future<void> selectOption(WidgetTester t, String row, String option) async {
  await t.tap(find.text(row));
  await t.pumpAndSettle();
  await t.tap(
    find.descendant(
      of: find.byType(CupertinoActionSheet),
      matching: find.text(option),
    ),
  );
  await t.pumpAndSettle();
}

/// 覆盖离线选择、旧配置回填、保存以及跨厂家的密钥隔离。
void main() {
  testWidgets('读取失败时保留旧配置并可重新读取；设置页无数据备份与导出入口', (t) async {
    final stored = <String, dynamic>{
      'base': ModelProvider.qwen.base,
      'model': 'qwen-plus',
      'key': 'fixture-old',
    };
    await openSettings(t, stored, failFirstRead: true);
    expect(find.text('模型厂家'), findsNothing);
    expect(find.text('数据备份'), findsNothing);
    expect(find.text('导出完整备份'), findsNothing);
    expect(find.text('恢复备份'), findsNothing);
    await t.tap(find.text('读取模型配置失败'));
    await t.pumpAndSettle();
    expect(find.text('阿里云百炼（北京） · qwen-plus'), findsNWidgets(2));
    await t.tap(find.text('回复助手'));
    await t.pumpAndSettle();
    expect(find.text('阿里云百炼（北京）'), findsOneWidget);
    expect(find.text('qwen-plus'), findsOneWidget);
    expect(
      t
          .widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .text,
      'fixture-old',
    );
  });
  testWidgets('服务商可配置 Google（Gemini）API Key 并在各功能自动复用', (t) async {
    final stored = <String, dynamic>{}, features = <String, dynamic>{};
    await openSettings(t, stored, features: features);
    // 5 个服务商 + 3 个生效功能均为未配置。
    expect(find.text('Google（Gemini）'), findsOneWidget);
    expect(find.text('未配置'), findsNWidgets(8));
    await t.tap(find.text('Google（Gemini）'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoTextField), 'gm-secret-key');
    await t.pump();
    await t.tap(find.text('保存 API Key'));
    await t.pumpAndSettle();
    expect(features['provider.google']['key'], 'gm-secret-key');
    expect(find.text('已配置 API Key'), findsOneWidget);

    await t.ensureVisible(find.text('回复助手'));
    await t.tap(find.text('回复助手'));
    await t.pumpAndSettle();
    await selectOption(t, '模型厂家', 'Google（Gemini）');
    // 选择 Google 厂家后自动复用已保存的 API Key。
    expect(
      t
          .widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .text,
      'gm-secret-key',
    );
    await http.runWithClient(
      () async {
        await t.tap(find.text('获取并选择模型'));
        await t.pumpAndSettle();
        expect(find.text('gemini-2.5-flash'), findsOneWidget);
        await t.tap(find.text('gemini-2.5-flash'));
        await t.pumpAndSettle();
      },
      () => MockClient((r) async {
        expect(r.headers['Authorization'], 'Bearer gm-secret-key');
        return http.Response(
          '{"data":[{"id":"models/gemini-2.5-flash"},{"id":"models/imagen-3"}]}',
          200,
        );
      }),
    );
    await t.tap(find.text('保存模型配置'));
    await t.pumpAndSettle();
    expect(find.text('Google（Gemini） · gemini-2.5-flash'), findsOneWidget);
    expect(features['reply']['model'], 'gemini-2.5-flash');
  });
  testWidgets('先输入 Key、获取可搜索的账号目录、选中后保存并回填', (t) async {
    final stored = <String, dynamic>{}, features = <String, dynamic>{};
    await openSettings(t, stored, features: features);
    await t.ensureVisible(find.text('回复助手'));
    await t.tap(find.text('回复助手'));
    await t.pumpAndSettle();
    expect(find.text('API Key'), findsNothing);
    await selectOption(t, '模型厂家', 'OpenAI');
    final key = find.byType(CupertinoTextField);
    expect(t.widget<CupertinoTextField>(key).obscureText, isTrue);
    expect(find.text('获取并选择模型'), findsNothing);
    await t.enterText(key, 'fixture-openai');
    await t.pump();
    expect(find.text('查询此 Key 可见的模型'), findsOneWidget);
    expect(
      t
          .widget<CupertinoButton>(
            find.widgetWithText(CupertinoButton, '保存模型配置'),
          )
          .onPressed,
      isNull,
    );
    var calls = 0;
    await http.runWithClient(
      () async {
        await t.tap(find.text('获取并选择模型'));
        await t.pumpAndSettle();
        expect(find.text('tenant-new-model'), findsNothing);
        expect(find.text('gpt-4.1-mini'), findsOneWidget);
        expect(find.textContaining('2 个通用多模态模型'), findsOneWidget);
        await t.enterText(find.byType(CupertinoSearchTextField), '6.2');
        await t.pumpAndSettle();
        expect(find.text('gpt-4.1-mini'), findsNothing);
        await t.tap(find.text('gpt-6.2-sol'));
        await t.pumpAndSettle();
      },
      () => MockClient((r) async {
        calls++;
        expect(r.headers['Authorization'], 'Bearer fixture-openai');
        return http.Response(
          '{"data":[{"id":"tenant-new-model"},{"id":"gpt-4.1-mini"},{"id":"gpt-6.2-sol"}]}',
          200,
        );
      }),
    );
    expect(calls, 1);
    expect(stored, isEmpty);
    await t.tap(find.text('保存模型配置'));
    await t.pumpAndSettle();
    expect(features['reply'], {
      'base': ModelProvider.openai.base,
      'key': 'fixture-openai',
      'model': 'gpt-6.2-sol',
    });
    expect(features['provider.openai']['key'], 'fixture-openai');
    expect(find.text('OpenAI · gpt-6.2-sol'), findsOneWidget);
    await t.ensureVisible(find.text('回复助手'));
    await t.tap(find.text('回复助手'));
    await t.pumpAndSettle();
    await t.enterText(key, 'another');
    await t.pumpAndSettle();
    expect(find.text('gpt-6.2-sol'), findsNothing);
    await selectOption(t, '模型厂家', 'DeepSeek');
    expect(t.widget<CupertinoTextField>(key).controller!.text, isEmpty);
    expect(features['reply']['key'], 'fixture-openai');
  });
  testWidgets('整理到手帐独立配置且仅显示支持 Batch 的账号模型，原样保存快照 ID', (t) async {
    final features = <String, dynamic>{
      'memory': {
        'base': 'https://memory.example',
        'model': 'old',
        'key': 'unused',
      },
    };
    await openSettings(t, {}, features: features);
    await t.ensureVisible(find.text('整理到手帐'));
    await t.tap(find.text('整理到手帐'));
    await t.pumpAndSettle();
    expect(find.text('OpenAI'), findsOneWidget);
    await t.enterText(find.byType(CupertinoTextField), 'fixture-batch');
    await t.pump();
    const id = 'gpt-4.1-mini-2025-04-14';
    await http.runWithClient(
      () async {
        await t.tap(find.text('获取并选择模型'));
        await t.pumpAndSettle();
        expect(find.text('dall-e-3'), findsNothing);
        expect(find.text('gpt-4o-2024-05-13'), findsNothing);
        await t.tap(find.text(id));
        await t.pumpAndSettle();
      },
      () => MockClient((r) async {
        expect(r.url.toString(), 'https://api.openai.com/v1/models');
        expect(r.headers['Authorization'], 'Bearer fixture-batch');
        return http.Response(
          jsonEncode({
            'data': [
              for (final m in [id, 'dall-e-3', 'gpt-4o-2024-05-13']) {'id': m},
            ],
          }),
          200,
        );
      }),
    );
    await t.tap(find.text('保存模型配置'));
    await t.pumpAndSettle();
    expect(features['batch']['model'], id);
    expect(features['memory']['model'], 'old');
    expect(find.text('OpenAI · $id'), findsOneWidget);
    await t.ensureVisible(find.text('整理到手帐'));
    await t.tap(find.text('整理到手帐'));
    await t.pumpAndSettle();
    expect(find.text(id), findsOneWidget);
  });
  testWidgets('旧配置回填；新 Key 认证失败时保留草稿及原有保存值', (t) async {
    final stored = <String, dynamic>{
      'base': 'https://api.openai.com/v1/chat/completions/',
      'key': 'original',
      'model': 'legacy-model',
    };
    await openSettings(t, stored);
    await t.ensureVisible(find.text('截图识别'));
    await t.tap(find.text('截图识别'));
    await t.pumpAndSettle();
    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('legacy-model'), findsOneWidget);
    await t.enterText(find.byType(CupertinoTextField), 'bad-key');
    await t.pump();
    await http.runWithClient(() async {
      await t.tap(find.text('获取并选择模型'));
      await t.pumpAndSettle();
      expect(find.textContaining('HTTP 401'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
    }, () => MockClient((_) async => http.Response('{}', 401)));
    expect(stored['key'], 'original');
    expect(
      t
          .widget<CupertinoTextField>(find.byType(CupertinoTextField))
          .controller!
          .text,
      'bad-key',
    );
    expect(
      t
          .widget<CupertinoButton>(
            find.widgetWithText(CupertinoButton, '保存模型配置'),
          )
          .onPressed,
      isNull,
    );
  });
  testWidgets('自定义地址编辑后清空跨域密钥和模型', (t) async {
    final stored = <String, dynamic>{
      'base': 'https://example.org/v1',
      'model': 'local-model',
      'key': 'fixture-old',
    };
    await openSettings(t, stored);
    await t.ensureVisible(find.text('回复助手'));
    await t.tap(find.text('回复助手'));
    await t.pumpAndSettle();
    expect(find.text('自定义兼容服务'), findsOneWidget);
    final inputs = find.byType(CupertinoTextField);
    expect(inputs, findsNWidgets(2));
    await t.enterText(inputs.first, 'https://another.example/v1');
    await t.pump();
    expect(t.widget<CupertinoTextField>(inputs.last).controller!.text, isEmpty);
    expect(find.text('local-model'), findsNothing);
    await t.enterText(inputs.last, 'fixture-new');
    await t.enterText(inputs.first, 'https://third.example/v1');
    expect(t.widget<CupertinoTextField>(inputs.last).controller!.text, isEmpty);
    expect(stored['key'], 'fixture-old');
  });
  testWidgets('旧全局作为三个功能的初始值，独立写入互不覆盖', (t) async {
    final legacy = {
      'base': ModelProvider.openai.base,
      'model': 'legacy',
      'key': 'test-old',
    };
    final features = <String, dynamic>{};
    await openSettings(t, legacy, features: features);
    for (final f in ModelFeature.values) {
      expect(await readConfig(f), f == ModelFeature.batch ? isEmpty : legacy);
    }
    expect(features, isEmpty);
    await Future.wait([
      writeConfig(
        ModelFeature.reply,
        ModelProvider.deepseek.base,
        'deepseek-flash',
        'test-reply',
      ),
      writeConfig(
        ModelFeature.memory,
        ModelProvider.qwen.base,
        'memory-model',
        'test-memory',
      ),
    ]);
    expect(await readConfig(ModelFeature.screenshot), legacy);
    expect((await readConfig(ModelFeature.reply))['key'], 'test-reply');
    expect(
      (await readConfig(ModelFeature.memory))['base'],
      ModelProvider.qwen.base,
    );
    await writeConfig(
      ModelFeature.screenshot,
      ModelProvider.openai.base,
      'vision-model',
      'test-vision',
    );
    expect(features.containsKey('reply'), isTrue);
    expect(features.containsKey('memory'), isTrue);
    expect(features.containsKey('screenshot'), isTrue);
    expect(legacy['key'], 'test-old');
    expect(
      (await readConfig(ModelFeature.reply))['base'],
      ModelProvider.deepseek.base,
    );
  });
  test('识别完整的兼容端点，不把相似主机或其他路径认作官方厂家', () {
    expect(ModelProvider.fromBase(''), isNull);
    for (final p in ModelProvider.values.where(
      (p) => p != ModelProvider.custom,
    )) {
      expect(ModelProvider.fromBase(modelUri(p.base).toString()), p);
    }
    expect(
      ModelProvider.fromBase('https://api.deepseek.com/v1'),
      ModelProvider.deepseek,
    );
    expect(
      ModelProvider.fromBase('https://api.openai.com.example.org/v1'),
      ModelProvider.custom,
    );
    expect(
      ModelProvider.fromBase('https://api.openai.com/proxy'),
      ModelProvider.custom,
    );
  });
}
