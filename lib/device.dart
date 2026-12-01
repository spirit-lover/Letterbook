import 'package:flutter/services.dart';

const native = MethodChannel('com.personalnotes.letterbook/device');

/// 选中的导出文件包含文件名与已剥离超长内嵌媒体的文本正文。
typedef PickedExportFile = ({String name, String content});

/// 系统选图器返回按选择顺序排列的 JPEG，取消时不修改已有附件。
Future<List<Uint8List>> pickScreenshots() async =>
    await native.invokeListMethod<Uint8List>('pickChatScreenshots') ?? [];

/// 调用原生文档选择器读取 JSON / JSONL / TXT 聊天导出文件；兼容旧测试仅返回字符串的替身。
Future<PickedExportFile?> pickExportFile() async {
  final res = await native.invokeMethod<Object?>('pickJSON');
  if (res == null) return null;
  if (res is String) return (name: '', content: res);
  if (res is Map) {
    return (
      name: res['name']?.toString() ?? '',
      content: res['content']?.toString() ?? '',
    );
  }
  return null;
}

/// 无功能名时读取旧版的钥匙串条目，供升级兼容使用。
Future<String?> readModelSettings([String? feature]) =>
    native.invokeMethod<String>(
      'readConfig',
      feature == null ? null : {'feature': feature},
    );

/// 每个功能或服务商独立写入一个钥匙串条目，更新时无需读写其他密钥。
Future<void> saveModelSettings(String feature, String json) => native
    .invokeMethod<void>('writeConfig', {'feature': feature, 'value': json});

/// 清空本机保存的全部模型与服务商凭据（仅在用户于清理中心明确勾选时调用）。
Future<void> clearAllModelSettings() async {
  try {
    await native.invokeMethod<void>('clearConfigs');
  } on MissingPluginException {
    // 测试环境未注册清理通道时由上层逐槽位覆写空串兜底。
  }
}

/// 原生端使用 SQLite 持久化，无需读写浏览器本地快照。
Future<String?> readWebJournalSnapshot() async => null;

/// 原生端使用 SQLite 持久化，无需写入浏览器本地快照。
Future<void> saveWebJournalSnapshot(String json) async {}
