part of 'services.dart';

// OpenAI /models 通常只有 ID。这些通用系列的官方模型页同时列有图文输入、文字输出与 Chat Completions。
const _openAiVisionChat = {
  'gpt-6.2-astra',
  'gpt-6.2-sol',
  'gpt-6.1-terra',
  'gpt-6.1-sol',
  'gpt-6-astra',
  'gpt-6-sol',
  'gpt-6-luna',
  'gpt-5.6',
  'gpt-5.6-sol',
  'gpt-5.6-terra',
  'gpt-5.6-luna',
  'gpt-5.5',
  'gpt-5.4',
  'gpt-5.4-mini',
  'gpt-5.4-nano',
  'gpt-5.2',
  'gpt-5.1',
  'gpt-5',
  'gpt-5-mini',
  'gpt-5-nano',
  'chat-latest',
  'gpt-5.3-chat-latest',
  'gpt-5.2-chat-latest',
  'gpt-5.1-chat-latest',
  'gpt-5-chat-latest',
  'gpt-4.5-preview',
  'gpt-4.1',
  'gpt-4.1-mini',
  'gpt-4.1-nano',
  'gpt-4o',
  'gpt-4o-mini',
  'chatgpt-4o-latest',
  'gpt-4-turbo',
  'o1',
  'o3',
  'o4-mini',
};

final _datedSnapshot = RegExp(r'-\d{4}-\d{2}-\d{2}$');

// 专用识字、向量、生图、语音、检索等端点不能当作通用对话模型使用。
final _specialistModel = RegExp(
  r'(^|[/_.:-])(ocr|embeddings?|embed|rerank(?:er)?|moderation|tts|asr|stt|'
  r'transcrib(?:e|er)|transcription|whisper|realtime|codex|deep-research|'
  r'image-(?:gen(?:eration)?|edit)|gpt-image|gpt-audio|gpt-live|computer-use|'
  r'search-preview|cyber|dall-e|sora|imagen|veo|aqa|lyria|native-audio|live|robotics|'
  r'babbage|davinci)(?=$|[/_.:-])',
  caseSensitive: false,
);

/// 判断是否为 Google Gemini 通用多模态对话模型。
bool _isGoogleVisionChat(String id) {
  final alias = id
      .replaceFirst(RegExp(r'^(?:models|google)/'), '')
      .toLowerCase();
  return RegExp(
    r'^gemini-(?:1\.5|2(?:\.\d+)?|3(?:\.\d+)?|4(?:\.\d+)?|flash|pro|exp)',
  ).hasMatch(alias);
}

/// 将服务商不同大小写的模态列表规范化；缺少信息与明确给出的空列表分别处理。
Set<String>? _catalogTags(Object? value) => value == null
    ? null
    : value is List
    ? value.whereType<String>().map((v) => v.trim().toLowerCase()).toSet()
    : <String>{};

/// 判断目录条目是否支持多模态图文对话（用于「截图识别」功能筛选）。
bool _supportsMultimodalChat(ModelProvider? provider, Map entry, String id) {
  if (_specialistModel.hasMatch(id)) return false;
  final endpoints = _catalogTags(entry['supported_endpoints']);
  if (endpoints != null &&
      !endpoints.any(
        (s) => s == 'chat/completions' || s.endsWith('/chat/completions'),
      )) {
    return false;
  }

  final raw =
      entry['inference_metadata'] ??
      entry['architecture'] ??
      entry['modalities'];
  final details = raw is Map ? raw : const {};
  final inputs = _catalogTags(
    entry['input_modalities'] ??
        details['request_modality'] ??
        details['input_modalities'] ??
        details['input'],
  );
  final outputs = _catalogTags(
    entry['output_modalities'] ??
        details['response_modality'] ??
        details['output_modalities'] ??
        details['output'],
  );
  final capabilities = provider == ModelProvider.qwen
      ? _catalogTags(entry['capabilities'])
      : null;
  if (capabilities != null && !capabilities.contains('tg')) return false;
  if (inputs != null && !inputs.containsAll({'text', 'image'})) return false;
  if (outputs != null && !outputs.contains('text')) return false;
  if (inputs != null && outputs != null) return true;

  if (provider == ModelProvider.qwen) {
    return capabilities?.containsAll({'vu', 'tg'}) ?? false;
  }
  final custom = provider == ModelProvider.custom;
  if (provider == ModelProvider.openai ||
      (custom && (entry['owned_by'] == 'openai' || id.startsWith('openai/')))) {
    final alias = id
        .replaceFirst(RegExp(r'^openai/'), '')
        .replaceFirst(_datedSnapshot, '');
    return _openAiVisionChat.contains(alias);
  }
  if (provider == ModelProvider.google ||
      (custom &&
          (entry['owned_by'] == 'google' || id.startsWith('google/')))) {
    return _isGoogleVisionChat(id);
  }
  if (provider == ModelProvider.deepseek ||
      (custom &&
          (entry['owned_by'] == 'deepseek' || id.startsWith('deepseek/')))) {
    return const {
      'deepseek-vl2',
      'deepseek-flash',
      'deepseek-v4-flash',
      'deepseek-v4-flash-vision-exp',
    }.contains(id.replaceFirst(RegExp(r'^deepseek/'), ''));
  }
  // 含有明确 vl / vision 命名的兼容视觉对话模型允许在自定义服务中选用。
  if (custom && RegExp(r'(?:vl|vision)', caseSensitive: false).hasMatch(id)) {
    return true;
  }
  return false;
}

