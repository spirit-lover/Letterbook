import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:web/web.dart' as web;

@JS('window.sessionStorage')
external _TabStorage get _tab;

extension type _TabStorage(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
}

const _storageKey = 'letterbook.model.config';

/// 预览中的附件使用浏览器选图器，在本机解码、缩小并去除原图元数据。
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

/// 在本机解码一张图片并释放位图，避免多选时并行持有所有大图。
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

/// 标签页刷新或重进设置可以回填；关闭标签页后不长期保存密钥。
Future<String?> readModelSettings([String? feature]) async => _tab
    .getItem((feature == null ? _storageKey : '$_storageKey.$feature').toJS)
    ?.toDart;

/// 浏览器没有 iOS Keychain，凭据只进入当前预览标签页的会话存储。
Future<void> saveModelSettings(String feature, String json) async =>
    _tab.setItem('$_storageKey.$feature'.toJS, json.toJS);
