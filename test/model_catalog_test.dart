import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:letterbook/services.dart';

/// 只用本地模拟响应检查鉴权、各厂家的目录契约及分页，不做推理调用。
void main() {
  test('OpenAI 仅取账号可见且已确认的多模态对话型号，保留快照并去重', () async {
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
      {'id': 'gpt-6.2-sol-unknown'},
      {'id': 'new-without-capabilities'},
      // 厂家明确标记不支持图片时，不可因名称命中而保留。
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
        expect(r.body, isEmpty);
        expect(r.followRedirects, isFalse);
        return http.Response(jsonEncode({'data': rows}), 200);
      }),
    );
    expect(await model.availableModels(), [
      'future-general',
      'gpt-4o-mini-2024-07-18',
      'gpt-6.2-sol',
    ]);
  });
  test('DeepSeek 和自定义服务使用实际模态及端点声明，不把专用模型当作通用对话', () async {
    const vision = {
      'input_modalities': ['text', 'image'],
      'output_modalities': ['text'],
    };
    for (final base in [
      ModelProvider.deepseek.base,
      'https://custom.example/v1/chat/completions/',
    ]) {
      final rows = [
        {'id': 'vision-chat', 'architecture': vision},
        {'id': 'unverified'},
        {
          'id': 'deepseek-v4-pro',
          'input_modalities': ['text'],
          'output_modalities': ['text'],
        },
        {
          'id': 'text-to-image',
          'input_modalities': ['text'],
          'output_modalities': ['image'],
        },
        {
          'id': 'audio-only',
          'input_modalities': ['audio'],
          'output_modalities': ['text'],
        },
        {'id': 'visual-ocr', ...vision},
        {'id': 'omni-moderation-latest', ...vision},
        {
          'id': 'vector',
          ...vision,
          'output_modalities': ['embedding'],
        },
        {
          'id': 'external-tool',
          ...vision,
          'supported_endpoints': ['/v1/responses'],
        },
        {'id': 'deepseek-flash'},
        {'id': 'openai/gpt-6.2-sol'},
      ];
      final service = ModelService(
        {'base': base, 'key': 'test'},
        client: MockClient((r) async {
          expect(r.url, modelUri(base).resolve('../models'));
          return http.Response(jsonEncode({'data': rows}), 200);
        }),
      );
      expect(await service.availableModels(), [
        if (base == ModelProvider.deepseek.base)
          'deepseek-flash'
        else
          'openai/gpt-6.2-sol',
        'vision-chat',
      ]);
    }
  });
  test('百炼首整页全被过滤仍继续分页，视觉理解加文本生成才可入选', () async {
    var count = 0;
    final service = ModelService(
      {'base': ModelProvider.qwen.base, 'key': 'test'},
      client: MockClient((r) async {
        count++;
        expect(r.url.host, 'dashscope.aliyuncs.com');
        expect(r.url.path, '/api/v1/models');
        expect(r.url.queryParameters['capabilities'], 'TG');
        expect(r.url.queryParameters['page_no'], '$count');
        final rows = count == 1
            ? [
                {
                  'model': 'qwen-text',
                  'capabilities': ['TG'],
                },
                {
                  'model': 'image-generator',
                  'capabilities': ['IG'],
                },
              ]
            : [
                {
                  'model': 'vision-general',
                  'inference_metadata': {
                    'request_modality': ['Text', 'Image', 'Video'],
                    'response_modality': ['Text'],
                  },
                },
                {
                  'model': 'flagged-general',
                  'capabilities': ['TG', 'VU'],
                },
                {
                  'model': 'inconsistent',
                  'capabilities': ['TG', 'VU'],
                  'inference_metadata': {
                    'request_modality': ['Text'],
                    'response_modality': ['Text'],
                  },
                },
                {
                  'model': 'vector-only',
                  'capabilities': ['ME'],
                  'inference_metadata': {
                    'request_modality': ['Text', 'Image'],
                    'response_modality': ['Text'],
                  },
                },
              ];
        return http.Response(
          jsonEncode({
            'output': {'models': rows, 'total': 6, 'page_no': count},
          }),
          200,
        );
      }),
    );
    expect(await service.availableModels(), [
      'flagged-general',
      'vision-general',
    ]);
    expect(count, 2);
  });
  test('认证失败、目录格式错误和空目录不会产生预设选项', () async {
    for (final response in [
      http.Response('invalid key', 401),
      http.Response('{}', 200),
      http.Response('{"data":[]}', 200),
    ]) {
      final service = ModelService({
        'base': ModelProvider.openai.base,
        'key': 'fake',
      }, client: MockClient((_) async => response));
      if (response.body.contains('"data"')) {
        expect(await service.availableModels(), isEmpty);
      } else {
        await expectLater(service.availableModels(), throwsFormatException);
      }
    }
  });
  test('Google（Gemini）规范化 models/ 前缀并只保留通用多模态对话型号', () async {
    final rows = [
      {'id': 'models/gemini-2.5-flash'},
      {'id': 'models/gemini-2.5-pro'},
      {'id': 'gemini-3-flash-preview'},
      {'id': 'models/gemini-embedding-001'},
      {'id': 'models/imagen-3.0-generate-002'},
      {'id': 'models/veo-2.0-generate-001'},
      {'id': 'models/gemini-2.5-flash-tts'},
      {'id': 'models/aqa'},
      {
        'id': 'models/gemini-2.5-text-only',
        'input_modalities': ['text'],
        'output_modalities': ['text'],
      },
    ];
    final service = ModelService(
      {'base': ModelProvider.google.base, 'key': 'gm-key'},
      client: MockClient((r) async {
        expect(r.method, 'GET');
        expect(
          r.url.toString(),
          'https://generativelanguage.googleapis.com/v1beta/openai/models',
        );
        expect(r.headers['Authorization'], 'Bearer gm-key');
        return http.Response(jsonEncode({'data': rows}), 200);
      }),
    );
    expect(await service.availableModels(), [
      'gemini-2.5-flash',
      'gemini-2.5-pro',
      'gemini-3-flash-preview',
    ]);
  });
}
