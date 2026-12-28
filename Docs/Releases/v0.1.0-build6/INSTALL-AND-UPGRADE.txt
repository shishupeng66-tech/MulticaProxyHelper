# 安装与升级

当前包为 MPH 0.1.0 build 6，适用于 macOS 13+。请先在目标电脑安装官方 Multica，保留本机员工自己的连接、登录与代理设置，不复制其他电脑的配置。

## 下载及校验

从 [固定 Build 6 Release](https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build6) 下载 `Multica-Proxy-Helper-0.1.0-build6.dmg` 和 `SHA256SUMS.txt`。公开仓库的资产不需要 GitHub 账号即可下载。

```sh
shasum -a 256 Multica-Proxy-Helper-0.1.0-build6.dmg
```

结果必须是：

```text
ed4da5fd88798cb6bb3df2d60b8969e5faaf758a77b75c6f921e56547b03b769
```

只有下载了完整的四项 Release 资产时，才在该目录使用 `shasum -a 256 -c SHA256SUMS.txt` 检查整套文件；只下载 DMG 时比较其对应一行，不把缺少其他说明文件当成 DMG 损坏。

## 保持原位置升级

1. 查找已有 MPH：系统 Applications 或用户 Applications。确认是 `org.multicaproxyhelper.mac`，记录版本与安装位置，避免安装两个副本。
2. 只正常退出 MPH 自身。不要退出、重启或向 Multica、Daemon、Runtime 发送停止信号；任务不需要因替换 MPH 而中断。
3. 在本机保存旧 MPH App 与原设置的可回滚副本。备份留在本机，不上传 GitHub，不打印其中的服务器、代理或账号信息。
4. 以只读方式打开 DMG，确认里面的 MPH 版本为 0.1.0 build 6，核验签名完整性，替换原位置的 App。没有旧版时，按本机权限和管理政策选择一个 Applications 位置，不双重安装。
5. 推出 DMG。确认业务任务空闲且状态可确认后，再从安装位置双击 MPH 完成启动验收；任务运行或状态未知时可以先完成文件替换，暂不启动新 MPH，不为验收强制停机。
6. 连续打开三次，检查复用同一组正常进程、无重复 Daemon、环境匹配。不能为了凑次数反复冷重启，也不能把环境匹配等同于模型账号/额度验收。

安装包为 ad-hoc 测试签名，未 Apple 公证。若系统安全策略阻止，停止并交由用户或管理员审核，不自动绕过提示，不关闭 Gatekeeper、SIP 或 TLS 验证，不删除隔离标记。需要管理员权限时由本机用户按管理政策处理。

## 回滚

优先恢复本机升级前的 MPH App；需要历史包时使用 [Build 5 Release](https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build5)。只回滚 MPH，不回滚或覆盖官方 Multica、连接配置、账号、Profile、Runtime 绑定和业务数据。不得在任务运行时为回滚而重启 Daemon。

## 可恢复与不可恢复情形

空闲且身份、任务状态、协议均可确认的失配可由 Build 6 有界恢复。有任务、活动环境、未知状态、多实例或未经审查版本时会拒绝停止。若不能确认，应保留当前业务进程并报告原因，不人工清理残留进程。

详细的代执行指令见 [UPGRADE-WITH-CODEX.md](UPGRADE-WITH-CODEX.md)。
