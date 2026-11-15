# 漫笺 iPad 私有测试发行

适用于 iPadOS 15 及以上的 arm64 iPad。首个 iPad Beta 使用版本 `0.1.0+7`，沿用现有预览版标识 `com.manjian.preview.ipad`。

## 安装

GitHub 私有 Release 提供未签名 IPA 和 SHA-256。下载后需要用自己的 Apple 开发签名和适配目标设备的描述文件签名，再安装使用。自用设备可用 Xcode 的 Personal Team，按设备提示开启开发者模式并信任开发者证书。Personal Team 描述文件有效期为 7 天。 [苹果开发者账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)

维护者从已合并提交构建，使用仓库锁定的 Flutter 3.44.9。构建机应先解析锁定的依赖。

```sh
flutter pub get
python3 tools/release/build_ipad_beta.py --output /path/to/Manjian-0.1.0+7-iPadOS-arm64-unsigned.ipa
```

本地真机测试可以从同一个提交按 [iPad 本机签名步骤](../guide/ipad-private-testing.md#本机检查和运行) 安装。上传的 IPA 与本机签名使用的描述文件分开保管。

## 网盘入口

在「设置 → 账号 → 管理网盘账号」添加来源。私有测试包启用百度和 115 的网页快捷授权，夸克使用应用内网页登录。OneDrive 需要可用的 Microsoft 应用客户端 ID。WebDAV 用服务器地址和账号连接，坚果云使用独立账号入口。远程漫画需获得文件访问权限，离线阅读前先下载对应卷册。

网盘服务可用性取决于用户账号与服务端。公开分发前需核对网页授权服务和各网盘的使用范围。 [网盘授权说明](../validation/cloud-auth-ipad.md)
