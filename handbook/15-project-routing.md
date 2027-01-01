# 关联项目与文档归属

独立 macOS 浏览器环境提供方：自身拥有 profile、端口、启动与自动化协议。CSCOUT 是消费者；平台采集方法归 CSCOUT，不搬入隔离器文档。

## 按任务读取唯一正文

| 何时读取 | 唯一正文 |
| --- | --- |
| 联调采集器的环境字段归一化 | `project://cscout/docs/04-browser-isolator-contract.md` |

共享规则只改归属方正文。本项目保留适配与验证，阅读路由不授权调用或写入。

## 换开发电脑或移动目录

- `project://` 按项目标识、仓库内路径和可选章节定位。[projects.json](projects.json) 登记仓库身份，无 Git 用 null。核实来源和版本，缺失或不符时报告，不猜相邻目录或用旧副本替代。
- 只在本机 `handbook/project-locations.local.json` 配置 device、platform（darwin、win32、linux）和 projects（标识到绝对目录）。不提交，不替代运行配置。
- 在项目根执行 `python3 handbook/tools/check_docs.py --routes-only --strict-routes`（Windows 可用 py）。用 `--resolve` 定位单条地址，`--document` 补查文件。另核实仓库、章节与内容。
