# 早期批注原型的验收范围

2026-10-30 的验收针对基于 VeneraNext v1.18.1 的 macOS 批注原型，当时在独立沙盒内试验本地文件导入、按页批注、导出和外部链接回源。原型有单独的应用标识、存储格式和测试数据。跨格式恢复、不同页面尺寸、键盘操作与 iPad 等项目的结论仅适用于当时记录的构建与设备。

这份记录由 `threeyang` 在原型分支维护。原件可通过已有 ComicNotes 历史查看。

```sh
git show ad629c39:docs/comicnotes-mvp-audit.zh.md
```

旧分支对应的文件是 `768e1257:doc/development/comicnotes-mvp-audit.zh.md`。原方案 SHA-256 为 `ca54a3d80b66a9af02cd0fe682892db6b2867fe61d404000e1d0714024281767`。

现有漫笺工程的进度见[项目状态](project-status.md)。导出实现、书源和历史代码的处置见[来源核查](architecture/code-provenance.md)，公开分发所需证据见[发行验收](release/ACCEPTANCE.md)。
