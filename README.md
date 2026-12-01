# 记得 · Letterbook

用 Flutter 做的私人聊天手帐。iPhone 上使用 SQLite 保存人物、微信和抖音原话、分享卡片、记忆和回复草稿。初次打开输入称呼即可建档。浏览器预览使用虚构的“小禾”档案，刷新会回到示例。

## 日常使用

自动整理会保留所有聊天原话。同一人跨天重复表达同一个明确事实时，手帐只留一条记忆，点开可查看最新一次原话。累、困、饿等一般感受只留在聊天中。经期、疾病和明确症状按次记录，保留原话中明确的开始日期；同一次的后续提及更新依据。前后说法冲突、归属不清或无法确定是否为同一次事件时，进入「待确认」。

「待确认」按手帐分类分组，包含当前人物档案中双方的说法。点「选择」可逐条勾选或全选一组，再批量采用或忽略。互斥的说法需选定一条。健康记录可在详情中作为独立的一次采用，也可归入已有事件。升级和恢复旧备份时，应用在本机整理可辨认的自动记录，保留手工记录、人工决定和聊天原话。

- **手帐**　切换「她说过／我说过」，点分类查看全部。点原话依据或「原话」中的消息，会打开对应会话的聊天历史并定位到该条原话。对方消息在左，自己的消息在右，上下滚动即可查看前后记录。点气泡可在当前页选中消息，再整理或回复。可以修订摘要，也可以在「待确认」对照矛盾说法。
- **原话**　选「导入」读取从 Windows 传到 iPhone「文件」的 JSON。核对会话、本人账号及人物后保存。出现多个抖音好友时，每次只导入选中的会话。已导入的消息重复选择会去重。选择「整理到手帐」后，确认页会显示当前批处理模型、条数和处理方式。一批（最多 10 条、约 6 KB）走即时整理。多批会上传所选原话至 OpenAI Batch。看到「OpenAI 已受理」即可关闭 App，处理窗口为 24 小时。重新打开手帐会自动取回进度与结果，部分过期或失败时可只重试剩余原话。模型使用费用计入当前配置的 OpenAI 项目。
- **记一条**　一次选择多张聊天截图，可继续追加或逐张移除。确认后按顺序逐张请求截图识别模型，显示当前张数。识别成功后点一条原话，可以改文字、改说话人、在下面补录漏识别的一条，或删除这条。全部移除后回到截图入口。失败时保留已识别的原话，重试从剩余截图开始；保存后才写入手帐。网页「记一条」识别截图需要已配置模型并明确确认发送。
- **图片预览**　在「记一条」或「回复」点截图缩略图即可查看大图，双指缩放后可拖动查看细节。手帐中有图片的分享封面也支持预览。
- **回复**　粘贴对方原话或添加截图。在「给 AI 的备注（选填）」中可补充来龙去脉、希望的语气或应避开的话题。在「本次参考」可跨会话搜索并勾选原话。生成时，模型会一起参考上述内容和当前人设。三条候选可就地编辑或复制。进入回复页默认不聚焦输入框；切换页签、进入其他页面或将应用切到后台，输入框内容、备注、截图和候选即清空，仅按人物保留人设和参考勾选项。网页回复使用固定演示候选。
- **设置**　在「服务商 API Key」可统一管理 OpenAI、Google（Gemini）、DeepSeek、阿里云百炼及自定义兼容服务的 API Key；在「AI 功能模型」中分别为截图识别、回复助手与整理到手帐选择服务商与型号，已保存的服务商 Key 会自动复用。筛选优先使用厂家返回的模态信息，只有 ID 时参考已核对的官方型号；能力无法确认的条目不展示。「整理到手帐」固定使用 OpenAI 文字批处理模型。获取目录只发送认证信息。iPhone 将配置保存在 Keychain；本地网页预览将配置保存在当前标签页的会话存储中，刷新可回填，回复仍使用演示数据。整理结果入账并记录失败批次后，应用会删除该任务的远端文件。

## 导入兼容范围

| 文件来源 | 采用的字段和限制 |
|---|---|
| WeFlow 普通 JSON | 读取 `session.accountId`、`messages`、`isSend`、`senderUsername`、`platformMessageId`、`replyToMessageId` 和链接卡片字段。优先使用平台 ID。缺少 ID 时用会话、发送人、时间、内容及同批重复顺序定位。WeFlow 拼接的引文保留供阅读，AI 只归纳回复者自己写的部分。 |
| DouyinDataReview | 读取顶层 `chatConversations` 与 `chatMessages`，选择单聊后导入。分享保留现有标题、链接和封面 URL。仅有时间相邻的留言由用户手动关联。群正文、缺少必要身份的消息不作为双人发言导入。 |
| 小红书 | 在「记一条」选择小红书来源并识别聊天截图。 |

