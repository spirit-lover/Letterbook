import 'package:flutter/cupertino.dart';
import 'app.dart';
import 'journal.dart';

/// 打开本机数据库后展示手帐；启动失败保留文件并提供重试。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Start());
}

class Start extends StatefulWidget {
  const Start({super.key});

  /// 保留数据库启动任务，避免重绘时重复打开。
  @override
  State<Start> createState() => _StartState();
}

class _StartState extends State<Start> {
  late Future<Journal> opening = load();

  /// 浏览器仅使用虚构演示数据，不读取设备存储。
  Future<Journal> load() async {
    final j = await Journal.open(memory: demo);
    if (demo) await seedDemo(j);
    return j;
  }

  /// 启动期间和失败时都有可见反馈。
  @override
  Widget build(BuildContext context) => FutureBuilder<Journal>(
    future: opening,
    builder: (c, s) {
      if (s.hasData) return LetterApp(s.data!);
      return CupertinoApp(
        home: CupertinoPageScaffold(
          child: Center(
            child: s.hasError
                ? CupertinoButton(
                    onPressed: () => setState(() => opening = load()),
                    child: const Text('手帐打开失败，轻点重试'),
                  )
                : const CupertinoActivityIndicator(),
          ),
        ),
      );
    },
  );
}
