import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:web/web.dart' as web;

@JS('window.localStorage')
external _WebStorage get _local;

@JS('window.sessionStorage')
external _WebStorage get _session;

extension type _WebStorage(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
  external void removeItem(JSString key);
}

const _storageKey = 'letterbook.model.config';
const _journalSnapshotKey = 'letterbook.journal.v3';

/// 选中的导出文件包含文件名与文本正文。
typedef PickedExportFile = ({String name, String content});

/// 浏览器中使用系统文件选择框选图，在本机解码、等比缩放并去除原图元数据。
Future<List<Uint8List>> pickScreenshots() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = true
    ..accept = 'image/jpeg,image/png,image/webp';
  final selection = Completer<List<web.File>>();
  input.addEventListener(
    'change',
    ((web.Event _) {
      final files = input.files;
      selection.complete([
        if (files != null)
          for (var i = 0; i < files.length; i++) files.item(i)!,
      ]);
    }).toJS,
  );
  input.addEventListener(
    'cancel',
    ((web.Event _) {
      selection.complete([]);
    }).toJS,
  );
  input.click();
  return [for (final file in await selection.future) await _asJpeg(file)];
}

/// 浏览器弹出文件选择器读取本地导出的微信 Moect / 抖音 ChatLab / 小红书 JSON、JSONL 或 TXT 文件。
Future<PickedExportFile?> pickExportFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = false
    ..accept = '.json,.jsonl,.txt,application/json,text/plain';
  final selection = Completer<web.File?>();
  input.addEventListener(
    'change',
    ((web.Event _) {
      final files = input.files;
      selection.complete(
        files != null && files.length > 0 ? files.item(0) : null,
      );
    }).toJS,
  );
  input.addEventListener(
    'cancel',
    ((web.Event _) {
      selection.complete(null);
    }).toJS,
  );
  input.click();
  final file = await selection.future;
  if (file == null) return null;
  final text = (await file.text().toDart).toDart;
  return (name: file.name, content: text);
}

/// 在本机解码一张图片并立即释放位图，避免多选时并行持有所有大图。
Future<Uint8List> _asJpeg(web.File file) async {
  final bitmap = await web.window.createImageBitmap(file).toDart;
  try {
    final scale = math.min(1.0, 3200 / math.max(bitmap.width, bitmap.height));
    final canvas = web.HTMLCanvasElement()
      ..width = math.max(1, (bitmap.width * scale).round())
      ..height = math.max(1, (bitmap.height * scale).round());
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    return UriData.parse(
      canvas.toDataURL('image/jpeg', 0.92.toJS),
    ).contentAsBytes();
  } finally {
    bitmap.close();
  }
}

/// 优先读取 localStorage 配置，兼容旧版保存在 sessionStorage 中的本标签页配置。
Future<String?> readModelSettings([String? feature]) async {
  final k = (feature == null ? _storageKey : '$_storageKey.$feature').toJS;
  return (_local.getItem(k) ?? _session.getItem(k))?.toDart;
}

/// 将模型配置保存在本地浏览器存储中，重开本地预览无需每次重填。
Future<void> saveModelSettings(String feature, String json) async {
  final k = '$_storageKey.$feature'.toJS;
  if (json.isEmpty) {
    _local.removeItem(k);
    _session.removeItem(k);
  } else {
    _local.setItem(k, json.toJS);
  }
}

/// 清除本地浏览器中保存的模型凭据。
Future<void> clearAllModelSettings() async {
  for (final suffix in [
    '',
    '.screenshot',
    '.memory',
    '.reply',
    '.batch',
    '.provider.openai',
    '.provider.google',
    '.provider.deepseek',
    '.provider.qwen',
    '.provider.custom',
  ]) {
    _local.removeItem('$_storageKey$suffix'.toJS);
    _session.removeItem('$_storageKey$suffix'.toJS);
  }
}

/// Web 真实模式下从 localStorage 恢复手帐状态快照。
Future<String?> readWebJournalSnapshot() async =>
    _local.getItem(_journalSnapshotKey.toJS)?.toDart;

/// Web 真实模式下持久化手帐状态快照；清空时移除键。
Future<void> saveWebJournalSnapshot(String json) async {
  if (json.isEmpty) {
    _local.removeItem(_journalSnapshotKey.toJS);
  } else {
    try {
      _local.setItem(_journalSnapshotKey.toJS, json.toJS);
    } catch (_) {
      // 超出浏览器单域配额时保留内存态运行，避免阻断当次操作。
    }
  }
}
