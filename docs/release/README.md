# 漫笺 macOS Beta 发行准备

macOS 私有测试包见 [GitHub Releases](https://github.com/threeyang3/ComicNotes/releases)。测试包采用 Ad Hoc 签名，未经 Apple 公证。公开发布仍须完成下方验收。

iPhone 和 iPad 通用包构建、签名安装和网盘入口见 [iOS 与 iPadOS 私有测试发行](IPADOS.md)。Windows 当前用户安装与验收见 [Windows 预发行](WINDOWS.md)。

- [安装、更新与数据保护](INSTALL.zh-CN.md)：面向用户；发行时可随 DMG 附带。
- [维护者构建步骤](BUILD.md)：干净工作区、临时签名、DMG 与校验清单。
- [数据存储与升级合同](DATA-SAFETY.md)：持久数据、缓存、凭据及恢复边界。
- [发行验收表](ACCEPTANCE.md)：真实 A → B 覆盖安装与 Keychain 验收。
- [本轮实现与验证记录](VALIDATION.md)：记录实际运行的测试、构建和未关闭的关卡。

当前路线不需要付费 Apple Developer Program：生成 ad-hoc 签名、未经公证的测试候选，由测试用户按系统允许的流程手动批准。签名完整性检查不代表 Apple 信任、不代表没有恶意代码，也不代表普通用户已经能运行。

本轮保留 `com.example.comicnotes`、现有沙盒和 Keychain service。没有改名迁移用户资料，也没有覆盖维护者的 `Manjian-Test.app`。未来决定更换 Bundle ID、签名方案或沙盒模式，必须作为单独迁移项目；仅改应用显示名不等于更改数据身份。

源码和测试包通过私有仓库分发。公开发布前，维护者须确认版本范围、依赖许可和网盘授权可用范围，并完成验收表中的公开发布关卡。
