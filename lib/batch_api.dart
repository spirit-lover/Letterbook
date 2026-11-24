part of 'services.dart';

/// 原话按 UTF-8 序列化大小和条数拆分；单条长原话保持完整。
int excerptBatchEnd(List<Doc> messages, int start, int limit) {
  var bytes = 0, end = start;
  while (end < messages.length && end - start < limit) {
    bytes += utf8.encode(jsonEncode(excerpt(messages[end]))).length;
    if (end > start && bytes > 6 * 1024) break;
    end++;
  }
  return end;
}

/// 固定提交时的顺序和划分，获取结果时不再按当前列表重新分组。
List<List<Doc>> organizeGroups(List<Doc> messages) {
  final groups = <List<Doc>>[];
  for (var start = 0; start < messages.length;) {
    final end = excerptBatchEnd(messages, start, 10);
    groups.add(messages.sublist(start, end));
    start = end;
  }
  return groups;
}

/// 将不合约的服务响应转为可展示的错误，避免泄露原始响应或聊天片段。
Doc decodeModelJson(String text) {
  try {
    final value = jsonDecode(text);
    if (value is Doc) return value;
  } on FormatException {
    // JSON 解析器的默认错误可能包含部分私人原文。
  }
  throw const FormatException('模型响应格式异常，未收到有效的 JSON 对象。');
}

/// 校验聊天响应信封，再解析生成文本，区分拒答、截断及空响应。
Doc decodeChatAnswer(Doc body) {
  final choices = body['choices'];
  final choice = choices is List && choices.isNotEmpty ? choices.first : null;
  if (choice is! Map) throw const FormatException('模型响应缺少候选结果。');
  if (choice['finish_reason'] == 'length') {
    throw const _ModelContentLimit('当前模型的输出达到长度上限。');
  }
  final message = choice['message'];
  if (choice['finish_reason'] == 'content_filter' ||
      (message is Map && str(message['refusal']).isNotEmpty)) {
    throw const FormatException('模型拒绝了本批内容，原话已保留。');
  }
  final raw = message is Map ? message['content'] : null;
  if (raw is! String || raw.trim().isEmpty) {
    throw const FormatException('模型返回了空内容，原话已保留。');
  }
  return decodeModelJson(
    raw
        .trim()
        .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), ''),
  );
}

/// HTTP 状态保留用于恢复文件清理与区分确定拒绝和受理结果未知。
class BatchHttpError extends FormatException {
  BatchHttpError(this.status, this.code)
    : super(batchErrorMessage(status, code));
  final int status;
  final Object? code;

  /// 限流和暂时的网关故障稍后可查询，账户额度不足需修改配置。
  bool get retryable =>
      (status == 429 && code != 'insufficient_quota') ||
      status >= 500 ||
      status == 408;
}

/// 网络层暂时不可达时可安全重试已受理任务的查询。
class BatchConnectionError extends FormatException {
  const BatchConnectionError(super.message);
}

/// 把已知错误归因为可执行的提示，不展示服务端返回的原文。
String batchErrorMessage(int status, Object? code) {
  final reason = switch (code) {
    'insufficient_quota' => '项目额度不足，请检查 API 账单。',
    'model_not_found' => '所选模型不可用或当前项目没有权限。',
    'batch_expired' => '处理窗口已到期。',
    'token_limit_exceeded' || 'enqueued_token_limit_exceeded' => '超出项目批处理排队额度。',
    _ => switch (status) {
      401 || 403 => '请检查批处理模型的 API Key 和项目权限。',
      404 => '当前项目中找不到任务或文件，请核对批处理密钥。',
      429 => '请求受限，请稍后继续。',
      413 => '上传文件超出服务限制。',
      >= 500 => 'OpenAI 服务暂时不可用，请稍后继续。',
      _ => '请核对批处理配置或稍后继续。',
    },
  };
  return status > 0 ? 'OpenAI 返回 HTTP $status，$reason' : reason;
}

/// 只访问官方 Batch 与 Files 端点，所有请求使用当前批处理配置的凭据。
class BatchApi {
  BatchApi(this.model);
  final ModelService model;