/// 判断目录条目是否支持通用文本对话（用于「回复助手」与「档案整理」，支持 DeepSeek、Qwen 等纯文本强模型）。
bool _supportsTextChat(ModelProvider? provider, Map entry, String id) {
  if (_specialistModel.hasMatch(id)) return false;
  final endpoints = _catalogTags(entry['supported_endpoints']);
  if (endpoints != null &&
      !endpoints.any(
        (s) => s == 'chat/completions' || s.endsWith('/chat/completions'),
      )) {
    return false;
  }

  final raw =
      entry['inference_metadata'] ??
      entry['architecture'] ??
      entry['modalities'];
  final details = raw is Map ? raw : const {};
  final inputs = _catalogTags(
    entry['input_modalities'] ??
        details['request_modality'] ??
        details['input_modalities'] ??
        details['input'],
  );
  final outputs = _catalogTags(
    entry['output_modalities'] ??
        details['response_modality'] ??
        details['output_modalities'] ??
        details['output'],
  );
  if (inputs != null && !inputs.contains('text')) return false;
  if (outputs != null && !outputs.contains('text')) return false;

  if (provider == ModelProvider.qwen) {
    final capabilities = _catalogTags(entry['capabilities']);
    if (capabilities != null) return capabilities.contains('tg');
    return true;
  }
  if (provider == ModelProvider.openai) {
    final alias = id
        .replaceFirst(RegExp(r'^openai/'), '')
        .replaceFirst(_datedSnapshot, '');
    return _openAiVisionChat.contains(alias) ||
        RegExp(r'^(?:gpt-3\.5-turbo|gpt-4|gpt-5|gpt-6|o1|o3|o4)').hasMatch(
          alias,
        );
  }
  if (provider == ModelProvider.google) {
    return _isGoogleVisionChat(id) || id.toLowerCase().startsWith('gemini-');
  }
  if (provider == ModelProvider.deepseek) {
    return id.toLowerCase().contains('deepseek');
  }
  return true;
}

/// 根据已保存的模型配置推断其是否原生支持图片直接输入；纯文本模型可借由「截图识别」协同转写。
bool configSupportsDirectVision(Doc config) {
  final base = str(config['base']);
  final id = str(config['model']).trim();
  if (id.isEmpty) return false;
  final provider = ModelProvider.fromBase(base);
  if (provider == ModelProvider.deepseek) {
    final lower = id.toLowerCase();
    return lower.contains('vl') || lower.contains('vision') || lower.contains('flash');
  }
  if (provider == ModelProvider.qwen) {
    final lower = id.toLowerCase();
    return lower.contains('vl') || lower.contains('omni') || lower.contains('qvq');
  }
  if (provider == ModelProvider.google) return _isGoogleVisionChat(id);
  if (provider == ModelProvider.openai) {
    final alias = id.replaceFirst(_datedSnapshot, '');
    return _openAiVisionChat.contains(alias);
  }
  // 自定义兼容服务默认允许尝试多模态，若上游拒绝则由 HTTP 错误处理回退。
  return true;
}
