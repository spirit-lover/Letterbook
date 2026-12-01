import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/services.dart';

/// 验证模型目录能力分级：截图识别仅保留多模态视觉模型，回复助手与档案整理支持 DeepSeek 等纯文本强模型。
void main() {
  test('截图识别（requireVision: true）仅筛选支持图片输入的模型；通用对话支持纯文本模型', () async {
    final rows = [
      {'id': 'gpt-6.2-sol'},
      {'id': 'gpt-6.2-sol'},
      {'id': 'gpt-4o-mini-2024-07-18'},
      {'id': 'gpt-4'},
      {'id': 'gpt-3.5-turbo'},
      {'id': 'gpt-4o-transcribe'},
      {'id': 'gpt-audio'},
      {'id': 'gpt-image-1'},
      {'id': 'text-embedding-3-large'},
      {'id': 'o3-mini'},
      {
        'id': 'gpt-4.1',
        'input_modalities': ['text'],
        'output_modalities': ['text'],
      },
      {
        'id': 'future-general',
        'input_modalities': ['image', 'text', 'audio'],
        'output_modalities': ['text'],
      },
    ];
    final model = ModelService(
      {'base': ModelProvider.openai.base, 'key': ' fixture '},
      client: MockClient((r) async {
        expect(r.method, 'GET');
        expect(r.url.toString(), 'https://api.openai.com/v1/models');
        expect(r.headers['Authorization'], 'Bearer fixture');
        return http.Response(jsonEncode({'data': rows}), 200);
      }),
    );

    expect(await model.availableModels(requireVision: true), [
      'future-general',
      'gpt-4o-mini-2024-07-18',
      'gpt-6.2-sol',
    ]);

    final textCapable = await model.availableModels(requireVision: false);
    expect(textCapable, containsAll(['gpt-4.1', 'gpt-4', 'o3-mini', 'gpt-6.2-sol']));
    expect(textCapable, isNot(contains('text-embedding-3-large')));
    expect(textCapable, isNot(contains('gpt-image-1')));
  });

  test('DeepSeek 与自定义兼容服务：回复与档案整理可选用 deepseek-chat / deepseek-reasoner，过滤专用向量与生图模型', () async {
    const vision = {
      'input_modalities': ['text', 'image'],
      'output_modalities': ['text'],
    };
    final rows = [
      {'id': 'deepseek-chat'},
      {'id': 'deepseek-reasoner'},
      {'id': 'vision-chat', 'architecture': vision},
      {
        'id': 'text-to-image',
        'input_modalities': ['text'],
        'output_modalities': ['image'],
      },
      {'id': 'visual-ocr', ...vision},
      {'id': 'omni-moderation-latest', ...vision},
      {
        'id': 'vector-embed',
        'output_modalities': ['embedding'],
      },
      {'id': 'deepseek-flash'},
    ];
    final ds = ModelService(
      {'base': ModelProvider.deepseek.base, 'key': 'test'},
      client: MockClient(
        (_) async => http.Response(jsonEncode({'data': rows}), 200),
      ),
    );
    expect(await ds.availableModels(requireVision: true), [
      'deepseek-flash',
      'vision-chat',
    ]);
    expect(await ds.availableModels(requireVision: false), [
      'deepseek-chat',
      'deepseek-flash',
      'deepseek-reasoner',
    ]);
    expect(
      configSupportsDirectVision({
        'base': ModelProvider.deepseek.base,
        'model': 'deepseek-chat',
      }),
      isFalse,
    );
  });

  test('阿里云百炼分页：requireVision 仅选 VU+TG，普通文本整理可选 qwen-plus / qwen-max', () async {
    var count = 0;
    final service = ModelService(
      {'base': ModelProvider.qwen.base, 'key': 'test'},
      client: MockClient((r) async {
        count++;
        final pageNo = int.parse(r.url.queryParameters['page_no']!);
        final rows = pageNo == 1
            ? [
                {
                  'model': 'qwen-max',
                  'capabilities': ['TG'],
                },
                {
                  'model': 'image-generator',
                  'capabilities': ['IG'],
                },
              ]
            : [
                {
                  'model': 'qwen-vl-max',
                  'capabilities': ['TG', 'VU'],
                },
              ];
        return http.Response(
          jsonEncode({
            'output': {'models': rows, 'total': 3, 'page_no': pageNo},
          }),
          200,
        );
      }),
    );
    expect(await service.availableModels(requireVision: true), ['qwen-vl-max']);
    expect(await service.availableModels(requireVision: false), [
      'qwen-max',
      'qwen-vl-max',
    ]);
    expect(count, 4);
  });

  test('Google（Gemini）规范化 models/ 前缀并排除语音合成、生图与向量模型', () async {
    final rows = [
      {'id': 'models/gemini-2.5-flash'},
      {'id': 'models/gemini-2.5-pro'},
      {'id': 'models/gemini-embedding-001'},
      {'id': 'models/imagen-3.0-generate-002'},
      {'id': 'models/gemini-2.5-flash-tts'},
    ];
    final service = ModelService(
      {'base': ModelProvider.google.base, 'key': 'gm-key'},
      client: MockClient(
        (_) async => http.Response(jsonEncode({'data': rows}), 200),
      ),
    );
    expect(await service.availableModels(requireVision: true), [
      'gemini-2.5-flash',
      'gemini-2.5-pro',
    ]);
  });
}
