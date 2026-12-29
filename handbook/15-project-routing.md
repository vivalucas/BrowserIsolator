# 关联项目与文档归属

独立 macOS 浏览器环境提供方：自身拥有 profile、端口、启动与自动化协议。CSCOUT 是消费者；平台采集方法归 CSCOUT，不搬入隔离器文档。

## 按任务读取唯一正文

| 何时读取 | 唯一正文 |
| --- | --- |
| 联调采集器的环境字段归一化 | `project://cscout/docs/04-browser-isolator-contract.md` |

本表是阅读路由，不是自动调用或写入授权。自身设计、适配、计划及验证仍写在本项目；共同规则修改其所有方正文，消费者只改必要入口和实际差异。不要复制来源的完整定义、进度或验收结果。

## 换开发电脑或移动目录

逻辑地址由 `project://`、项目标识、仓库内文件路径和可选章节组成，供 AI 解析，使用行内代码，不是浏览器链接。`projects.json` 保存共享仓库身份；实际位置放在本项目 `handbook/project-locations.local.json`，由 `handbook/.gitignore` 忽略，不随 Git 同步。

本机文件包含 `device`（自定电脑名）、`platform`（Mac 为 `darwin`，Windows 为 `win32`）和 `projects`（上述标识到当前电脑绝对目录的映射）。Windows JSON 可用正斜杠。在目标电脑核实真实仓库后创建；已有有效绑定沿用，移动来源只改本机映射，不要求项目同级，也不把另一台电脑的目录写进共享文档。独立项目无外部路由时不必创建本机绑定。无 Git 来源的 repository 为 null，按职责、入口和实际目录核实，不能声称已通过 GitHub 同步。

从本项目根目录运行 `python3 handbook/tools/check_docs.py --routes-only --strict-routes`；Windows 使用本机 `py` 或 `python`。用 `--resolve 'project://项目标识/实际文件'` 解析单条地址，用 `--document 路径` 补查 handbook 外的路由文档。检查只读、不联网、不验证锚点、仓库身份、Git 新旧或内容真实性；实际改动前还要核对来源章节和适用版本。来源未绑定或缺失时先报告阻塞，不能凭旧副本继续改共享规则。

运行程序的环境变量、应用设置或 TOML 路径仍按自身运行说明配置，文档绑定不会自动注入。本文属于机制维护，保留原有业务、归档和 skill 阅读路线；历史证据与任务快照中的设备路径作为来源记录保留。
