const { getDefaultConfig } = require('expo/metro-config');
const http = require('http');
const https = require('https');
const tls = require('tls');
const { execSync } = require('child_process');

const config = getDefaultConfig(__dirname);

let cachedWinProxy;
let cachedWinProxyAt = 0;

/**
 * 校验本地代理转发目标地址，仅允许公网 HTTPS 域名，禁止访问本机回环或内网私网地址。
 */
function parseSafeHttpsTarget(rawUrl) {
  if (!rawUrl || typeof rawUrl !== 'string') return null;
  let parsed;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    return null;
  }
  if (parsed.protocol !== 'https:' || !parsed.hostname) return null;
  const host = parsed.hostname.toLowerCase();
  if (
    host === 'localhost' ||
    host === '::1' ||
    host === '[::1]' ||
    /^127\./.test(host) ||
    /^10\./.test(host) ||
    /^192\.168\./.test(host) ||
    /^169\.254\./.test(host) ||
    /^172\.(1[6-9]|2\d|3[0-1])\./.test(host)
  ) {
    return null;
  }
  return parsed;
}

/**
 * 读取环境变量或 Windows 系统注册表中的本机 HTTP 代理配置，便于 Web 版在本机访问海外模型接口（如 Gemini/OpenAI）。
 */
function resolveLocalSystemProxy() {
  const envProxy =
    process.env.HTTPS_PROXY ||
    process.env.https_proxy ||
    process.env.HTTP_PROXY ||
    process.env.http_proxy;
  if (envProxy) {
    try {
      const u = new URL(envProxy.includes('://') ? envProxy : `http://${envProxy}`);
      return { host: u.hostname, port: Number(u.port || 80) };
    } catch {
      return null;
    }
  }

  if (process.platform !== 'win32') return null;
  const now = Date.now();
  if (cachedWinProxy !== undefined && now - cachedWinProxyAt < 15_000) {
    return cachedWinProxy;
  }

  try {
    const out = execSync(
      'reg query "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings" /v ProxyEnable',
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
    );
    if (!/ProxyEnable\s+REG_DWORD\s+0x1/i.test(out)) {
      cachedWinProxy = null;
      cachedWinProxyAt = now;
      return null;
    }
    const srvOut = execSync(
      'reg query "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings" /v ProxyServer',
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
    );
    const match = srvOut.match(/ProxyServer\s+REG_SZ\s+([^\r\n]+)/i);
    if (!match) {
      cachedWinProxy = null;
      cachedWinProxyAt = now;
      return null;
    }
    const rawSrv = match[1].trim();
    // 兼容 "https=127.0.0.1:7890;http=..." 或直接 "127.0.0.1:7890" 格式。
    const httpsPart = rawSrv.includes('=')
      ? (rawSrv.split(';').find((p) => p.trim().startsWith('https=')) ||
          rawSrv.split(';')[0])
          .split('=')[1]
      : rawSrv;
    const u = new URL(
      httpsPart.includes('://') ? httpsPart : `http://${httpsPart}`,
    );
    cachedWinProxy = { host: u.hostname, port: Number(u.port || 80) };
    cachedWinProxyAt = now;
    return cachedWinProxy;
  } catch {
    cachedWinProxy = null;
    cachedWinProxyAt = now;
    return null;
  }
}

/**
 * 通过本机 Node 进程向公网 HTTPS 模型服务发起请求（可选走本机系统 HTTP CONNECT 隧道），完全规避浏览器 CORS 限制。
 */
