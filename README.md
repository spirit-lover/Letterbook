# 记得 · Letterbook

用 React Native（Expo + TypeScript）制作的私人恋爱聊天手帐与人物档案应用。iPhone 真机使用 SQLite + Keychain 本地存储，本地网页端使用 `localStorage` 持久化真实数据，全程不经过任何第三方中转服务器。

## 核心设计

1. **结构化人物活文档（手帐首页 · 柔和私密空间风）**
   像阅读一份精心排版的专属手帐与 Markdown 人物志一样，单页完整呈现关于她的一切：
   - **核心守护备忘引言**：置顶暖杏渐变卡片提醒最重要的相处初心。
   - **个人简介（Bento 档案块）**：姓名、昵称、联系方式、住址、社交账号、性格、星座/MBTI、老家、穿戴尺码、工作、技能等。
   - **喜好 / 不喜欢 / 温柔红线（双栏对照与高辨识度警示横幅）**：同一维度自动聚合（如喜欢的花、爱吃的菜、绝对不能碰的言语动作雷点及原因），雷点采用玫瑰红线横幅醒目守护。
   - **需要改进的点 & 心愿单（带原话溯源胶囊的交互式 Checklist）**：支持在首页直接勾选 `- [x]` / `- [ ]` 追踪自己需要改掉的沟通习惯、欠她的承诺以及想一起完成的心愿，并展示聊天来源胶囊。
   - **重要日子、社交圈 & 相处哄人指南**：记录纪念日、闺蜜朋友备注、哄她标准流程与情绪处理原则；健康经期与分享卡片收纳于底部折叠区。
   - 点击任意条目均可回溯关联的聊天原话气泡与完整上下文，也支持一键复制整份标准 Markdown 文档。

2. **多平台历史聊天导入与分幕提炼**
   - **微信（推荐 Moect）**：原生支持 **Moect** 导出的 `.jsonl`（大历史记录首选）与 `.json`（自动识别 `is_sender`、引用回复、合并转发与链接卡片），同时兼容 WeFlow JSON（内置 64 位长整型消息 ID 精度保护）。
   - **抖音（推荐 douyin-chat-export）**：原生支持 **ChatLab v0.0.2** `.jsonl` / `.json`（自动剥离大体积内嵌 Base64 图片，保留分享视频、语音转写与引用），同时兼容 DouyinDataReview JSON。
   - **小红书**：支持私信导出 JSON / ChatLab / 带时间戳的标准聊天 `.txt` 批量导入，以及「记一条」多张长截图连续识别补录。
   - **本地预筛与断点续传分幕引擎**：重复导入幂等去重；提炼前自动剔除纯表情包与系统噪音，按 90 分钟连续对话时间窗切分为完整「对话幕」，支持 DeepSeek、Google Gemini、阿里云百炼、OpenAI 及自定义兼容接口任意文本模型，逐幕原子落库并支持随时暂停、继续与增量只整理新原话。

3. **待确认对比工作台**
   同槽位新旧矛盾、并列追加建议或待核实说法在卡片内直接对照展示「当前档案 vs 新提炼值」与聊天原话引文，免进二级页即可一键执行「合并追加」「替换旧值」「采用入档」或「一键采用全部无冲突项」。

4. **智能回复全流程闭环**
   - **草稿防丢**：切换页签、增补参考或切回微信复制消息时完整保留当前输入、备注、截图与候选结果，仅在点击「清空本轮」时重置。
   - **自动挂载档案画像**：拟稿时自动注入她的**雷点红线**、你的**沟通改进准则**（如句尾不加老气 emoji）、**哄她流程**与**喜好忌口**，并默认附带最近对话上下文。
   - **场景模式与单条微调**：支持「智能判断 / 日常接话 / 哄她安抚 / 认真沟通 / 轻松拉扯 / 邀约安排」场景切换；若回复模型为纯文本模型（如 `deepseek-chat`），上传截图时可自动协同「截图识别」模型先识图再拟稿；生成的三条候选支持就地编辑、一键复制与按指令「微调重写」。

5. **设置与分级数据清理**
   专一仅保存她一个人的专属手帐信息（不新增或混存其他人）；统一管理各服务商 API Key 并跨功能自动复用，支持在线拉取模型目录点选或直接手动填写模型 ID，支持暖杏日间 / 可可夜读 / 跟随系统切换；内置 4 级带二次确认的安全数据清理中心（清理待确认 / 重置自动提取档案保留原话 / 清空聊天原话保留个人文档 / 清空重置整份手帐全部数据）。

## 导入兼容范围

