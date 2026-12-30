# 商业洞察 · iOS 原生采集 MVP（0.1）

## 先在手机上使用，不需要服务器

- Xcode 27.1 已完成 iPhoneOS arm64 未签名构建，最低系统 iOS 17。
- 打开 `ios/CommercialInsights.xcodeproj`，选中 CommercialInsights scheme。
- 真机测试：连接自己的 iPhone，选中 target 的 Signing & Capabilities，选择自己的 Apple 开发团队，必要时修改唯一 Bundle Identifier。选中 iPhone 运行。根据系统提示开启开发者模式。未签名构建不能直接安装；本项目没有包含开发证书、密码或设备标识。
- App 首页点击「新建需求」，可仅填写标题，或选择照片中的商品截图。
- Vision 使用本机中英文 OCR；图片无需发送给 OCR 服务。识别后可修正价格、商品、来源、关键词等。多个价格候选不会随意决定。
- 可裁剪截图、重新识别、移除图片；保存后先写入本机 Application Support/Captures，每条记录独立 JSON，原子写入且有文件保护。
- 通过首页导出按钮，将 JSON 保存到「文件」/AirDrop 到电脑。Web 端使用「导入 / 合并记录库」；含截图、同一需求 ID、版本号等，重复导入不会覆盖较新的研究历史。
- 删除 App 会丢失未导出、未同步的本机数据。先导出备份。不包含系统分享扩展；下一阶段再接入。

## 后端部署（暂不执行，不产生新增 Railway 资源费用）

现有 `cloud_app.py` 是 Flask + PostgreSQL，Railway 启动命令在 `railway.json`。正式启用前准备独立服务与 PostgreSQL，设置以下 Railway Variables，绝不写入 GitHub：

- `DATABASE_URL`：服务的私有 PostgreSQL 引用
- `APP_USERNAME`：独立账户（默认 insights）
- `APP_PASSWORD`：至少 16 字符的独立随机密码

为服务设置 HTTPS 域名，浏览器打开同一域名即是研究工作台。GitHub Pages 仍为离线版本；即使数据库上线，也不会自动把 Pages 中的记录上传。请先导出后导入私有工作台，并核对记录数量。

iOS「同步设置」输入同一根地址、账号、密码并验证连接。密码存设备 Keychain，不进入 JSON、GitHub 或日志。只允许 HTTPS；禁用重定向。同步仅上传本机待同步记录，失败保留本机原文件并可重试。

API 新增：
- GET /api/session（需认证）：服务标识及原生采集合同版本
- POST /api/records：支持 `client_capture_id`（UUID）和 `captured_at`（ISO8601 UTC）；用稳定编号去重，重复请求返回已有记录，不覆盖研究历史。
- GET /api/records：Web 查看同一数据。
- PATCH /api/records/{id}：按 revision 追加研究、验证、决策（已有功能）。

当前图片存 PostgreSQL 的记录 JSONB 内，使用压缩 JPEG（原始 JPEG ≤ 1.5MB）；MVP 不增加对象存储服务。后续数据量增长再拆分对象存储与列表分页，不把研究资料公开到 GitHub。

## 验证

- 无签名 Xcode iPhoneOS 构建与 Swift 类型检查通过。
- 测试用文本覆盖亚马逊美元售价及划线价、1688 人民币采购价区间、多价格歧义。
- 原生 JSON 导出 → Web 合并、重复导入不覆盖新研究、后端同编号、研究追加通过测试。
- iPhone 真机安装、触控裁剪、Vision 实际识别速度、真实 PostgreSQL 和云端认证尚待验证。