function forwardHttpsRequest({ targetUrl, method, headers, bodyBuffer, useProxy }) {
  return new Promise((resolve, reject) => {
    const port = Number(targetUrl.port || 443);
    const pathWithQuery = `${targetUrl.pathname}${targetUrl.search}`;

    const sendOverOptions = (extraOptions) => {
      const req = https.request(
        {
          hostname: targetUrl.hostname,
          port,
          path: pathWithQuery,
          method,
          headers,
          timeout: 90_000,
          ...extraOptions,
        },
        (upstream) => {
          const chunks = [];
          upstream.on('data', (c) => chunks.push(c));
          upstream.on('end', () => {
            resolve({
              statusCode: upstream.statusCode || 502,
              contentType: upstream.headers['content-type'] || 'application/json',
              body: Buffer.concat(chunks),
            });
          });
        },
      );
      req.on('timeout', () => {
        req.destroy(new Error('Upstream timeout'));
      });
      req.on('error', reject);
      if (bodyBuffer && bodyBuffer.length > 0 && method !== 'GET' && method !== 'HEAD') {
        req.write(bodyBuffer);
      }
      req.end();
    };

    if (!useProxy) {
      sendOverOptions({});
      return;
    }

    const proxyReq = http.request({
      host: useProxy.host,
      port: useProxy.port,
      method: 'CONNECT',
      path: `${targetUrl.hostname}:${port}`,
      timeout: 15_000,
    });
    proxyReq.on('connect', (proxyRes, socket) => {
      if (proxyRes.statusCode !== 200) {
        socket.destroy();
        reject(new Error(`Proxy CONNECT HTTP ${proxyRes.statusCode}`));
        return;
      }
      const tlsSocket = tls.connect({
        socket,
        servername: targetUrl.hostname,
      });
      sendOverOptions({
        createConnection: () => tlsSocket,
      });
    });
    proxyReq.on('timeout', () => proxyReq.destroy(new Error('Proxy timeout')));
    proxyReq.on('error', reject);
    proxyReq.end();
  });
}

/**
 * 为本地 `npm run web` 开发服务器注入仅限本机同源调用的 `/__local_ai_proxy` 中间件，
 * 彻底解决浏览器端访问 DeepSeek / 阿里云百炼 / OpenAI / Gemini / 自定义接口时的 CORS 跨域拦截问题。
 */
config.server = {
  ...config.server,
  enhanceMiddleware: (metroMiddleware) => {
    return (req, res, next) => {
      if (!req.url || !req.url.startsWith('/__local_ai_proxy')) {
        return metroMiddleware(req, res, next);
      }

      if (req.method === 'OPTIONS') {
        res.statusCode = 204;
        res.setHeader('Access-Control-Allow-Origin', req.headers.origin || '*');
        res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
        res.setHeader(
          'Access-Control-Allow-Headers',
          'Authorization, Content-Type, Accept, X-Letterbook-Target',
        );
        res.end();
        return;
      }

      const targetHeader = req.headers['x-letterbook-target'];
      const targetUrl = parseSafeHttpsTarget(
        Array.isArray(targetHeader) ? targetHeader[0] : targetHeader,
      );
      if (!targetUrl) {
        res.statusCode = 400;
        res.setHeader('Content-Type', 'application/json; charset=utf-8');
        res.end(
          JSON.stringify({
            error: { message: '无效的目标 HTTPS 模型地址。' },
          }),
        );
        return;
      }

      const chunks = [];
      req.on('data', (chunk) => chunks.push(chunk));
      req.on('end', async () => {
        const bodyBuffer = Buffer.concat(chunks);
        const forwardHeaders = {
          Accept: req.headers.accept || 'application/json',
          'User-Agent': 'Letterbook-LocalWeb/3.0',
        };
        if (req.headers.authorization) {
          forwardHeaders.Authorization = req.headers.authorization;
        }
        if (req.headers['content-type'] && bodyBuffer.length > 0) {
          forwardHeaders['Content-Type'] = req.headers['content-type'];
          forwardHeaders['Content-Length'] = String(bodyBuffer.length);
        }

        const proxyCfg = resolveLocalSystemProxy();
        try {
          let result;
          if (proxyCfg) {
            try {
              result = await forwardHttpsRequest({
                targetUrl,
                method: req.method || 'GET',
                headers: forwardHeaders,
                bodyBuffer,
                useProxy: proxyCfg,
              });
            } catch {
              // 若系统代理不可达则回退直连（兼容国内直连接口）。
              result = await forwardHttpsRequest({
                targetUrl,
                method: req.method || 'GET',
                headers: forwardHeaders,
                bodyBuffer,
                useProxy: null,
              });
            }
          } else {
            result = await forwardHttpsRequest({
              targetUrl,
              method: req.method || 'GET',
              headers: forwardHeaders,
              bodyBuffer,
              useProxy: null,
            });
          }

          res.statusCode = result.statusCode;
          res.setHeader('Content-Type', result.contentType);
          res.setHeader('Cache-Control', 'no-store');
          res.end(result.body);
        } catch (err) {
          res.statusCode = 502;
          res.setHeader('Content-Type', 'application/json; charset=utf-8');
          res.end(
            JSON.stringify({
              error: {
                message: `本机转发连接上游失败：${err && err.message ? err.message : '网络错误'}`,
              },
            }),
          );
        }
      });
    };
  },
};

module.exports = config;