两种导入器均按公开导出源码对照编写。测试样本为虚构数据，导入日期范围取决于你在 Windows 上实际导出的记录。没有平台 ID 且同一秒内容完全相同的消息，截取不同子集时可能无法唯一对应。缩略图和外链取决于上游服务，文字记录保存在本机。浏览器演示中的视频卡片是虚构卡片。

[WeFlow JSON 导出代码](https://github.com/hicccc77/WeFlow/blob/91adcfdbb24e8e147d8332440b8c6ac899ad2abf/electron/services/export/formatters/JsonFormatter.ts) · [DouyinDataReview 导出代码](https://github.com/ZhangYukwiver/DouyinDataReview/blob/997a1010dd62d064d7a41173dc08b0e895b9ff2d/collector/dataExport.mjs)

## 工程与验证

工程锁定 Flutter 3.38.9，Dart 3.10，iOS 最低版本 14。三个页签和演示共用 Flutter Cupertino 页面。SQLite 的本机数据、识别与模型接口、导入解析分别位于 `lib/journal.dart`、`ios/Runner/AppDelegate.swift`、`lib/services.dart` 与 `lib/domain.dart`。正式 iPhone 构建默认使用空档案和真实设置。模型兼容 Chat Completions 的文本响应。

```sh
flutter pub get
flutter analyze
flutter test --dart-define=DEMO=true
```

在 Windows 上打开已编译预览，完整解压 Windows 预览包并双击「打开手帐.cmd」。本机须有 Python 3，服务只绑定本机回环地址。源码也可以直接运行 `flutter run -d chrome`。发布预览的命令如下。

```sh
flutter build web --release --no-web-resources-cdn --pwa-strategy=none
python tool/preview.py build/web
```

默认测试使用内存或临时 SQLite 以及模拟的 HTTPS 响应。已经安全配置本机测试环境变量 `OPENAI_API_KEY` 后，可单独运行以下真实接口测试。它会发出两次请求，全部使用虚构的茶饮喜好和会议消息。可选环境变量为 `LETTERBOOK_MODEL` 和 `LETTERBOOK_API_BASE`。测试密钥不要放进源码、备份、工件或仓库。

```sh
flutter test tool/model_smoke_test.dart
```

## iPhone 安装包

1. **编译。** 在装有 Xcode、Flutter 3.38.9 和 CocoaPods 的 macOS 环境，进入工程根目录，执行 `flutter pub get` 和 `bash tool/build-ios.sh`。产物路径为 `build/ios/ipa/Letterbook-unsigned.ipa`。脚本检查 Runner、Flutter.framework、App.framework 和压缩包完整性。
2. **远程构建入口。** 工程自带可手动触发的 `.github/workflows/ios.yml`。如果以后使用 GitHub 私有仓库，需将本工程内容置于仓库根目录，启用 Actions，手动运行 **Build iPhone IPA**。下载工件并解压其中的未签名 IPA。macOS runner 是否收费取决于账号额度。
3. **Windows 本机签名。** 使用支持免费个人账户及保存已签名 IPA 的 Windows 签名工具。连接并信任自己的 iPhone，按工具提示使用自己的普通 Apple 账户登录并选择目标设备。例如 IPAForge 的 Preload 提供 **Save signed .ipa instead** 选项。签名后保留生成的文件，在同一设备安装，按 iOS 提示开启开发者模式并信任开发者。第三方工具和具体 iOS 版本需要真机核验。
4. **验收。** 从桌面独立启动 App，创建人物，记一条原话，退出重开。验证本机截图识别、文件导入、真实模型请求及备份恢复。用同一签名身份和应用标识在有效期内覆盖续签，再核对旧数据。避免通过卸载应用续签，卸载前应导出备份。

Apple 免费 Personal Team 的设备描述文件有效期为 7 天。预览包或源码包无法直接装到 iPhone。此工程未内置证书、私钥或描述文件。[Apple 账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) · [IPAForge 发布说明](https://github.com/IPAForge/ipaforge/releases) · [Flutter iOS 构建](https://docs.flutter.dev/deployment/ios)

## 本次验证

2026-11-20 在 Windows 上完成静态分析、17 项自动化测试和 Flutter Web Release 构建。通过独立的真实 OpenAI API 测试验证了 `gpt-4.1-mini` 的事实提取与原话关联，以及三条不同的回复草稿。测试走应用使用的模型客户端，全部内容为虚构样本。Chrome 在 375 × 812 的窗口打开了打包后的预览，验证了说话人切换、换人设、回复生成和分享筛选；同时检查了浅色和深色呈现。

iOS 原生部分只进行了 Swift 语法、plist 及图标检查。当前没有 macOS 构建机、已授权的私有 CI 或连接的目标 iPhone，尚未编译 Runner、生成已签名 IPA 或完成真机验收。真实个人导出文件仍需要与上述兼容范围核对。

## 字体

iPhone 使用系统字体。网页预览附带 Noto Sans SC 中文字体子集，遵循 SIL Open Font License 1.1，见 `web/fonts/OFL.txt`。
