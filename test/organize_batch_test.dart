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

/// 使用虚构数据模拟官方接口，中文响应按 UTF-8 编码。
http.Response jsonResponse(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

/// 返回不同批次的证据，用来检查乱序输出、空结果和本机来源映射。
Doc receipt(int index) => {
  'custom_id': 'g$index',
  'response': {
    'status_code': 200,
    'body': {
      'choices': [
        {
          'message': {
            'content': jsonEncode({
              'facts': [
                if (index < 2)
                  {
                    'source': 'm1',
                    'topic': topics[1],
                    'slot': '第 $index 组',
                    'summary': '喜欢乌龙茶 $index',
                    'subject': 'speaker',
                    'clear': true,
                    // 同次回收同时覆盖在途旧结果和新协议结果。
                    if (index == 1) ...{
                      'kind': 'fact',
                      'meaning': '喜欢乌龙茶 1',
                      'episode': 'unspecified',
                      'startedOn': '',
                      'continuesSource': '',
                    },
                  },
              ],
            }),
          },
        },
      ],
    },
  },
};

/// 验证生产使用的 Files、Batch、SQLite 事务以及本机重启恢复。
void main() {
  test('3744 条分 375 批：受理回执丢失、重开、乱序入账、事务回滚和部分过期重试', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('letterbook-batch-');
    final factory = databaseFactoryFfi;
    await factory.setDatabasesPath(dir.path);
    var journal = await Journal.open(factory: factory);
    addTearDown(() async {
      await journal.db!.close();
      await dir.delete(recursive: true);
    });
    await journal.addPerson('测试');
    final who = journal.current;
    final messages = [
      for (var i = 0; i < 3744; i++) manualMessage('微信', her, '原话 $i'),
    ];
    await journal.importMessages(who, messages);
    final groups = organizeGroups(messages);
    expect(groups.length, 375);
    expect(groups.last.length, 4);
    const model = 'gpt-6.2-sol';
    await OrganizeTask.start(journal, who, groups, model);
    final attempt = journal.organizeTask!['attempt'];
    final uploads = <List<String>>[], deletes = <String>[];
    var creates = 0, polls = 0, lookups = 0;
    final client = MockClient((req) async {
      final path = req.url.path;
      expect(req.url.host, 'api.openai.com');
      expect(req.headers['authorization'], 'Bearer fixture');
      if (req.method == 'DELETE') {
        deletes.add(path);
        return jsonResponse({'deleted': true});
      }
      if (path == '/v1/files' && req.method == 'POST') {
        final rows = const LineSplitter()
            .convert(utf8.decode(req.bodyBytes))
            .where((line) => line.startsWith('{"custom_id"'))
            .map(decodeModelJson)
            .toList();
        expect(
          rows.every(
            (r) =>
                r['body']['model'] == model &&
                r['body']['response_format']['json_schema']['strict'] == true &&
                r['url'] == '/v1/chat/completions',
          ),
          isTrue,
        );
        expect(utf8.decode(req.bodyBytes), isNot(contains(messages[0]['id'])));
        uploads.add([for (final row in rows) row['custom_id'] as String]);
        return jsonResponse({'id': 'input-${uploads.length}'});
      }
      if (path == '/v1/batches' && req.method == 'POST') {
        creates++;
        final data = decodeModelJson(req.body);
        expect(data['completion_window'], '24h');
        expect(data['input_file_id'], 'input-$creates');
        if (creates == 1) throw http.ClientException('模拟服务已受理但回执丢失');
        return jsonResponse({'id': 'batch-2'});
      }
      if (path == '/v1/batches') {
        lookups++;
        return jsonResponse({
          'data': [
            {
              'id': 'batch-1',
              'metadata': {'letterbook_attempt': attempt},
              'input_file_id': 'input-1',
            },
          ],
          'has_more': false,
        });
      }
      if (path == '/v1/batches/batch-1') {
        polls++;
        if (polls == 1) {
          return jsonResponse({
            'status': 'in_progress',
            'request_counts': {'completed': 111, 'failed': 0},
          });
        }
        return jsonResponse({
          'status': 'expired',
          'output_file_id': 'out-1',
          'error_file_id': 'err-1',
          'request_counts': {'completed': 374, 'failed': 1},
        });
      }
      if (path == '/v1/batches/batch-2') {
        return jsonResponse({'status': 'completed', 'output_file_id': 'out-2'});
      }
      if (path.endsWith('/content')) {
        final rows = path.contains('err-1')
            ? [
                {
                  'custom_id': 'g374',
                  'error': {'code': 'batch_expired'},
                },
              ]
            : path.contains('out-2')
            ? [receipt(374)]
            : [for (var i = 373; i >= 0; i--) receipt(i), receipt(0)];
        return http.Response.bytes(
          utf8.encode(rows.map(jsonEncode).join('\n')),
          200,
        );
      }
      throw StateError('未预期的测试端点 $path');
    });

    /// 每次从刚重开的 Journal 和持久化的模型选项构建执行器。
    OrganizeTask runner() => OrganizeTask(
      journal,
      BatchApi(
        ModelService({
          'base': ModelProvider.openai.base,
          'key': 'fixture',
          'model': journal.organizeTask!['model'],
        }, client: client),
      ),
    );

    await expectLater(runner().advance(), throwsFormatException);
    expect(journal.organizeTask!['phase'], 'creating');
    await journal.db!.close();
    journal = await Journal.open(factory: factory);
    await runner().advance();
    expect([lookups, creates, polls], [1, 1, 1]);
    expect(journal.organizeTask!['processed'], 111);
    expect(journal.organizeTask!['saved'], 0);
    // 第二批写进度时注入数据库故障，验证同事务的记忆也会回滚。
    await journal.db!.execute("""
      CREATE TRIGGER interrupt_import BEFORE INSERT ON records
      WHEN NEW.kind='setting' AND NEW.id='organize' AND json_extract(NEW.data,'\$.saved')=20
      BEGIN SELECT RAISE(ABORT,'simulated interruption'); END""");
    await expectLater(runner().advance(), throwsA(isA<DatabaseException>()));
    expect(journal.organizeTask!['saved'], 10);
    expect(journal.rows(who, 'memory').single['sources'], [
      messages.first['id'],
    ]);
    await journal.db!.close();
    journal = await Journal.open(factory: factory);
    await journal.db!.execute('DROP TRIGGER interrupt_import');
    await runner().advance();
    var job = journal.organizeTask!;
    expect(job['phase'], 'partial');
    expect(job['saved'], 3740);
    expect(job['reason'], contains('到期'));
    expect(journal.rows(who, 'memory').map((f) => f['sources'].single), [
      messages[0]['id'],
      messages[10]['id'],
    ]);
    await runner().retry(job);
    await runner().advance();
    job = journal.organizeTask!;
    expect(job['saved'], 3744);
    expect(job['phase'], 'complete');
    expect(creates, 2);
    expect(uploads.first, [for (var i = 0; i < 375; i++) 'g$i']);
    expect(uploads.last, ['g374']);
    expect(deletes.toSet(), {
      '/v1/files/input-1',
      '/v1/files/out-1',
      '/v1/files/err-1',
      '/v1/files/input-2',
      '/v1/files/out-2',
    });
    await journal.checkpoint(job, null);
    expect(journal.organizeTask, isNull);
    expect(journal.organizeSources, isEmpty);
  });

  test('结果文件过期时先核对项目权限；坏行不影响同文件内的成功批次', () async {
    final j = await Journal.open(memory: true);
    await j.addPerson('测试');
    final msgs = [
      for (var i = 0; i < 11; i++) manualMessage('微信', her, '原话 $i'),
    ];
    await j.importMessages(j.current, msgs);
    await OrganizeTask.start(j, j.current, organizeGroups(msgs), 'gpt-6.2-sol');
    final job = j.organizeTask!;
    await j.checkpoint(job, {
      ...job,
      'phase': 'import',
      'remote': 'job',
      'file': 'in',
      'receipt': {
        'status': 'expired',
        'output_file_id': 'out',
        'error_file_id': 'err',
      },
    });
    var allowed = false;
    final runner = OrganizeTask(
      j,
      BatchApi(
        ModelService(
          {
            'base': ModelProvider.openai.base,
            'model': 'gpt-6.2-sol',
            'key': 'fixture',
          },
          client: MockClient((r) async {
            if (r.method == 'DELETE') return jsonResponse({'deleted': true});
            if (r.url.path.endsWith('/out/content')) {
              return http.Response.bytes(
                utf8.encode('${jsonEncode(receipt(0))}\ninvalid'),
                200,
              );
            }
            if (r.url.path.endsWith('/err/content')) {
              return http.Response('{}', 404);
            }
            return allowed
                ? jsonResponse({'id': 'job', 'status': 'expired'})
                : http.Response('{}', 403);
          }),
        ),
      ),
    );
    await expectLater(runner.advance(), throwsA(isA<BatchHttpError>()));
    expect(j.organizeTask!['phase'], 'import');
    allowed = true;
    await runner.advance();
    expect(j.organizeTask!['phase'], 'partial');
    expect(j.organizeTask!['saved'], 10);
    expect(j.rows(j.current, 'memory').single['sources'], [msgs.first['id']]);
  });
  test('模型拒答、空结果信封和截断分别反馈，合法空事实保留', () {
    expect(
      () => decodeChatAnswer({
        'choices': [
          {
            'message': {'refusal': 'private'},
          },
        ],
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'reason',
          contains('拒绝'),
        ),
      ),
    );
    expect(() => decodeChatAnswer({'choices': []}), throwsFormatException);
    expect(
      () => decodeChatAnswer({
        'choices': [
          {'finish_reason': 'length'},
        ],
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'reason',
          contains('长度'),
        ),
      ),
    );
    expect(
      decodeChatAnswer({
        'choices': [
          {
            'message': {'content': '{"facts":[]}'},
          },
        ],
      })['facts'],
      isEmpty,
    );
  });
}
