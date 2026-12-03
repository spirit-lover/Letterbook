"""在 Windows 本机回环地址启动本地网页版《记得 · Letterbook》，退出进程即停止服务。"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from http.client import HTTPException, HTTPSConnection
from pathlib import Path
import re
import sys
import webbrowser


class PreviewHandler(SimpleHTTPRequestHandler):
    """为 React Native Web 静态产物提供本机托管与阿里云百炼模型目录同源转发。"""

    def do_GET(self):
        """百炼目录不接受浏览器直接跨域请求；仅转发固定主机的目录和整数页码。"""
        page = re.fullmatch(r"/letterbook-catalog/bailian/([1-9][0-9]*)", self.path)
        if not page:
            return super().do_GET()
        key = self.headers.get("Authorization", "")
        if not key.startswith("Bearer "):
            self.send_error(401)
            return
        conn = HTTPSConnection("dashscope.aliyuncs.com", timeout=15)
        try:
            path = f"/api/v1/models?page_no={page[1]}&page_size=100&capabilities=TG"
            conn.request("GET", path, headers={"Authorization": key, "Accept": "application/json"})
            response = conn.getresponse()
            data = response.read()
            self.send_response(response.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (OSError, HTTPException):
            self.send_error(502)
        finally:
            conn.close()


def main():
    """在空闲本机回环端口打开《记得》网页端。"""
    default_root = Path(__file__).resolve().parent.parent / "dist" / "web"
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else default_root
    if not (root / "index.html").is_file():
        raise SystemExit("未找到编译后的网页目录，请先运行 npm run export:web 或直接运行 npm run web。")
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(PreviewHandler, directory=str(root))) as server:
        url = f"http://127.0.0.1:{server.server_port}/"
        print(f"《记得》本机页面已打开：{url}\n关闭此窗口即可停止服务。", flush=True)
        webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
