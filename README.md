# Multica Proxy Helper

Multica Proxy Helper（MPH）是 macOS 13+ 的独立菜单栏启动工具，用于发现本机代理、检查 Multica/Daemon 进程环境，并在状态可确认时进行有界恢复。

当前推荐分发测试版：**0.1.0 build 6**。这是既有验收版本的源码与发行物归档；本次 GitHub 导入没有重新开发、重新编译或重新打包该安装程序。

当前兼容性分支另行准备 **0.1.0 build 7 候选包**，审查 Multica 0.19.0 / 0.19.1，并在停止前预检替换用官方 App / CLI。它不覆盖 Build 6 发行物、不自动安装、不改变 Latest；详见 [兼容性与验证记录](Docs/0.1.0-build7-兼容验收.md) 和 [候选包安装说明](Docs/Build7-install.txt)。本分支构建脚本生成 Build 7；重现 Build 6 源码应检出固定历史标签，不能在本分支重编后覆盖旧包。

- [Build 6 Release 与安装包](https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build6)
- [安装与升级说明](Docs/INSTALL-AND-UPGRADE.md)
- [可直接交给其他电脑 Codex 的升级指令](Docs/UPGRADE-WITH-CODEX.md)
- [版本记录](CHANGELOG.md)
- [Build 5 历史回滚版](https://github.com/shishupeng66-tech/MulticaProxyHelper/releases/tag/v0.1.0-build5)

## 作用与边界

MPH 沿用原有代理发现与端口检查，只作用于相应启动进程，不修改全局代理、VPN、服务器连接、账号或 Daemon 身份。Build 6 发现失配后，验证唯一实例、Profile、监听端口和任务状态；确认空闲才请求官方正常停止接口，再按原 Profile 恢复。忙、未知、多实例或未经审查的协议均拒绝自动停止。每轮恢复有并发锁、次数限制及冷却；后台监测不做无限重启。

已发布 Build 6 的自动恢复协议范围为 0.17.4，以及提交 `6fa2e2ea96` 的 0.18.0。本兼容性分支使用 [已审查身份清单](Resources/Legacy/compatibility.json)，另加入 0.19.0 / 0.19.1 的精确提交，缺少提交信息时保持进程。环境已经匹配的新版进程仍可复用，但不能据此扩大自动停止范围。官方健康检查与停止接口并非原子操作，仍有极短竞态，不能承诺绝对零误停。[兼容性与长期稳定性调查](Docs/Research/长期稳定性与官方更新兼容性调查.md)说明了已验证能力与限制。

安装包仅 ad-hoc 签名，尚未 Developer ID 签名或 Apple 公证。Apple Silicon 已做本机验收；Intel 包含构建但尚未实机验收。签名完整性不代表其他电脑一定可以无提示打开，不应关闭安全检查来部署它。

## 源码与构建

目录包括 `Sources/`、`Resources/Legacy/`、`Scripts/`、`Tests/`、`Docs/`。发布二进制保存在 GitHub Releases，不纳入 Git 对象历史。

Build 6 的运行代码逐字导入原验收源码，摘要见 [源码清单](Docs/BUILD6-SOURCE-SHA256.json)。公开文档和研究资料经过脱敏整理，与原始本机工作记录有所区别。历史 DMG 原样保留；不宣称在另一环境重编译能得到同一二进制摘要。

仅开发与研究电脑需要 Xcode Command Line Tools 和构建期 Python。普通员工使用已发布安装包，不需要安装开发环境。

```sh
python3 Scripts/fetch-python.py
bash Scripts/test.sh
bash Scripts/build.sh
python3 Scripts/distribute.py build/releases
```

构建依赖为固定版本、固定摘要的官方 python-build-standalone 发布包，安装在项目 `vendor/`，不全局安装解释器。项目测试脚本包含原生 Swift 与隔离 Python 回归；本兼容性分支通过 204 项检查。历史 GitHub 归档时只重跑了 45 项 Python 检查，没有重编译 Build 6。

历史版本不得重新构建后覆盖同名 Release 资产；后续发行遵循 [发布规范](Docs/RELEASE-POLICY.md)。

## 公开资料与隐私

不提交账号、Token、个人设置、实际服务地址、代理配置、业务数据、原始日志、本机备份或个人绝对路径。必要的 macOS 系统路径、动态用户目录逻辑、通用私网 CIDR 与虚构测试输入属于程序逻辑，不是个人配置。公开研究资料不包含原始工作站指纹和业务运行记录。

[隐私与发行资产审查](Docs/PRIVACY.md)记录了导入范围和检查方法。第三方模块保留原有版权与许可证；尚未选择项目级开源许可证，公开仓库不等于额外授予统一开源许可，详见 [许可状态](LICENSE-DECISION.md)。
