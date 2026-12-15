# CS2Unified_L4D2 @VERSION@ 安装说明（Windows / SourceMod 1.12）

> 本包是 L4D2 **服务器部署包 + 可选客户端组件**。服务器侧是**三个插件一起**：
> `cs2feel.smx`（手感引擎 0.5.7-m11）+ `cs2movement.smx`（移动 + CS 1.6 模型 0.5.9）+
> `cs2unified.smx`（管理面）。**三件必须同批安装**；缺少一个只会让对应层降级，
> `sm_cs2u_status` 会说明哪层、为什么。
>
> 当前管理面有 **59 个受管参数、8 个菜单上下文**；预设机制已移除，逐项调参并即时持久化。

## 0. 先确认你的用法

### A. 自己开服（listen 或专用服）

按 §1–§5 安装。需要 SourceMod 1.12、MetaMod:Source 1.12、DHooks。

### B. 只进别人的服

不需要安装服务器插件。把数据层 VPK 放到 `left4dead2\addons\`；需要更准确的分离档弹孔时，
再按 `client\README.md` 使用可选的客户端模块。服务器是否启用功能由服主决定。

## 1. 服务器安装（推荐：用脚本）

前置：

- L4D2 **Windows** 服务器（listen 或专用服）；SourceMod 1.12；MetaMod:Source 1.12；DHooks；
- **停服后再复制文件**（`.smx` / VPK 被占用会失败）；
- 先备份 `left4dead2\addons` 与 `left4dead2\cfg`；
- 停用旧的单包 `cs2feel_core.smx`（与本包 `cs2feel.smx` 同装会争抢同一批 ConVar/命令）。

```powershell
# 在解压后的包根目录执行；<DS_DIR> 是包含 srcds.exe 的服务器目录
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>" -DryRun
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>"
```

脚本逐文件备份到 `_backup\<时间戳>\` 并写 `install-manifest.csv`；可编辑的武器速度表只在缺失时安装。

## 2. 手动安装

把以下内容按原路径复制到服务器（目录树中的文件来自本包）：

```text
left4dead2\addons\sourcemod\plugins\cs2feel.smx
left4dead2\addons\sourcemod\plugins\cs2movement.smx
left4dead2\addons\sourcemod\plugins\cs2unified.smx
left4dead2\addons\sourcemod\gamedata\l4d2_cs2feel.txt
left4dead2\addons\sourcemod\gamedata\cs2movement.txt
left4dead2\addons\sourcemod\gamedata\cs16movement.txt
left4dead2\addons\sourcemod\configs\cs2feel\*
left4dead2\addons\sourcemod\configs\cs2movement_weapons.cfg
left4dead2\addons\sourcemod\configs\cs16movement_weapons.cfg
left4dead2\addons\sourcemod\configs\cs2unified\cs2unified.cfg
left4dead2\addons\sourcemod\configs\cs2unified\menu.cfg
left4dead2\addons\sourcemod\configs\cs2unified\cs16_pure.cfg
left4dead2\cfg\sourcemod\cs2movement.cfg
left4dead2\addons\cs2feel_r2_plugin.vpk
```

启动后在日志中确认插件装载与链接（写法以实际版本为准）：

```text
[CS2Feel] FEEL-PKG load feel=0.5.7-m11
[CS2Movement] LOAD version=0.5.9 ...
[cs2unified.smx] ENGINE-LINK bound=1 (library cs2movement)
[cs2unified.smx] FEEL-LINK bound=1 (library cs2feel)
[CS2Unified] LOAD version=@VERSION@ feel=0.5.7-m11 movement=0.5.9
```

`sm plugins list` 中应看到三个插件且没有 `[FAILED]`。`sm_cs2u_status` 的层表显示
`dhooks / feel / movement / cs16 / management`；`cs16` 默认关闭，显示为未启用是正常的。

## 3. 游戏内验收

- 聊天栏输入 **`!cs2u`**（需要 `ADMFLAG_GENERIC`；ROOT 自动包含）。
- 根页第一行“移动源”在 `cs2 → cs1.6 → 原版` 间切换，立即落盘。
- 菜单包含 8 个上下文：根、手感、移动、CS 1.6、本地辅助、视觉、状态、配置。具体页面以
  `configs\cs2unified\menu.cfg` 和 `sm_cs2u_menudump` 为准。
- 59 个受管参数行内循环，点选即写入并持久化；参数改动通过校验后才写入 ConVar。
- 详细布局和鉴权见 `docs\` 下文档。

## 4. 常用命令

```text
sm_cs2u_status                  # 层表与当前状态
sm_cs2u_save                    # 保存全部受管参数
sm_cs2u_reload                  # 重读配置与 menu.cfg
sm_cs2u_rollback                # 回到本次启动后首次修改前的快照
sm_cs2u_set <cvar> <value>      # 单项校验写入并立即持久化
sm_cs2u_weapons                 # 查看/编辑 CS2 移动档武器速度表
sm_cs2u_menudump                # ROOT：打印菜单布局
```

旧的 `sm_cs2u_presets` / `sm_cs2u_preset` 仅返回“预设已移除”的提示。

## 5. 卸载 / 回滚

```powershell
# 默认只预览
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>"
# 按最近一次部署清单恢复
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>" -Apply
```

不要删除包根目录下的 `_backup\`，否则自动回滚会失去依据。卸载后重启服务器。

## 6. 可选客户端组件

`client\` 不进入服务器插件目录，而是给玩家的分发目录。它让分离档下客户端预测的弹孔跟随服务器弹道。
把整个 `client` 文件夹放到游戏目录之外，编辑 `启动 L4D2（含模块）.cmd` 中的 `<GAME_DIR>`，再双击启动。
不安装时服务器侧功能不变，只是弹孔仍按原版方式绘制。使用前请阅读 `client\README.md` 与
`docs\04_客户端组件.md`；它运行在游戏进程内，只应在 `-insecure` / 自己的服务器环境中使用。

## 7. 配置迁移

旧版本的 `cs2unified.cfg` 仍可读取：预设段会被忽略并记录 `CONFIG-LEGACY-PRESETS`；缺少的新参数
沿用 ConVar 默认值。旧 `menu.cfg` 中退役的键会记录 `MENU-CFG-MIGRATE` 并由代码补齐新行。
不要手工同时运行上游旧插件与 `cs2feel.smx`。

## 8. 许可与来源

本项目按 **GNU GPL-3.0** 发布；cs2feel 为项目作者本人作品，作者确认其按 GPL-3.0 发布。第三方来源见
`NOTICE` 与 `LICENSE`。发布包不包含 SourceMod、MetaMod、DHooks 或游戏专用服二进制。
