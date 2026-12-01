import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/domain.dart';
import 'package:letterbook/journal.dart';
import 'package:letterbook/organize_task.dart';
import 'package:letterbook/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

http.Response chatEnvelope(Doc content) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'choices': [
        {
          'message': {'content': jsonEncode(content)},
        },
      ],
    }),
  ),
  200,
);

void main() {
  test('通用分幕提取器：支持非 OpenAI 模型（如 DeepSeek）、断点暂停恢复、SQLite 重启接续与失败幕单独重试', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('letterbook-scene-');
    final factory = databaseFactoryFfi;
    await factory.setDatabasesPath(dir.path);
    var journal = await Journal.open(factory: factory);
    addTearDown(() async {
      await journal.db!.close();
      await dir.delete(recursive: true);
    });

    await journal.addPerson('楠宝');
    final who = journal.current;

    // 构造间隔 2 小时的 4 幕对话（夹杂表情噪音）。
    final messages = <Doc>[
      for (var s = 0; s < 4; s++) ...[
        manualMessage(
          '微信',
          her,
          '[表情]',
          time: '2026-11-01T0${s * 2}:00:00Z',
        ),
        manualMessage(
          '微信',
          her,
          '第 $s 幕事实：我喜欢花品种 $s',
          time: '2026-11-01T0${s * 2}:05:00Z',
        ),
      ],
    ];
    await journal.importMessages(who, messages);

    final unorg = journal.unorganizedMessages(who);
    expect(unorg, hasLength(8));
    final scenes = buildSceneWindows(unorg);
    expect(scenes, hasLength(4));

    final dsConfig = {
      'base': ModelProvider.deepseek.base,
      'model': 'deepseek-chat',
      'key': 'ds-key',
    };
    await OrganizeTask.start(journal, who, scenes, dsConfig);

    // 第 1 轮：并发=1，处理完第 0 幕后触发暂停，验证停在安全检查点。
    var callCount = 0;
    final runner1 = OrganizeTask(
      journal,
      ModelService(
        dsConfig,
        client: MockClient((req) async {
          callCount++;
          expect(req.url.host, 'api.deepseek.com');
          expect(req.headers['Authorization'], 'Bearer ds-key');
          return chatEnvelope({
            'facts': [
              {
                'source': 'm1',
                'section': 'likes',
                'slot': '花',
                'summary': '品种 0',
                'mergeMode': 'append',
                'subject': 'speaker',
                'clear': true,
              },
            ],
          });
        }),
      ),
    );
    await runner1.advance(
      concurrency: 1,
      isCancelled: () => callCount >= 1,
    );
    expect(journal.organizeTask!['done'], [0]);

    // 关闭并重开 SQLite 数据库，模拟重启 App 后接续剩余 3 幕（其中第 2 幕模拟一次网络 503 失败）。
    await journal.db!.close();
    journal = await Journal.open(factory: factory);
    expect(journal.organizeTask!['done'], [0]);

    var round2Calls = 0;
    final runner2 = OrganizeTask(
      journal,
      ModelService(
        dsConfig,
        client: MockClient((req) async {
          round2Calls++;
          final payload = jsonDecode(
            jsonDecode(utf8.decode(req.bodyBytes))['messages'].last['content'],
          );
          final text = payload['messages'].first['text'] as String;
          if (text.contains('品种 2')) {
            return http.Response('Service Unavailable', 503);
          }
          final idx = text.substring(text.length - 1);
          return chatEnvelope({
            'facts': [
              {
                'source': 'm1',
                'section': 'likes',
                'slot': '花',
                'summary': '品种 $idx',
                'mergeMode': 'append',
                'subject': 'speaker',
                'clear': true,
              },
            ],
          });
        }),
      ),
    );
    await runner2.advance(concurrency: 2);
    expect(round2Calls, 3);
    expect(journal.organizeTask!['phase'], 'partial');
    expect(journal.organizeTask!['done'], [0, 1, 3]);
    expect(journal.organizeTask!['failed'], [2]);

    // 第 3 轮：仅重试失败的第 2 幕，全部完成并验证同槽位自动聚合为一行！
    var retryCalls = 0;
    final runner3 = OrganizeTask(
      journal,
      ModelService(
        dsConfig,
        client: MockClient((_) async {
          retryCalls++;
          return chatEnvelope({
            'facts': [
              {
                'source': 'm1',
                'section': 'likes',
                'slot': '花',
                'summary': '品种 2',
                'mergeMode': 'append',
                'subject': 'speaker',
                'clear': true,
              },
            ],
          });
        }),
      ),
    );
    await runner3.resume(journal.organizeTask!);
    await runner3.advance();
    expect(retryCalls, 1);
    expect(journal.organizeTask!['phase'], 'complete');

    final flowerRows = journal
        .rows(who, 'memory')
        .where((f) => f['status'] == 'saved' && f['slot'] == '花')
        .toList();
    expect(flowerRows, hasLength(1));
    expect(
      flowerRows.single['summary'],
      allOf(
        contains('品种 0'),
        contains('品种 1'),
        contains('品种 2'),
        contains('品种 3'),
      ),
    );
  });
}
