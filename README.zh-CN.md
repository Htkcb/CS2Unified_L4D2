<p align="center"><img src=".github/assets/banner.png" alt="CS2Unified_L4D2" width="100%"></p>

# CS2Unified_L4D2 · 玩家版

**简体中文** | [English](README.md)

面向 Left 4 Dead 2（Windows）的 SourceMod 插件集合：把 **CS2 风格的枪械手感**（后坐力、弹道、散布）与 **CS2 风格的移动物理**带进 L4D2，并提供统一的双语管理员菜单、持久化配置和状态诊断。

当前为 **游玩版 1.0.86**（`PLAYER-RELEASE-TRIM`），相对开发主线 `main` 裁剪了开发期诊断命令、调试开关、逐帧日志与测量钩子。公开仓库包含可独立构建的源码、工具与发行包；内部开发记录、测试证据与交接文件不在这里。

> [GitHub Releases](https://github.com/Htkcb/CS2Unified_L4D2/releases) · [文档索引](docs/README.md) · [变更记录](CHANGELOG.md) · [PLAYER-RELEASE 裁剪记录](docs/release/PLAYER_RELEASE.md)
>
> **版本说明**：旧标签 `v1.0.82` 是保留的历史开发主线快照，**不是玩家版**；玩家版请使用 `v1.0.86-player` Release。详见 [v1.0.82 开发快照标记](docs/release/LEGACY_V1.0.82_DEV_SNAPSHOT.md)。

---

## 1. 玩家版包含什么

三个 **SourceMod 插件必须同批安装、同版本使用**：

| 插件 | 版本 | 作用 |
|---|---|---|
| `cs2feel.smx` | 0.5.7-m11 | 手感引擎：后坐力、扩散、逐发弹道曲线与只读采样接口 |
| `cs2movement.smx` | 0.5.9 | 移动引擎：逐玩家速度、蹲/滑行、受伤/水面减速，以及小跳/连跳辅助所需的底层实现 |
| `cs2unified.smx` | 1.0.86 | 管理面：7 个菜单上下文、45 个受管参数、配置持久化/回滚、层状态诊断、服务端曳光 |

其他目录：

- `configs/`：手感数据、移动配置、武器速度表、受管参数模板与菜单布局；
- `gamedata/`：Windows 版 L4D2 函数签名与偏移；
- `addon/cs2feel_r2_plugin.vpk`：数据层武器脚本，需与插件配套部署；
- `client/` 与 `client_src/`：**可选**客户端原生模块、外部启动器及源码，用于让分离档下的客户端预测弹孔跟随服务器弹道；
- `tools/`：发布构建、静态验收、敏感扫描、玩家包打包、源码树部署与卸载；
- `tests/`：公开的运行时测试子集；
- `docs/`：面向玩家版使用与贡献的文档，以及 [PLAYER-RELEASE.md](docs/release/PLAYER_RELEASE.md)。

### 相对开发主线 `main` 的裁剪

- 删除开发期诊断命令：`sm_cs2u_diag`、`sm_cs2u_menudump`、`sm_cs2u_menuruler`、`sm_cs2u_menusel`、CS 1.6 测量/注入命令与自测命令；
- 删除调试/测量 cvar、逐帧 trace 日志、菜单诊断行与开发开关；
- 删除独立 CS 1.6 模型菜单页及其武器表页，菜单由 8 个上下文减为 **7**，受管参数由 59 减为 **45**；
- 移动源只保留 `原版 / cs2`；旧配置中的 `cs1.6` 值迁移为 `cs2`；
- 小跳与连跳辅助仍保留，并在 `cs2` 移动源下生效；其底层仍使用 `cs16movement_*` 相关 cvar；
- 详细清单与保留理由见 [docs/release/PLAYER_RELEASE.md](docs/release/PLAYER_RELEASE.md)。

**不提供**：一键预设、Linux 支持、VAC/第三方平台兼容保证。**保留**：可选客户端原生模块与注入器二进制（见 [客户端组件](docs/04_客户端组件.md)）。

## 2. 运行要求

- Left 4 Dead 2 **Windows** 专用服或本地 listen 服；
- SourceMod **1.12**、MetaMod:Source 1.12；
- **DHooks** 扩展（`cs2movement.smx` 的硬依赖）；
- 从源码构建时另需 SourceMod 1.12 自带的 `spcomp.exe` 与 `include/`；
- 构建客户端组件时另需 Zig 0.14.1（目标 `x86-windows-gnu`）。

服务端插件使用原生 detour 与游戏内存结构，游戏更新可能使 gamedata 签名失效。请先在测试服验证并保留备份；只在你有权管理的 `-insecure` / 自建服务器上使用。本公开仓库不保证在 VAC 服务器可用。

## 3. 从源码构建

```powershell
# 发布构建：-E 警告即错 + 开发仪器残留扫描 + release-manifest.json
powershell -ExecutionPolicy Bypass -File .\tools\build_release.ps1 `
  -CompilerPath "<SPCOMP>"

# 静态验收（348 项；会先编译三个插件）
powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1 -CompilerPath "<SPCOMP>"

# 敏感信息扫描 + 静态验收 + 发布构建
powershell -ExecutionPolicy Bypass -File .\tools\ci.ps1 -CompilerPath "<SPCOMP>"
```

产物：`build/cs2unified.smx`、`build/cs2movement.smx`、`build/cs2feel.smx`。`src/` 是公开的完整源码快照，构建不需要任何同级仓库。

可选客户端组件：

```powershell
powershell -ExecutionPolicy Bypass -File .\client_src\cs2u_client\build.ps1 `
  -Zig "<ZIG_EXE>" -OutDir .\client\bin
```

该命令重建 `client/bin/cs2u_client.dll` 与 `client/bin/cs2u_launch.exe`，并覆盖仓库内对应分发文件。

## 4. 安装与卸载

发行包（Release asset）只包含**运行时文件**：`left4dead2/` 部署树、可选的 `client/`、`INSTALL.md`、`LICENSE`、`NOTICE` 与 README。

### 手动安装（发行包用户）

1. 停止服务器并备份 `left4dead2/addons`、`left4dead2/cfg`；
2. 解压发行包，把 `left4dead2/` 下的内容按原路径复制进服务器；
3. 停用旧的单包 `cs2feel_core.smx`，不要与本包 `cs2feel.smx` 同装；
4. 启动服务器，确认三插件均加载且无 `[FAILED]`，运行 `sm_cs2u_status` 查看层状态。

完整手动文件列表与验收日志见 [安装说明模板](tools/INSTALL_TEMPLATE.md)（发行包内为 `INSTALL.md`）和 [部署与回滚](docs/02_部署与回滚.md)。

### 从源码仓库部署

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>" -DryRun
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>"
```

`<DS_DIR>` 是包含 `srcds.exe` 的目录，也可以使用环境变量 `CS2U_DS_DIR`。脚本会逐文件备份到 `_backup/<时间戳>/`。卸载可预览或按最近清单恢复：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>"
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>" -Apply
```

### 卸载玩家包（手动安装）

停服后删除 `cs2feel.smx`、`cs2movement.smx`、`cs2unified.smx`、三份对应 gamedata、本包配置目录与 `cs2movement.cfg`，再按备份恢复旧文件；若不再使用，可删除 `addon/cs2feel_r2_plugin.vpk`。可选客户端目录位于游戏目录之外，直接删除整个 `client` 文件夹即可。

## 5. 使用

- 聊天栏输入 `!cs2u` 打开管理菜单（需要 `ADMFLAG_GENERIC`；ROOT 自动包含）。
- 根页的“移动源”在 `原版 / cs2` 间切换并立即持久化。
- 常用命令：`sm_cs2u_status`、`sm_cs2u_save`、`sm_cs2u_reload`、`sm_cs2u_rollback`、`sm_cs2u_set <cvar> <value>`、`sm_cs2u_weapons`。
- 开发期命令（如 `sm_cs2u_menudump`、`sm_cs2u_diag`、`sm_cs16_stats`）在玩家版中已移除；旧预设命令只返回已移除提示。
- 详细配置与菜单见 [配置与参数](docs/01_配置与参数.md)。

## 6. 验证与运行

运行时测试需要一台具备 SourceMod 1.12 + DHooks 的 L4D2 Windows 专用服，环境通过变量提供，仓库不保存真实地址、路径或密码：

```powershell
$env:CS2U_DS_DIR        = "<DS_DIR>"
$env:CS2U_DS_HOST       = "<DS_HOST>"
$env:CS2U_DS_PORT       = "27016"
$env:CS2U_RCON_PASSWORD = "<RCON_PASSWORD>"
```

测试入口与限制见 [验证与运行](docs/03_验证与运行.md)。公开 CI 只执行静态扫描、验收与发布构建；真实专用服冒烟需按该文档在本地环境单独执行。

## 7. 公开仓库卫生与许可

- 不提交真实令牌、密钥、账号、邮箱、SteamID、主机地址、内网域名、个人绝对路径、数据库连接串或 RCON 密码；
- 使用 `<DS_DIR>`、`<DS_HOST>`、`<SPCOMP>`、`<GAME_DIR>`、`<ZIG_EXE>`、`<CLIENT_DIR>` 等占位符或环境变量；
- 不提交 `build/`、`dist/`、`_backup/`、测试结果、`.env`、本地凭据或编辑器目录；
- 提交前运行 `tools/scan_sensitive.ps1` 与 `tools/ci.ps1`。

参与方式见 [CONTRIBUTING.md](CONTRIBUTING.md)，安全问题见 [SECURITY.md](SECURITY.md)。第三方来源与许可信息见 [NOTICE](NOTICE)：本项目整体按 **GNU GPL-3.0** 发布（[LICENSE](LICENSE)）；**cs2feel 为项目作者本人作品，作者确认随本项目按 GPL-3.0 发布**。数据层 VPK 含基于 Valve 武器脚本的修改版，再分发时请自行核对适用条款。

---

本项目与 Valve Corporation、AlliedModders LLC 无隶属、赞助或背书关系。Left 4 Dead 2、Counter-Strike 2、Steam、SourceMod、MetaMod 是其各自所有者的商标或名称。
