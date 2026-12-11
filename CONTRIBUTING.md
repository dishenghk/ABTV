# Contributing to ABTV

欢迎提交 Issue 和 Pull Request！

## 开发流程

1. Fork 本仓库并克隆到本地。
2. 运行 `./scripts/bootstrap.sh` 生成 `ABTV.xcodeproj` 工程。
3. 提交 PR 前请确保：
   - 所有单元测试通过（`xcodebuild test`）；
   - 未将个人 `DEVELOPMENT_TEAM`、私有登录凭据、逆向参考文件或第三方版权/商标素材提交到仓库；
   - 新增的核心逻辑（网络解析、媒体加载、播放控制、认证会话等）附带单元测试。
