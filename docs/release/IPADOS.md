# 漫笺 iPhone 与 iPad 通用包发行

一份通用 IPA 可用于 iOS 15 或 iPadOS 15 及以上的 arm64 真机。两个设备家族共用 `apps/comicnotes/pubspec.yaml` 中的版本和构建号，保留既有应用标识 `com.manjian.preview.ipad`。

## 构建与核对

在 macOS 上准备 Xcode 和仓库锁定的 Flutter 3.44.9。从已提交、工作区干净的仓库根目录运行下面的命令。输出路径须指向新文件。

```sh
flutter pub get
version=$(awk '/^version:/ {print $2}' apps/comicnotes/pubspec.yaml)
python3 tools/release/build_ipad_beta.py --channel release --device-family universal \
  --output "build/deliverables/Manjian-$version-iOS-iPadOS-arm64-unsigned.ipa"
```

脚本从 `lib/main.dart` 构建 Release，检查架构、签名、版本、应用标识和归档内容。通用包要求 `UIDeviceFamily` 为 `[1, 2]`，分别对应 iPhone 与 iPad。省略 `--device-family` 时仍生成仅供 iPad 的 `[2]` 包。成功后终端显示提交号和 SHA-256。

## 安装

在 [漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 发行页下载 `Manjian-1.0.7+66-iOS-iPadOS-arm64-unsigned.ipa`。自行签名前，请先用同页的 [SHA256SUMS.txt](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/SHA256SUMS.txt) 核对下载文件。已安装 1.0.7 时，可从「设置 → 通用 → 关于 → 软件更新」检查后续版本。点「前往发布页」后，在电脑上下载 IPA，沿用原开发者账号和应用标识签名。

未签名 IPA 需要用自己的 Apple 开发签名和适配目标设备的描述文件签名，再安装使用。自用设备可用 Xcode 的 Personal Team，按设备提示开启开发者模式并信任开发者证书。Personal Team 描述文件有效期为 7 天。 [苹果开发者账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)

本地真机测试可以从同一个提交按 [iPad 本机签名步骤](../guide/ipad-private-testing.md#本机检查和运行) 安装。上传的 IPA 与本机签名使用的描述文件分开保管。

## 网盘入口

内置[漫笺云端漫画库](../guide/online-catalogs.md#使用漫笺云端漫画库)使用漫笺账号。连接自己的网盘请在「设置 → 账号 → 管理网盘账号」添加来源。正式版不提供部分私有测试包中的百度和 115 网页快捷授权，夸克使用应用内网页登录。OneDrive 需要可用的 Microsoft 应用客户端 ID。WebDAV 用服务器地址和账号连接，坚果云使用独立账号入口。远程漫画需获得文件访问权限，离线阅读前先下载对应卷册。

正式发布使用 `--channel release`，关闭 `MANJIAN_IPAD_PRIVATE_TEST` 和 `MANJIAN_CLOUD_AUTH_PREVIEW`，不提供私测包的百度和 115 网页快捷授权。私有测试如需沿用原有授权入口，使用 `--channel beta`（默认）。两种模式都使用常规资料库。 [网盘授权说明](../validation/cloud-auth-ipad.md)
