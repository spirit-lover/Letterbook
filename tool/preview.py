"""在 Windows 上仅用回环地址预览虚构手帐；退出进程即停止服务。"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
import webbrowser


class PreviewHandler(SimpleHTTPRequestHandler):
    """为 Flutter 的字体子集请求提供随包附带的中文字体。"""

    def translate_path(self, path):
        """未单独打包的中文子集使用本地的同字族字体。"""
        resolved = Path(super().translate_path(path))
        if not resolved.is_file() and path.startswith("/fonts/fallback/notosanssc/") and resolved.suffix == ".woff2":
            return str(Path(self.directory) / "fonts/fallback/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2")
        return str(resolved)


def main():
    """在空闲本地端口打开预览，无需登录或联网。"""
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parent / "site"
    if not (root / "main.dart.js").is_file():
        raise SystemExit("未找到编译后的预览文件，请完整解压预览包。")
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(PreviewHandler, directory=str(root))) as server:
        url = f"http://127.0.0.1:{server.server_port}/"
        print(f"手帐演示已打开 {url}\n关闭此窗口即可停止。", flush=True)
        webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()

