# Multica Proxy Helper

macOS 13+ 的独立菜单栏启动工具。本提交归档 **0.1.0 build 5** 历史回滚源码；不是最新版。

Build 5 保留代理发现、端口检查和环境匹配保护，发现不匹配或多实例时拒绝启动，不自动停止 Daemon。后续 Build 6 增加了有界空闲恢复。

仅导入源码、构建和测试脚本，不包含个人设置、账号、业务日志或官方 Multica 程序。构建依赖由 `Scripts/fetch-python.py` 从固定官方发布包获取；`bash Scripts/test.sh` 运行回归；`bash Scripts/build.sh` 构建测试程序。

历史安装包原样保存在 `v0.1.0-build5` Release。源码归档不意味着可以在任务运行时回滚或重启 Daemon。

项目尚未选择统一开源许可证；公开版本管理不等于声明额外使用授权。第三方依赖遵循各自许可证。
