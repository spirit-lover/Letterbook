# 记得 · Letterbook

用 Flutter 做的私人聊天手帐。iPhone 上使用 SQLite 保存人物、微信和抖音原话、分享卡片、记忆和回复草稿。初次打开输入称呼即可建档。浏览器预览使用虚构的“小禾”档案，刷新会回到示例。

## 日常使用

- **手帐**　切换「她说过／我说过」，点分类查看全部。点一条摘要，再点原话依据即可查看聊天上下文。对方消息在左，自己的消息在右，打开的原话标有「当前消息」。可以修订摘要，也可以在「待确认」对照矛盾说法。
- **原话**　选「导入」读取从 Windows 传到 iPhone「文件」的 JSON。核对会话、本人账号及人物后保存。出现多个抖音好友时，每次只导入选中的会话。已导入的消息重复选择会去重。选择「整理到手帐」后，所选原话按批发送给已配置的记忆整理模型。每批成功后即时保存，中途失败可继续整理剩余的选择。
- **记一条**　一次选择多张聊天截图，可继续追加或逐张移除。确认后按顺序逐张请求截图识别模型，显示当前张数。识别成功后点一条原话，可以改文字、改说话人、在下面补录漏识别的一条，或删除这条。全部移除后回到截图入口。失败时保留已识别的原话，重试从剩余截图开始；保存后才写入手帐。
- **回复**　可输入文字，也可一次选择或分次追加多张截图。确认后，按顺序将所选截图、人设、文字及勾选的上下文一起发给「回复助手」的模型，生成三种候选。截图仅在当前回复页暂存。网页回复使用演示候选；网页「记一条」识别截图需要已配置模型并明确确认发送。
- **设置**　在「AI 功能模型」分别为截图识别、记忆整理、回复助手选择模型厂家、填写该厂家的 API Key，点「获取并选择模型」，在账号可见的模型中搜索并选择能同时理解文字和图片、用文字对话的通用型号，再点「保存模型配置」。筛选优先使用厂家返回的模态信息，只有 ID 时参考已核对的官方型号；能力无法确认的条目不展示。三个功能均只列出通用多模态模型，可使用不同厂家的 Key。升级后各项先沿用原有全局配置，单独保存只更新当前功能。获取目录只发送认证信息。自定义服务填写兼容接口地址并使用其模型目录。iPhone 将配置保存在 Keychain；本地网页预览将配置保存在当前标签页的会话存储中，刷新可回填，回复仍使用演示数据。备份包含私人原话和草稿，密钥不进入备份。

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
