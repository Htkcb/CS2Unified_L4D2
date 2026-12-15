# 参与贡献

感谢你改进 CS2Unified_L4D2。这个仓库是公开的**玩家版快照**，提交前请保证变更**可独立构建、可静态验收、不重新引入已裁剪的开发仪器，且不包含任何私有环境信息**。

## 开发环境

- Windows + PowerShell 5.1（或兼容的 PowerShell）；
- SourceMod 1.12 的 `spcomp.exe` 与 `include/`；
- 仅修改客户端模块时需要 Zig 0.14.1；
- 运行时测试另需 L4D2 Windows 专用服、MetaMod:Source 1.12、SourceMod 1.12 与 DHooks。

不要把 SourceMod/游戏二进制、真实测试服地址、RCON 密码或本地日志目录提交到仓库。

## 修改前

1. 先读 [docs/00_架构与功能.md](docs/00_架构与功能.md) 理解三插件边界与回调顺序；
2. 修改参数、菜单或配置时同时读 [docs/01_配置与参数.md](docs/01_配置与参数.md) 与 `tools/verify.ps1` 中对应契约；
3. `src/cs2u_engine_link.sp`、`cs2u_feel_link.sp` 与链接契约片段由 `tools/link_contract.json` 约束。修改契约时用 `tools/gen_engine_link.ps1` 重新生成，不要只手改生成片段；
4. `src/` 是规范源码快照；不要引入对同级私有仓库的构建依赖。

## 本地检查

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\scan_sensitive.ps1
powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1 -CompilerPath "<SPCOMP>"
powershell -ExecutionPolicy Bypass -File .\tools\ci.ps1 -CompilerPath "<SPCOMP>"
# 或分项：scan_sensitive.ps1 / verify.ps1 / build_release.ps1 / package_player.ps1
```

- 期望结果：`SENSITIVE-SCAN PASS`、`VERIFY PASS (348 checks)` 与 `CI PASS`（静态契约项数以实际输出为准）。
- `verify.ps1` 会以 `-StrictWarnings` 编译 `cs2unified`、`cs2movement`、`cs2feel`；任何编译告警必须消除。`build_release.ps1` 再用 `spcomp -E` 构建，并扫描 17 类已裁剪的开发仪器模式，命中即失败。
- 修改客户端源码后运行 `client_src/cs2u_client/build.ps1 -Zig "<ZIG_EXE>" -OutDir .\client\bin`，并在变更说明中记录构建工具链与验证结果。
- 运行时测试需要自己的环境，见 [docs/03_验证与运行.md](docs/03_验证与运行.md)。公开 CI 只跑扫描、静态验证与发布构建。
- 不要从开发主线复制已裁剪的命令、调试开关或逐帧日志回玩家版；裁剪口径见 [docs/release/PLAYER_RELEASE.md](docs/release/PLAYER_RELEASE.md)。

## 提交规范

- 提交信息写清“改了什么、为什么、怎么验证”；
- 不提交 `build/`、`dist/`、`_backup/`、`tests/results/`、`*.smx`、日志、`.env`、本地凭据或编辑器目录（见 `.gitignore`）；玩家发布包由 `tools/package_player.ps1` 生成到被忽略的 `dist/`；
- 保留现有版权/许可头与 `NOTICE` 中的来源说明；
- 更新的文档与 README 必须与实际命令和版本一致，不要声称未在公开环境执行的运行时结果；
- 不要提交真实令牌、邮箱、SteamID、主机地址、内网域名、个人绝对路径或数据库连接串；一律使用占位符或环境变量；
- 对涉及许可状态、安全/反作弊边界或客户端注入功能的变更，请在 PR 中明确说明验证范围与风险。

## 许可

提交贡献即表示你同意以本项目的 **GPL-3.0** 许可发布该贡献，并确认你有权按此许可提交。第三方组件的许可状态见 [NOTICE](NOTICE)。