  /// 发送固定域名的请求并分类 HTTP、网络、超时错误。
  Future<String> _send(http.BaseRequest request) async {
    if (ModelProvider.fromBase(str(model.config['base'])) !=
            ModelProvider.openai ||
        str(model.config['key']).isEmpty) {
      throw const FormatException('请在「批处理模型」保存 OpenAI 官方模型和 API Key。');
    }
    request.followRedirects = false;
    request.headers['Authorization'] = 'Bearer ${model.config['key']}';
    final client = model.client ?? http.Client();
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(minutes: 2));
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (response.statusCode >= 200 && response.statusCode < 300) return body;
      Object? code;
      try {
        final error = decodeModelJson(body)['error'];
        if (error is Map) code = error['code'];
      } on FormatException {
        // 网关有时只返回状态或 HTML。
      }
      throw BatchHttpError(response.statusCode, code);
    } on TimeoutException {
      throw const BatchConnectionError('连接 OpenAI 超时，整理进度已保留。');
    } on http.ClientException {
      throw const BatchConnectionError('无法连接 OpenAI，整理进度已保留。');
    } finally {
      if (model.client == null) client.close();
    }
  }

  /// 上传 JSONL 并设置文件到期时间，覆盖上传成功但手机未收到回执的情况。
  Future<String> upload(String attempt, String jsonl) async {
    final request =
        http.MultipartRequest('POST', Uri.https('api.openai.com', '/v1/files'))
          ..fields.addAll({
            'purpose': 'batch',
            'expires_after[anchor]': 'created_at',
            'expires_after[seconds]': '2592000',
          })
          ..files.add(
            http.MultipartFile.fromBytes(
              'file',
              utf8.encode(jsonl),
              filename: '$attempt.jsonl',
            ),
          );
    return _id(decodeModelJson(await _send(request)));
  }

  /// 已取得的远端 ID 才能写入检查点。
  String _id(Doc response) {
    final id = response['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('OpenAI 回执缺少任务或文件 ID。');
    }
    return id;
  }

  /// 远端受理之后，模型处理由 OpenAI 在 24 小时窗口内运行。
  Future<String> create(String input, String attempt) async {
    final request =
        http.Request('POST', Uri.https('api.openai.com', '/v1/batches'))
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode({
            'input_file_id': input,
            'endpoint': '/v1/chat/completions',
            'completion_window': '24h',
            'metadata': {'letterbook_attempt': attempt},
          });
    return _id(decodeModelJson(await _send(request)));
  }

  /// 创建回执丢失时分页寻找同一输入文件和提交标识，避免重复计费。
  Future<String?> find(String input, String attempt) async {
    String? after;
    while (true) {
      final page = decodeModelJson(
        await _send(
          http.Request(
            'GET',
            Uri.https('api.openai.com', '/v1/batches', {
              'limit': '100',
              'after': ?after,
            }),
          ),
        ),
      );
      final data = page['data'];
      if (data is! List) throw const FormatException('OpenAI 未返回可核对的任务列表。');
      for (final job in data.whereType<Doc>()) {
        final metadata = job['metadata'];
        if (job['input_file_id'] == input &&
            metadata is Map &&
            metadata['letterbook_attempt'] == attempt) {
          return _id(job);
        }
      }
      if (page['has_more'] == false) return null;
      final next = page['last_id'];
      if (next is! String || next.isEmpty || next == after) {
        throw const FormatException('OpenAI 任务列表分页异常。');
      }
      after = next;
    }
  }

  /// 查询远端真实处理数量以及终态结果文件。
  Future<Doc> status(String id) async => decodeModelJson(
    await _send(
      http.Request(
        'GET',
        Uri.https('api.openai.com', '/v1/batches/${Uri.encodeComponent(id)}'),
      ),
    ),
  );

  /// 获取输出或错误文件，以原始行的 custom_id 关联请求。
  Future<({List<Doc> rows, bool malformed})> results(String id) async {
    final body = await _send(
      http.Request(
        'GET',
        Uri.https(
          'api.openai.com',
          '/v1/files/${Uri.encodeComponent(id)}/content',
        ),
      ),
    );
    final rows = <Doc>[];
    var malformed = false;
    for (final line in const LineSplitter().convert(body)) {
      if (line.trim().isEmpty) continue;
      try {
        rows.add(decodeModelJson(line));
      } on FormatException {
        // 坏行无可靠来源，交给未完成批次重试，其他行仍可独立入账。
        malformed = true;
      }
    }
    return (rows: rows, malformed: malformed);
  }

  /// 仅清理本任务明确记录的文件；远端已删除或到期视为完成。
  Future<void> deleteFile(String id) async {
    try {
      await _send(
        http.Request(
          'DELETE',
          Uri.https('api.openai.com', '/v1/files/${Uri.encodeComponent(id)}'),
        ),
      );
    } on BatchHttpError catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}
