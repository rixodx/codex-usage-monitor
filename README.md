# Codex Usage Monitor 独立版

将整个 Windows x64 便携包解压到可写目录，双击 codex-usage-monitor.exe。程序自带 Node.js，无需安装第三方统计服务。若已有旧版，建议先退出旧悬浮窗，保留旧目录用于回查。可将旧 settings.json 复制到新目录沿用窗口位置、统计范围和目录选择。旧服务地址与更新代理会被忽略。

## 数据和范围

- 默认读取 CODEX_HOME 或用户目录下的 .codex。通过「··· → 目录采集与统计筛选」添加包含 sessions 或 archived_sessions 的目录。列表内的目录持续采集，勾选决定哪些计入显示。全部取消时显示 0。
- 按北京时间统计今天、近 7 天、本月或近 30 天。可选 5、15 或 30 秒刷新。首次扫描耗时取决于 JSONL 体积，之后按字节增量读取。日志末尾未换行的记录等换行后计入。
- usage.sqlite 保存文件路径、读取位置、会话标识、模型和用量等统计元数据。程序不会将对话正文写入统计库。原始日志只读。移除目录保留已采集数据，重新添加后可查看。初次安装只能还原本机尚存的日志，不导入旧服务的数据库或自定义价格。
- 点击「完整面板」查看所选范围的模型明细。面板在 127.0.0.1 的随机端口运行，随采集进程退出。重启后请从悬浮窗重新打开。
- 若出现提示，将鼠标悬停在状态栏查看原因。单个文件读取失败会保留上次统计并继续扫描其他文件。state.json 包含当前统计和警告，collector-error.log 记录采集器启动或写入错误。

## 费用和额度

点击「··· → 模型价格(网页)」进入模型定价区。默认使用内置价格，只有点击「联网更新价格」才会请求 [Models.dev](https://models.dev/) 的 OpenAI 价格表。可用价格缓存在本机 `prices.json.online.json`，网络失败或模型缺失时保留原价。同步时间表示获取时间。第三方数据可能与实际账单有差异。

也可手动修改每百万 Token 的美元单价。自定义价格优先，点击「恢复默认」可重新使用同步价或内置价。保存到 prices.json 后，已采集的记录在下次刷新时按新价格重算。没有对应价格的用量保留为未计价。

按标准 API 文本单价估算，未包含 Fast 倍率、订阅抵扣等。GPT-6.3 Astra 默认按单次请求的输入量分档，缓存写入采用 30 分钟档。超过 272,000 输入 Token 时整次请求采用长上下文价格。自定义价格为固定单价，恢复默认可重新启用分档。参见 [OpenAI 模型价格](https://developers.openai.com/api/docs/models/gpt-6.3-astra)。

订阅额度单独通过已登录的 Codex CLI 查询 account/rateLimits/read，失败时尝试本地会话快照。仅显示 codex 额度池的 5 小时和 7 天窗口。可在 settings.json 指定 codexExe。未安装 CLI 仍可统计本地 Token 和费用。

Antigravity 额度通过本机已登录的官方 Antigravity CLI（`agy usage --json`）采集。**便携包不内置 `agy.exe`**；未安装时悬浮窗与网页面板会显示「下载安装 Antigravity CLI ↗」入口，点击即可打开官方下载页、复制或一键打开终端执行官方安装命令，且未安装仍可正常统计本地 Antigravity Token 与费用。默认每 10 分钟低频刷新一次（也支持在「··· → 透明度与刷新设置」设为仅手动刷新或 5/10/15/30 分钟，并随时通过「立即刷新」更新）。可在 `settings.json` 配置 `antigravityEnabled`（布尔值）、`antigravityInterval`（秒数：`0/300/600/900/1800`）、`antigravityProxy`（选填代理地址，如 `http://127.0.0.1:11223`，也可在「透明度与刷新设置」中填写；留空时会自动沿用环境变量或已开启的 Windows 系统代理）与 `agyExe`。悬浮窗顶部提供 **Antigravity / Codex / 全部** 三个 Tab 页，关闭并重启悬浮窗后会自动记住上次选中的 Tab；点击窗口右上角 `×` 默认收起到系统托盘（左键托盘可唤出，右键托盘「退出」彻底退出）。完整网页面板也会同步展示各来源的 Token 明细、模型池额度与定价。

Antigravity 本地 Token 统计只读扫描 `%USERPROFILE%\.gemini\antigravity\brain\<会话ID>\.system_generated\logs\transcript.jsonl`（以及 `.gemini\antigravity-cli`），按字节增量写入 `usage.sqlite`，不读取 `transcript_full.jsonl` 也不保存对话正文。计价时自动将思考档位后缀（如 `-minimal`/`-low`/`-medium`/`-high`/`-xhigh`/`-tiered-high`）归一到基础模型单价；暂无公开 API 单价的模型默认保留为未计价，可在网页面板手动设置自定义单价。

## 工程目录

| 目录 | 内容 |
| --- | --- |
| `app/` | C# 启动器、WPF 悬浮窗、Node.js 采集器和本地面板 |
| `assets/` | 启动器和托盘图标 |
| `tests/` | Node.js 测试和 PowerShell 目录设置测试 |
| `scripts/` | 图标生成和便携包构建脚本 |
| `docs/` | 便携包内的使用说明 |
| `dist/` | 本地构建产物，旧压缩包放在 `archive/` 子目录 |
| `.runtime/` | 本地打包缓存和临时验证文件 |

## 开发与验证

源码运行需要 Windows、Node.js 24 和 Windows PowerShell。从工程根目录双击 `Start.cmd` 或 `Start.vbs`，遇到问题时运行 `Diagnose.cmd`。修改 C# 源码或图标后，运行 `Build.cmd` 重新编译启动器。

源码版把配置、数据库和日志保存在 `app/`。从旧工程迁移时先退出程序，再将原根目录中的 `settings.json`、`prices.json` 和 `usage.sqlite`（如有）连同 SQLite 配套文件移入 `app/`。便携版仍把这些文件保存在解压目录，与 exe 同级。

在工程根目录运行以下命令。单次采集会读取本机日志并更新本地统计，悬浮窗自检使用此次生成的状态文件。

```powershell
node --test tests/*.test.js
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File tests/Widget.collection.test.ps1
node app/collector.js --once
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File app/Widget.ps1 -SelfTest
```

## 构建便携包

```powershell
.\Build.cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/Package-runtime.ps1 -OutputName codex-usage-monitor-v0.6.0-windows-x64-portable.zip
```

脚本联网校验官方 Node.js 压缩包，按文件清单打包到 `dist/`，遇到同名文件会停止。发布前请使用新的文件名或先归档旧包。依赖许可见[第三方说明](THIRD_PARTY_NOTICES.md)。
