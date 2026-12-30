# 商业洞察 · 本地研究工作台
Python 3.9+，不依赖第三方包。Mac 双击「启动商业洞察.command」，或在终端运行 `python3 server.py`，浏览器访问 http://127.0.0.1:8765 。关闭终端会停止服务，重启后记录仍在。

## 工作流
新建需求记录 → 扩展研究（逐轮追加）→ 验证 → 决策池。每条需求保留唯一编号、原始证据、研究历史、验证历史和决策历史。可通过详情的阶段选择调整归属。没有默认样例数据。

## 数据与 Agent 协作
记录保存在当前目录的 `data/records.json`，请定期备份。通过「复制 Agent 研究任务」可将选中需求的上下文交给 ChatGPT；也可导出 JSON。若当前会话能访问本机项目目录，直接提供记录编号即可。该原型不内置大模型、不自动联网研究；研究结果经确认后可在详情页逐轮追加。

本地 API：
- GET /api/records：全部记录。
- GET /api/records/{id}：单条记录。
- POST /api/records：新建记录，至少提供 title。
- PATCH /api/records/{id}：更新记录，必须提供最新 revision。可传 next_action, stage 或 research / validation / decision 对象来追加研究、验证或决策。请使用 API 写入，不直接覆盖 JSON。仅监听 127.0.0.1；不是多人或联网服务。

## 无需服务器的离线使用（推荐原型体验）
直接用浏览器打开 index.html，数据保存到当前浏览器本地存储。可导出完整记录库或单个需求，并在离线页面选择导入/合并。不要依赖浏览器存储作为唯一备份；更换浏览器或移动 HTML 文件可能导致无法看到原先记录。将导出的需求 JSON 给 ChatGPT 开展研究，再导入经确认的更新记录（相同 ID，revision 增加，研究历史不覆盖）。服务模式的 JSON 数据与离线模式的浏览器数据并不自动同步。

## iOS 原生采集（开发分支）

iOS SwiftUI 工程位于 `ios/CommercialInsights.xcodeproj`。本机 Vision OCR，图片裁剪、轻量字段确认、独立本地持久化、JSON 导入现有 Web、可选私有 HTTPS API 同步。具体安装、离线使用、未来 Railway 配置详见 [iOS 使用指南](ios/README.md)。此阶段不新建云资源。
