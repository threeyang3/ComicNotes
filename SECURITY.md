# 安全政策 · Security Policy

## 支持的版本

漫笺目前处于持续开发阶段，安全修复会优先合入 `main` 分支并在最新构建中发布。

## 报告安全漏洞

如果你发现了安全隐患——尤其是涉及以下领域：

- 凭据存储 / Keychain / OAuth 授权流程
- 本地文件访问权限 / macOS Sandbox / 路径穿越（CBZ / EPUB / 备份导入）
- 本地 MCP 服务或 WebView / HTML / EPUB 渲染隔离
- 归档解析器（ZIP / EPUB / MOBI / PDF）导致的内存耗尽或拒绝服务

**请勿直接提交公开 Issue。** 请优先使用 GitHub 仓库的 **Security Advisories（私密漏洞报告）** 功能提交详细复现步骤与影响范围，我们会尽快核实、修复并在发布修复后再协调披露。

报告中请务必隐去你的真实账号、Token、Cookie、个人文件路径和受版权保护的样本文件。
