part of 'services.dart';

// OpenAI /models 通常只有 ID。这些通用系列的官方模型页同时列有图文输入、文字输出与 Chat Completions。
// 更新依据：https://developers.openai.com/api/docs/models 。按完整别名匹配，不自动放行专用后缀。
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
// 专用识字、生成、音频、检索等端点可能也标记图文输入，不能仅据此认作通用对话。
final _specialistModel = RegExp(
  r'(^|[/_.:-])(ocr|embeddings?|embed|rerank(?:er)?|moderation|tts|asr|stt|'
  r'transcrib(?:e|er)|transcription|whisper|realtime|codex|deep-research|'
  r'image-(?:gen(?:eration)?|edit)|gpt-image|gpt-audio|gpt-live|computer-use|'
  r'search-preview|cyber|dall-e|sora|imagen|veo|aqa|lyria|native-audio|live|robotics)(?=$|[/_.:-])',
  caseSensitive: false,
);

/// 判断是否为 Google Gemini 通用多模态对话模型（排除已由 _specialistModel 拦截的专用型号）。
bool _isGoogleVisionChat(String id) {
  final alias = id
      .replaceFirst(RegExp(r'^(?:models|google)/'), '')
      .toLowerCase();
  // Gemini 1.5 及以上通用对话系列均原生支持图文输入与文字输出。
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

/// 只接受可以读文字和截图、并以文字对话的模型；明确的模态限制优先于型号知识。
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

  // 百炼以 VU 表示视觉理解、TG 表示文本生成，部分条目只返回能力标签。
  if (provider == ModelProvider.qwen) {
    return capabilities?.containsAll({'vu', 'tg'}) ?? false;
  }
  // 兼容网关仅凭私有别名无法判断底层模型，需有模态信息或明示的上游来源。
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
      'deepseek-flash',
      'deepseek-v4-flash',
      'deepseek-v4-flash-vision-exp',
    }.contains(id.replaceFirst(RegExp(r'^deepseek/'), ''));
  }
  return false;
}

/// 仅列出已确认支持 Batch、Chat Completions 与结构化输出的文本模型。
/// /models 返回账号可见的完整 ID；日期快照沿用相应系列的能力。
bool supportsBatchModel(String id) =>
    id != 'gpt-4o-2024-05-13' &&
    const {
      'gpt-6.2-sol',
      'gpt-6.2-astra',
      'gpt-6.1-sol',
      'gpt-6.1-terra',
      'gpt-6-sol',
      'gpt-6-astra',
      'gpt-6-luna',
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
      'gpt-4.1',
      'gpt-4.1-mini',
      'gpt-4.1-nano',
      'gpt-4o',
      'gpt-4o-mini',
      'o3',
      'o3-mini',
      'o4-mini',
      'o1',
    }.contains(id.replaceFirst(_datedSnapshot, ''));
