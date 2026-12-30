# Multica 官方更新兼容性自动检测

本流程只增加维护工具、隔离测试和 GitHub Actions，不修改 MPH 运行源码、已安装 App、设置或历史 Build 5/6/7 安装包。不在员工电脑注册登录项、定时任务或常驻服务。

## 日常如何使用

打开 [Multica compatibility 工作流](https://github.com/shishupeng66-tech/MulticaProxyHelper/actions/workflows/multica-compatibility.yml)。每日北京时间 **09:17** 检查官方最新稳定 Release；也可点 **Run workflow** 立即运行，留空检测最新稳定版，或填写一个官方标签（例如 `v0.19.1`）。源码与相关测试提交也会触发。

每次运行的 Summary 显示结论，Artifacts 保存源码报告、供审查的候选参考清单及各组测试记录，保留 30 天。新官方版本或源码变化会把源码检查标为需要处理；网络失败也会使工作流失败，但报告会区分原因。它使用 GitHub 已有的工作流通知规则，不发送额外邮件、消息或创建 Issue。

| 结果 | 意义 | 下一步 |
|---|---|---|
| `reference-match`（退出码 0） | 标签、完整提交、关键文件摘要和监测目录条目与参考一致 | 保留现状；不是新的自动停止授权 |
| `review-required`（退出码 2） | 新版本、新提交或监测源码变化 | 按报告链接审查变化与适用的专用环境验收 |
| `inconclusive`（退出码 3） | 网络、限流、TLS、元数据、源文件身份或参考清单无法确认 | 修复检测条件后重跑；不沿用旧成功结果，不触碰进程 |

红色结果不等于用户电脑出了故障。它表示维护流程暂不能确认新版与参考一致。

## 检测内容

- 通过官方 GitHub API 读取最新稳定 Release，解析真实标签对象（包括带注释标签），固定完整提交；显式标签可用于提前研究，永不自动选择预发布版为稳定版。
- 比较 18 个关键文件的 SHA256：健康/停止、任务领取与状态、Daemon 启停、Profile、桌面派生环境、版本重启决策、官方更新门控、登录启动及配置等。
- 同时比较相关目录的 Git 树条目，识别新增、删除、改名、内容及文件模式变化，避免仅监测既有文件漏掉新模块。包括桌面 main/preload、Daemon/CLI/Agent/Runtime 目录、CLI 命令与发行工作流，以及 Electron/Go 的依赖清单与锁文件。
- 原始文件必须与固定 Git blob 身份相符；截断树、路径异常、重定向、超大响应、符号链接关键文件或内容不一致时拒绝确认。TLS 使用系统正常验证；GitHub Token 只用于 GitHub API，不传给原始源码域名，不写入报告。
- 健康字段声明、停止路由和可能新增的代理配置名仅作为审查线索，绝不把字符串匹配当成语义、安全或持久代理配置的证明。

当前参考是官方 `v0.19.1` / `54933bffa71faefa01d14655274a40a8cbb6ca2d`。它是 **源码比较参考**，不会改变 Build 6 的兼容范围，也不批准生产自动停止。目录基准用于变化告警，不声称已穷尽审查上游全部代码。

## 隔离回归

GitHub Linux 任务测试当前仓库提交，并分别检出固定的 MPH Build 6 源码和 Build 7 候选源码，不下载或运行 Multica 二进制。新回归运行器使用一次性 HOME，清除账号/代理环境，并用 Python 审计钩子拒绝进程启动、停止信号、网络连接和绑定。只运行仓库中已审查的自有模拟测试；审计钩子是误操作保护，不是执行恶意代码的安全沙箱。

覆盖空闲恢复、更新后客户端重开、忙/未知/字段缺失、旧新版本、未知 Runtime 后代、健康接口失败、最终检查前领取任务、身份变化、重复打开、单次修复、锁和冷却，以及候选版的替换 CLI 预检。

还保留“任务在最后健康快照之后、停止之前进入”的内存反例。这个反例通过表示**已知非原子限制仍可重现**，不表示竞态已解决。没有真实任务参与，不向真实 HTTP 接口发送停止请求。

手动运行、相关代码提交、新官方版本或检测不确定时，额外在 GitHub 的一次性 macOS 环境运行现有 Swift/Core/Native/Probe 测试；参考未变的每日巡检省略 macOS 任务。不会构建或部署 MPH App，不操作本机 Multica。

## 新版本出来后，怎样尽量减少维护

1. 先读 Summary 的标签、完整提交、关键文件变化和目录变化，再打开固定源码/比较链接。若文件未变，可复用相关审查证据；新身份仍需审查，不按版本大小通配放行。
2. 下载本次 `candidate-reference.json`。它带有 `UNREVIEWED` 标记，检测器拒绝直接把它当正式参考；不会自动写回仓库或修改 `Resources/Legacy/compatibility.json`。
3. 根据变化选择必要验证：任务计数/领取/停止变更优先检查忙和未知状态；更新器/登录入口变化需专用 Mac 或 VM 的真实更新链；CLI 路径或环境变化检查新旧 Agent 的真实调用与实际环境。不要在生产电脑制造失配或停任务来验收。
4. 审查并完成适用验收后，可以在独立提交更新 `Scripts/Compatibility/baseline.json` 的参考身份与 `review_status`，记录证据。这仅更新检测基准。若 MPH 需要增加自动恢复身份，必须另做候选版本与审核，不改当前稳定包。
5. 以后新增 MPH 候选版时，在工作流测试矩阵增加/替换经过审查的**固定完整提交**。Build 5/6 标签及发行物不移动，不把候选分支最新提交自动作为信任来源。

未变化的受监测源码不保证整个上游没有行为变化。真实 ShipIt 更新、系统登录、休眠、不同 macOS/Intel、新旧 Agent 模型任务、安装签名及业务连接仍需要适用的专用环境验收。这些项目不能被模拟测试“自动通过”。官方原子 idle-stop/drain 和持久代理能力若新增，应单独审查。

## 本机按需执行（开发电脑）

只需要 Python 3.9+，不需要安装 Multica，不启动任何业务进程：

```sh
python3 -B Scripts/Compatibility/check.py --output build/compatibility
python3 -B Scripts/Compatibility/check.py --tag v0.19.1 --output build/compatibility
python3 -B Scripts/Compatibility/run_regression.py --output build/compatibility-regression
```

本机匿名访问 GitHub API 可能限流，届时返回 `inconclusive`。优先使用 GitHub 的 Run workflow，它使用平台自带只读 Token。需要本机鉴权时只通过当前会话环境提供现有 Token，不写入代码、配置、日志或命令示例。脚本不读取钥匙串、Git 凭证库或员工配置。

输出目录为维护产物，不应指向安装目录或配置目录。`run_regression.py --target` 只允许选择已审查的 MPH 源码副本，不能指向下载的上游源码或未知项目。

## 自动运行的边界与恢复

工作流必须位于默认分支才能按日运行，权限只有 `contents: read`；第三方 Actions 固定完整提交。没有自动安装、仓库回写、Release 发布、兼容清单放宽或停止进程权限。

同一分支再次触发时会取消过时的云端检查，防止排队中的 macOS 资源阻塞下一次每日检测。这只影响一次性云端测试，不涉及员工电脑或业务任务。

GitHub 的定时运行可能延迟；公开仓库连续 60 天无仓库活动时，GitHub 可能自动禁用定时工作流。不要把旧绿色报告当成持续有效的监测。若 Actions 页显示 Disabled，使用 **Enable workflow** 后 **Run workflow** 重新检查。此项目不通过自动写入无意义提交规避平台规则，也不为此增加员工电脑服务。[GitHub 官方定时触发说明](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule)。

API 契约参考：[官方 Release API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)、[Git 树 API](https://docs.github.com/en/rest/git/trees)。实际兼容结论以固定官方源码、隔离结果和必要的专用环境验收共同决定。