| 文件来源 | 采用的字段与处理策略 |
|---|---|
| 微信 Moect（`.jsonl` / `.json`） | 读取 `metadata`、`server_id`、`is_sender`、`sender_wxid`、`text`、`quote`、`forward` 与 `extra.url`。自动锁定本人身份，分离引文与本人正文，展开合并转发前序摘要。 |
| 微信 WeFlow（`.json`） | 兼容 `session.accountId`、`messages`、`isSend`、`platformMessageId`、`replyToMessageId` 与链接卡片。 |
| 抖音 ChatLab v0.0.2（`.jsonl` / `.json`） | 适配 `douyin-chat-export` 标准导出，自动剥离内嵌大图 Base64，识别 `meta.ownerId`、`[分享视频]`、语音转写与 `srv_` 引用映射。 |
| 抖音 DouyinDataReview（`.json`） | 兼容 `chatConversations` 与 `chatMessages`，仅导入双人私聊。 |
| 小红书（`.json` / `.txt` / 截图） | 支持私信导出脚本 JSON 数组/对象、带日期时间头的标准聊天 TXT 文本以及「记一条」长截图连续识别。 |

## 工程与验证

```sh
npm install
npm run typecheck
npm test
```

本地网页端直接运行真实功能：

```sh
npm run web
```

或导出静态网页并启动带百炼目录同源代理的本机预览服务：

```sh
npm run export:web
python tool/preview.py dist/web
```

## iPhone 安装包

1. **编译**：在装有 Xcode、Node.js 20+ 和 CocoaPods 的 macOS 环境执行 `npm ci` 与 `bash tool/build-ios.sh`，生成 `build/ios/ipa/Letterbook-unsigned.ipa`。
2. **远程构建**：仓库内置手动触发的 `.github/workflows/ios.yml`（**Build iPhone IPA**），构建完成后下载未签名 IPA 工件。
3. **本机签名**：在 Windows 使用支持个人 Apple 账户的签名工具（如 IPAForge）签名并安装到自己的 iPhone。

## 通过 Cloudflare Tunnel 接入本地 `gemini-web2api-go`

由于《记得 · Letterbook》强制校验模型接口必须为公网纯 HTTPS 地址（同时满足 iOS ATS 与本机同源代理安全限制），可通过 **Cloudflare Tunnel** 将本地 `http://127.0.0.1:8083` 暴露为公网 HTTPS 接口，供本地 Web 端与 iPhone 真机使用：

1. **确保 Docker Desktop 已运行**（Quick Tunnel 默认以 Docker 常驻容器 `gemini-tunnel` 启动，无需额外安装 `cloudflared`，且不依赖终端窗口或会话）。
2. **启动隧道（默认免费 Quick Tunnel，无需账号和域名）**：
   ```powershell
   npm run tunnel:gemini
   ```
   - 脚本会自动检测 `gemini-web2api` 容器所在 Docker 网络并直连，以 `--restart unless-stopped` 后台常驻运行，并打印公网地址，例如 `https://<随机子域名>.trycloudflare.com/v1`。
   - 隧道已运行时再次执行 `npm run tunnel:gemini` 会直接复用并打印当前地址；如需重建更换地址可加 `-Restart`，停止容器可加 `-Stop`：
     ```powershell
     powershell -ExecutionPolicy Bypass -File tool/start-gemini-tunnel.ps1 -Restart
     powershell -ExecutionPolicy Bypass -File tool/start-gemini-tunnel.ps1 -Stop
     ```
3. **可选：升级为固定域名（Named Tunnel）**：
   - 若你拥有托管在 Cloudflare DNS 的自有域名，请安装 `cloudflared`（`winget install --id Cloudflare.cloudflared`），在 Cloudflare Zero Trust Dashboard → **Networks → Tunnels** 创建 `Cloudflared` 隧道并绑定 Public Hostname 指向 `http://127.0.0.1:8083`。
   - 复制 `.env.tunnel.example` 为 `.env.tunnel`（已加入 `.gitignore`，不会提交到仓库），填入 `GEMINI_PUBLIC_HOSTNAME` 与 `CLOUDFLARE_TUNNEL_TOKEN`，再次运行 `npm run tunnel:gemini` 即自动切换为永久固定域名模式。
4. **在 Letterbook 中配置**：
   - 打开「设置」→ 选择 **自定义 HTTPS 兼容接口**。
   - 接口基础地址填写终端打印的 `https://<隧道域名>/v1`。
   - API Key 填写你在本地 `gemini-web2api-go` 中设置的鉴权密钥（公网暴露时请务必开启强 API Key 保护）。
