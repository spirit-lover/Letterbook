import 'package:flutter/services.dart';

const native = MethodChannel('com.personalnotes.letterbook/device');

/// 系统选图器返回按选择顺序排列的 JPEG，取消时不修改已有附件。
Future<List<Uint8List>> pickScreenshots() async =>
    await native.invokeListMethod<Uint8List>('pickChatScreenshots') ?? [];

/// 无功能名时读取旧版的钥匙串条目，供升级兼容使用。
Future<String?> readModelSettings([String? feature]) =>
    native.invokeMethod<String>(
      'readConfig',
      feature == null ? null : {'feature': feature},
    );

/// 每个功能独立写入一个钥匙串条目，更新时无需读写其他功能的密钥。
Future<void> saveModelSettings(String feature, String json) => native
    .invokeMethod<void>('writeConfig', {'feature': feature, 'value': json});
