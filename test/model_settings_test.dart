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

Future<Journal> openSettings(
  WidgetTester t,
  Map<String, dynamic> stored, {
  bool failFirstRead = false,
  Map<String, dynamic>? features,
  bool withSamplePerson = false,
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
        features?.remove(args['feature']);
      } else {
        features?[args['feature']] = jsonDecode(raw);
      }
      return true;
    }
    if (call.method == 'clearConfigs') {
      features?.clear();
      stored.clear();
      return true;
    }
    throw MissingPluginException(call.method);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(native, null));
  await t.binding.setSurfaceSize(const Size(680, 1400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final journal = await Journal.open(memory: true);
  if (withSamplePerson) {
    await journal.addPerson('楠宝');
    await journal.importMessages(journal.current, [
      manualMessage('微信', her, '我喜欢满天星'),
    ]);
    await journal.upsertMemory(
      journal.current,
      section: ProfileSection.likes,
      slot: '花',
      summary: '满天星',
    );
  }
  await t.pumpWidget(
    Shelf(
      journal: journal,
      child: const CupertinoApp(home: SettingsPage()),
    ),
  );
  await t.pumpAndSettle();
  return journal;
}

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

void main() {
  testWidgets('设置页无备份导出入口，包含分级数据清理并支持二次确认清空原话保留个人文档', (t) async {
    final stored = <String, dynamic>{
      'base': ModelProvider.deepseek.base,
      'model': 'deepseek-chat',
      'key': 'ds-old',
    };
    final j = await openSettings(
      t,
      stored,
      failFirstRead: true,
      withSamplePerson: true,
    );
    expect(find.text('数据备份'), findsNothing);
    expect(find.text('导出完整备份'), findsNothing);
    expect(find.text('恢复备份'), findsNothing);
    expect(find.text('数据管理与清理'), findsOneWidget);

    await t.tap(find.text('读取模型配置失败'));
    await t.pumpAndSettle();
    expect(find.text('DeepSeek · deepseek-chat'), findsNWidgets(3));

    // 执行「清理聊天原话历史」，验证原话被清理但个人档案保留。
    final cleanMsg = find.text('清理聊天原话历史');
    await t.ensureVisible(cleanMsg);
    await t.tap(cleanMsg);
    await t.pumpAndSettle();
    await t.tap(find.text('清空原话'));
    await t.pumpAndSettle();
    await t.tap(find.text('好'));
    await t.pumpAndSettle();

    expect(j.rows(j.current, 'message'), isEmpty);
    expect(j.rows(j.current, 'memory').single['summary'], '满天星');
  });

  testWidgets('服务商 Key 自动复用；档案整理支持配置 DeepSeek / Gemini 等非 OpenAI 模型及手填模型名', (t) async {
    final features = <String, dynamic>{};
    await openSettings(t, {}, features: features);

    await t.tap(find.text('DeepSeek'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(CupertinoTextField), 'ds-secret');
    await t.pump();
    await t.tap(find.text('保存 API Key'));
    await t.pumpAndSettle();
    expect(features['provider.deepseek']['key'], 'ds-secret');

    // 在「档案整理」功能中选择 DeepSeek 并既可拉目录也可直接手填模型 ID。
    await t.ensureVisible(find.text('档案整理'));
    await t.tap(find.text('档案整理'));
    await t.pumpAndSettle();
    await selectOption(t, '模型厂家', 'DeepSeek');
    final fields = find.byType(CupertinoTextField);
    expect(t.widget<CupertinoTextField>(fields.first).controller!.text, 'ds-secret');

    await http.runWithClient(
      () async {
        await t.tap(find.text('从账号目录获取并选择模型'));
        await t.pumpAndSettle();
        expect(find.text('deepseek-chat'), findsOneWidget);
        await t.tap(find.text('deepseek-chat'));
        await t.pumpAndSettle();
      },
      () => MockClient(
        (_) async => http.Response(
          '{"data":[{"id":"deepseek-chat"},{"id":"deepseek-reasoner"}]}',
          200,
        ),
      ),
    );
    await t.tap(find.text('保存模型配置'));
    await t.pumpAndSettle();
    expect(features['batch'], {
      'base': ModelProvider.deepseek.base,
      'model': 'deepseek-chat',
      'key': 'ds-secret',
    });
    expect(find.text('DeepSeek · deepseek-chat'), findsOneWidget);
  });
}
