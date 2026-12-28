# 可直接发送给其他电脑 Codex 的升级指令

将以下正文完整发送给目标电脑的 Codex。此任务只升级 MPH，不更新或维护官方 Multica，也不创建后台更新服务。

---

请把本机 Multica Proxy Helper 升级到 **0.1.0 build 6**，只使用已经验收的安装包，不从源码编译、不重新打包。

可信来源：

- 仓库：https://github.com/shishupeng66-tech/MulticaProxyHelper
- 固定 Release：https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build6
- DMG：https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/download/v0.1.0-build6/Multica-Proxy-Helper-0.1.0-build6.dmg
- 校验清单：https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/download/v0.1.0-build6/SHA256SUMS.txt
- DMG 必须匹配的 SHA256：`ed4da5fd88798cb6bb3df2d60b8969e5faaf758a77b75c6f921e56547b03b769`

请直接执行下面流程，但遇到系统授权、安全策略或业务状态不明确时按所述安全降级，不绕过限制：

1. 只读检查 macOS 版本、CPU 架构、现有 MPH 安装位置、Bundle ID 和版本。要求 macOS 13+。目标 App 必须是 `org.multicaproxyhelper.mac`，不要因名称相似而替换其他应用。
2. 查找系统与用户 Applications 位置，避免同时安装两个副本。发现多个现有安装或目标身份冲突时，先报告并明确唯一目标，不盲目覆盖。已有完全相同 Build 6 时先校验，不做无意义重复安装。
3. 下载固定 Release 的原始 DMG 和校验文件到本机临时目录，不下载或复制其他人的设置、认证文件或业务数据，不把 Token 加到 URL 或日志中。
4. 计算 DMG SHA256，与上述固定摘要以及清单中 DMG 对应行同时比较。不一致就停止安装，报告来源和摘要差异；不得忽略。只下载部分资产时，不用整套校验清单中其他缺失文件的错误推断 DMG 损坏。
5. 记录旧 MPH 版本，并在本机保存旧 App 与原有 MPH 设置的可回滚副本。备份不上传，不打印代理、服务地址、账号或凭据。保持本机已有代理模式和连接信息，不带入任何发布者的配置。
6. 只通过正常方式退出 **MPH 自身**。不得退出、重启、停止或强杀 Multica、Daemon、Codex 等 Runtime；不得清理所谓残留进程、重置身份、改绑定或删除业务文件。若无法正常退出 MPH，暂停替换并报告，不扩大停止范围。
7. 只读挂载 DMG，核验 App 的 Bundle ID、0.1.0/build 6、签名完整性和本机架构兼容，再把它复制到刚才确认的原安装位置。原来没有安装时按本机权限与管理政策选择一个 Applications 位置。需要管理员授权时由用户处理，不自动索取或保存密码。
8. 本包只有 ad-hoc 测试签名，尚未 Apple 公证。若 Gatekeeper、组织策略或其他系统检查阻止，停止并说明需要用户/管理员审核或签名公证版本；不要删除隔离标记，不关闭 Gatekeeper、SIP、TLS 验证，不自动绕过任何安全提示。
9. 推出 DMG，保留原设置。不修改官方 Multica、服务器、VPN、全局代理、账号凭证、Profile、Runtime 绑定、登录项或业务数据，不安装新的常驻服务。
10. 启动新 MPH 可能触发其启动检查和恢复。先确认业务任务空闲且状态可确认；任务执行中、活动环境存在或无法确认时，可以先完成文件替换，但暂不启动新 MPH，报告等待空闲维护窗口。不得为了完成验收停止任务。
11. 条件允许后从实际安装位置打开 MPH，检查它仍使用本机原有设置。验证正常复用 Multica/Daemon、代理环境匹配及无重复实例；连续打开三次，只重复打开，不反复冷重启。未知版本、接口不兼容或状态不明时保持现有业务进程并报告原因，不手动清理 Daemon。
12. 不主动创建 Agent、发起模型计费测试或访问业务内容。进程环境匹配只证明环境检查，不代表模型账号、权限或额度已验证。Build 6 的外部检查与停止并非原子接口，不得宣称绝对零竞态。
13. 若安装或启动验收失败，必要时只恢复备份的 MPH App 和其原设置；不为回滚而重启或降级官方 Multica/Daemon。保留已经运行的任务。
14. 完成后报告：旧版与新版、安装绝对路径、下载来源及 SHA256、备份位置、实际完成的启动验证，以及任何待处理项。没有执行的验证明确标为未执行，不输出任何个人凭据或业务正文。

---

Build 5 只作为历史回滚版：[固定 Release](https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build5)，不是目标电脑应自动选择的最新版。
