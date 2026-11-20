import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/services.dart';

/// 读取运行进程中显式配置的测试凭据，不回显服务响应或密钥。
ModelService liveService() {
  final env = Platform.environment, key = env['OPENAI_API_KEY'];
  if (key == null || key.trim().isEmpty) fail('未配置本机测试密钥。');
  return ModelService({
    'base': env['LETTERBOOK_API_BASE'] ?? 'https://api.openai.com/v1',
    'model': env['LETTERBOOK_MODEL'] ?? 'gpt-4.1-mini',
    'key': key,
  });
}

/// 手动运行才会产生两次真实请求。两个测试分别报告结果，全部使用虚构数据。
void main() {
  test('真实记忆提取可以绑定原话并自动入册', () async {
    final journal = await Journal.open(memory: true);
    await journal.addPerson('虚构样例');
    final who = journal.current,
        quote = manualMessage('微信', her, '我平时喝桂花乌龙，喜欢三分糖。');
    await journal.importMessages(who, [quote]);
    final facts = await liveService().extract([quote]);
    await journal.archive(who, [quote], facts);
    final saved = journal
        .rows(who, 'memory')
        .where(
          (f) =>
              f['status'] == 'saved' &&
              (f['sources'] as List).contains(quote['id']),
        )
        .toList();
    expect(
      saved,
      isNotEmpty,
      reason:
          '模型返回 ${facts.length} 项，待确认 ${journal.rows(who, 'memory').where((f) => f['status'] == 'pending').length} 项。',
    );
    expect(
      saved.any(
        (f) => ['桂花', '三分糖'].any((term) => str(f['summary']).contains(term)),
      ),
      isTrue,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
  test('真实回复生成返回三条互不相同的完整草稿', () async {
    final options = await liveService().replies(
      builtinPersonas[1],
      '今天开了一天会，有点累。',
      [],
      [],
    );
    expect(options.map((d) => d['text']).toSet(), hasLength(3));
    expect(options.every((d) => str(d['label']).trim().isNotEmpty), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
