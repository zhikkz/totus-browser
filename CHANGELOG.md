# 更新日志 / Changelog

Totus 的所有重要变更都记录在这里。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [未发布]

### M0：原版跑通与方案

- 以 `mozilla-mobile/firefox-ios` 的 `main`（提交 `0061391675`）为基线导入完整历史，便于以后合并上游。
- 新增 `docs/totus/M0-code-structure.md`（代码结构笔记）和 `docs/totus/PLAN.md`（整体方案和待决策事项）。
- 新增 `.github/workflows/totus-ci.yml`：在 `xcode-27` 运行器上用 Xcode 27.1 编译原版 `Fennec` scheme（模拟器、不签名），在模拟器里启动并截图，日志和截图作为构建产物上传。
