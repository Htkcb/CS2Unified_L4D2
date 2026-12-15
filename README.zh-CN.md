<p align="center"><img src=".github/assets/banner.png" alt="CS2Unified_L4D2" width="100%"></p>

# CS2Unified_L4D2

**简体中文** | [English](README.md)

面向 Left 4 Dead 2（Windows）的 SourceMod 插件集：把 **CS2 风格的枪械手感**（后坐力、弹道、散布）与 **CS2 / CS 1.6 风格的移动物理**带进 L4D2，并提供统一的双语管理员菜单、持久化配置和诊断。

当前版本：**1.0.82**。仓库是公开快照，不包含开发期内网记录、测试证据、交接文档或历史私有提交。

> 下载与发布：[GitHub Releases](https://github.com/Htkcb/CS2Unified_L4D2/releases)　·　文档入口：[docs](docs/README.md)　·　变更：[CHANGELOG.md](CHANGELOG.md)

---

## 1. 包含什么

三个 **SourceMod 插件必须同批安装、同版本使用**：

| 插件 | 版本 | 作用 |
|---|---|---|
| `cs2feel.smx` | 0.5.7-m11 | 手感引擎：后坐力、扩散、逐发弹道曲线与只读采样接口 |
| `cs2movement.smx` | 0.5.9 | 移动引擎：逐玩家速度、蹲/滑行、受伤/水面减速、CS 1.6 移动模型与 KZ 辅助 |
| `cs2unified.smx` | 1.0.82 | 管理面：8 个菜单上下文、59 个受管参数、配置持久化/回滚、层状态诊断、服务端曳光 |

其余内容：

- `configs/`：手感、移动、武器速度表、受管参数模板与菜单布局；
- `gamedata/`：Windows 版 L4D2 的函数签名与偏移；
- `addon/cs2feel_r2_plugin.vpk`：数据层武器脚本（需要与插件配套部署）；
- `client/` 与 `client_src/`：**可选**客户端组件（原生模块 + 外部启动器及源码），用于让分离档下的客户端预测弹孔跟随服务器弹道；
- `tools/`：构建、静态验收、敏感信息扫描、打包、部署、卸载与权限表生成；
- `tests/`：公开的运行时烟测/测量子集（水速、武器表、环境适配、CS 1.6 测量）。

管理面**不再内置引擎**，也**不再提供一键预设**：逐项调参、即时写盘；旧配置里的预设段只做兼容读取。根页第一行的“移动源”在 `cs2`、`cs1.6`、原版之间切换。

## 2. 运行要求

- Left 4 Dead 2 **Windows** 专用服或本地 listen 服（Linux 不支持）；
- SourceMod **1.12**、MetaMod:Source 1.12；
- **DHooks** 扩展（`cs2movement.smx` 的硬依赖；缺失会拒绝加载并给出原因）；
- 从源码构建时另需 SourceMod 1.12 自带的 `spcomp.exe` 和 `include/`；
- 构建客户端组件时另需 Zig 0.14.1（C 编译器，目标 `x86-windows-gnu`）。

服务端修改涉及原生函数 detour 与游戏内存结构，**游戏更新后签名可能失效**。请只在你有权管理的 `-insecure` / 自建服务器上使用；先在测试服验证，保留备份。公开仓库没有提供对 VAC 服务器兼容性的保证。

## 3. 从源码构建

### 3.1 服务端插件（三个 `.smx`）

```powershell
# 任选其一提供 spcomp.exe：-CompilerPath、$env:CS2U_SPCOMP、同级 Left 4 Dead 2 布局或 PATH
powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 `
  -CompilerPath "<SPCOMP>" -StrictWarnings
```

产物：`build/cs2unified.smx`、`build/cs2movement.smx`、`build/cs2feel.smx`。

`src/` 是公开的完整源码快照，构建**不需要**任何同级私有仓库。`tools/build.ps1` 不再执行上游同步；维护者更新上游源码时应先重新生成并审阅 `src/`，再提交公开变更。

### 3.2 静态验收与脱敏扫描

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1 -CompilerPath "<SPCOMP>"
# 期望结尾：VERIFY PASS (349 checks)

powershell -ExecutionPolicy Bypass -File .\tools\scan_sensitive.ps1
# 期望：SENSITIVE-SCAN PASS

powershell -ExecutionPolicy Bypass -File .\tools\ci.ps1 -CompilerPath "<SPCOMP>"
# 扫描 + 编译 + 349 项静态契约，一条命令给退出码
```

`verify.ps1` 会重新编译三个目标；有编译错误或告警（`-StrictWarnings`）即失败。客户端仓库不含上游私有检查，因此原“上游同步一致性”门改为**公开源码快照完整性**检查；其余拆分契约、接口、菜单、配置与工具检查保留。

### 3.3 客户端组件（可选）

```powershell
powershell -ExecutionPolicy Bypass -File .\client_src\cs2u_client\build.ps1 `
  -Zig "<ZIG_EXE>" -OutDir .\client\bin
```

该步骤会覆盖 `client/bin` 下的 `cs2u_client.dll` 与 `cs2u_launch.exe`。它们是公开仓库跟踪的分发文件；也可以不构建，直接使用仓库内对应源码版本编出的文件。使用方法与风险见 [客户端组件](docs/04_客户端组件.md)。

## 4. 安装与部署

### 4.1 脚本部署（推荐，停服后执行）

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>" -DryRun
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>"
```

`<DS_DIR>` 是包含 `srcds.exe` 与 `left4dead2\` 的目录。脚本会逐文件备份到 `_backup/<时间戳>/` 并写 `install-manifest.csv`；可通过 `-GameDir` 或环境变量 `CS2U_DS_DIR` 指定，仓库不包含任何真实服务器路径。

### 4.2 手动安装

把以下内容放到服务器对应位置（全部来自本仓库）：

```text
left4dead2/addons/sourcemod/plugins/          cs2feel.smx, cs2movement.smx, cs2unified.smx
left4dead2/addons/sourcemod/gamedata/         l4d2_cs2feel.txt, cs2movement.txt, cs16movement.txt
left4dead2/addons/sourcemod/configs/cs2feel/  全部文件
left4dead2/addons/sourcemod/configs/          cs2movement_weapons.cfg, cs16movement_weapons.cfg
left4dead2/addons/sourcemod/configs/cs2unified/  cs2unified.cfg, menu.cfg, cs16_pure.cfg
left4dead2/cfg/sourcemod/cs2movement.cfg
left4dead2/addons/cs2feel_r2_plugin.vpk
```

先停掉旧的 `cs2feel_core.smx`（上游单包版），不要与本包的 `cs2feel.smx` 同装。旧版 `cs2unified.smx` 若仍含内嵌引擎源码，请用本版三件同时替换。启动后 `sm plugins list` 中应有三个插件且无 `[FAILED]`；`sm_cs2u_status` 的层表会显示 `dhooks / feel / movement / cs16 / management` 哪些为 live。

## 5. 使用

- 聊天栏输入 `!cs2u` 打开管理菜单（需要 `ADMFLAG_GENERIC`；ROOT 自动包含）。
- 根页第一行选择移动源；各页面内点选参数行循环取值并立即持久化。
- 常用命令：
  - `sm_cs2u_status`：层表与当前状态；
  - `sm_cs2u_save`：保存当前受管参数；
  - `sm_cs2u_reload`：重读参数与 `menu.cfg`；
  - `sm_cs2u_rollback`：回到本次启动后的第一次修改前快照；
  - `sm_cs2u_set <cvar> <value>`：单项校验写入并持久化；
  - `sm_cs2u_menudump`（ROOT）：打印菜单布局。
- 详细说明：[架构与功能](docs/00_架构与功能.md)、[配置与参数](docs/01_配置与参数.md)、[部署与回滚](docs/02_部署与回滚.md)、[已知限制](docs/05_已知限制.md)。

## 6. 运行时验证

运行时测试需要一台具备 SourceMod 1.12 + DHooks 的 L4D2 Windows 专用服，并用环境变量提供本地环境；仓库不保存真实地址、路径或密码：

```powershell
$env:CS2U_DS_DIR      = "<DS_DIR>"
$env:CS2U_DS_HOST     = "<DS_HOST>"
$env:CS2U_DS_PORT     = "27016"
$env:CS2U_RCON_PASSWORD = "<RCON_PASSWORD>"

# 示例：先构建并部署，再执行公开套件（会自行起停测试服）
powershell -ExecutionPolicy Bypass -File .\tests\water_runtime.ps1
```

可用套件与参数见 [验证与运行](docs/03_验证与运行.md)。公开 CI **只执行静态门**，因为托管环境没有游戏服务端。

## 7. 公开仓库的卫生约定

- 不提交真实令牌、密钥、账号、邮箱、SteamID、主机地址、内网域名、个人绝对路径、数据库连接串或 RCON 密码；
- 环境相关值使用 `<DS_DIR>`、`<DS_HOST>`、`<SPCOMP>`、`<GAME_DIR>`、`<CLIENT_DIR>`、`<ZIG_EXE>` 等占位符或环境变量；
- 不提交 `build/`、`dist/`、`_backup/`、测试结果、日志、`.env` 或本地凭据文件；
- 提交前运行 `tools/scan_sensitive.ps1` 与 `tools/verify.ps1`。

参与方式见 [CONTRIBUTING.md](CONTRIBUTING.md)，安全问题见 [SECURITY.md](SECURITY.md)。第三方组件与许可状态见 [NOTICE](NOTICE)：本项目整体按 **GNU GPL-3.0** 发布（[LICENSE](LICENSE)）。cs2feel 为项目作者本人作品，作者已确认其随本项目按 GPL-3.0 发布。

---

本项目与 Valve Corporation、AlliedModders LLC 无隶属、赞助或背书关系。Left 4 Dead 2、Counter-Strike 2、Steam、SourceMod、MetaMod 是其各自所有者的商标或名称。
