"""在 Windows 本机回环地址启动本地网页版《记得 · Letterbook》，退出进程即停止服务。"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import Request, urlopen
import ipaddress
import json
import sys
import webbrowser


def _is_safe_https_target(raw_url: str) -> bool:
    """仅允许转发公网 HTTPS 模型接口，禁止访问本机回环或内网地址。"""
    try:
        parsed = urlparse(raw_url.strip())
    except ValueError:
        return False
    if parsed.scheme != "https" or not parsed.hostname:
        return False
    host = parsed.hostname.lower()
    if host in ("localhost", "::1"):
        return False
    try:
        ip = ipaddress.ip_address(host)
        if ip.is_private or ip.is_loopback or ip.is_link_local:
            return False
    except ValueError:
        pass
    return True


class PreviewHandler(SimpleHTTPRequestHandler):
    """为 React Native Web 静态产物提供本机托管与 `/__local_ai_proxy` 同源安全转发。"""

    def _handle_proxy(self, method: str):
        """在 Windows 本机 Python 进程内转发 HTTPS 请求（自动遵循系统代理，彻底规避浏览器 CORS）。"""
        target = self.headers.get("X-Letterbook-Target", "").strip()
        if not _is_safe_https_target(target):
            self.send_error(400, "Invalid target HTTPS URL")
            return

        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length > 0 else None
        headers = {
            "Accept": self.headers.get("Accept", "application/json"),
            "User-Agent": "Letterbook-LocalPreview/3.0",
        }
        if self.headers.get("Authorization"):
            headers["Authorization"] = self.headers["Authorization"]
        if self.headers.get("Content-Type") and body is not None:
            headers["Content-Type"] = self.headers["Content-Type"]

        req = Request(target, data=body, headers=headers, method=method)
        try:
            with urlopen(req, timeout=90) as resp:
                data = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.headers.get("Content-Type", "application/json"))
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except HTTPError as err:
            data = err.read()
            self.send_response(err.code)
            self.send_header("Content-Type", err.headers.get("Content-Type", "application/json"))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (OSError, URLError) as err:
            payload = json.dumps({"error": {"message": f"本机转发失败：{err}"}}).encode("utf-8")
            self.send_response(502)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

    def do_GET(self):
        if self.path.startswith("/__local_ai_proxy"):
            self._handle_proxy("GET")
            return
        return super().do_GET()

    def do_POST(self):
        if self.path.startswith("/__local_ai_proxy"):
            self._handle_proxy("POST")
            return
        self.send_error(405)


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
