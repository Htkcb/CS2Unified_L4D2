# CS2Unified_L4D2 玩家版 @VERSION@ 安装说明（Windows / SourceMod 1.12）

> 本包是 **L4D2 玩家版运行时包**：三个插件一起安装
> `cs2feel.smx`（0.5.7-m11）、`cs2movement.smx`（0.5.9）、`cs2unified.smx`（@VERSION@），
> 另带三份 gamedata、配置、数据层 VPK、可选客户端组件与许可/说明文件。
> **玩家版相对开发主线 `main` 裁剪了开发期诊断命令、调试开关、逐帧日志、测量钩子与独立 CS 1.6 模型页**：
> 菜单上下文 **7** 个，受管参数 **45** 项，移动源只有 **原版 / cs2**。

## 0. 安装前准备

- Windows L4D2 专用服或本地 listen 服；
- SourceMod 1.12、MetaMod:Source 1.12、DHooks；
- **先停服**（`.smx` 与 VPK 可能被占用）；
- 备份 `left4dead2\addons`、`left4dead2\cfg` 和现有配置；
- 如装有旧单包 `cs2feel_core.smx`，请停用它，不要与本包 `cs2feel.smx` 同装。

本包不含 `tools/` 目录，按下文手动复制文件即可。若使用源码仓库，可改用 `tools\deploy.ps1`（自带备份/清单）或 `tools\package_player.ps1` 重新生成同样的运行时包。

## 1. 手动安装

解压后，把 `left4dead2\` 下的内容按原路径复制到服务器：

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

> 若服务器已有自调配置，覆盖前请备份 `configs\cs2unified\*.cfg` 与武器表，避免丢失自定义值。旧 `menu.cfg` 中的 CS 1.6 页/模型键会被记录为退役并补齐玩家版布局；旧 `cs2unified.cfg` 中的移动源值 `2` 会迁移为 `1`。

## 2. 启动验收

正常日志（版本/顺序以实际为准）：

```text
[CS2Feel] FEEL-PKG load feel=0.5.7-m11
[CS2Movement] LOAD version=0.5.9 ...
[cs2unified.smx] ENGINE-LINK bound=1 (library cs2movement)
[cs2unified.smx] FEEL-LINK bound=1 (library cs2feel)
[CS2Unified] LOAD version=@VERSION@ feel=0.5.7-m11 movement=0.5.9
```

- `sm plugins list` 中三个插件都应加载，无 `[FAILED]`；
- `sm_cs2u_status` 显示五层表 `dhooks / feel / movement / cs16 / management`；`cs16` 默认关闭，显示 `dead why=cvar-off` 是正常状态；小跳主开关开启时会自动启用所需底层前置；
- 出现 `*-LINK bound=0` 时，优先检查是否只复制了两件或混用了旧版本插件。

## 3. 游戏内使用

- 聊天栏输入 **`!cs2u`**（需要 `ADMFLAG_GENERIC`；ROOT 自动包含）打开 7 个上下文的管理菜单：根、手感、移动 · cs2 模型、本地开挂、视觉与准星、状态与诊断、配置与保存；
- 根页第一行“移动源”在 **原版 / cs2** 之间切换并即时持久化；玩家版不再提供独立 CS 1.6 模型页；
- 45 个受管参数在菜单内行内循环，写入前校验并持久化；
- 小跳/连跳辅助位于“本地开挂 / Local assists”页（个人/全服两组开关，默认关闭），在 cs2 移动源下使用；打开小跳会自动启用所需底层前置；1.0.86 已验证自动连跳与自动小跳可同时开启生效；
- 预设机制已移除：`sm_cs2u_presets` / `sm_cs2u_preset` 只返回已移除提示；
- 常用命令：

```text
sm_cs2u_status
sm_cs2u_save
sm_cs2u_reload
sm_cs2u_rollback
sm_cs2u_set <cvar> <value>
sm_cs2u_weapons
sm_cs2u_env
sm_cs2u_licence
```

开发期命令（如 `sm_cs2u_menudump`、`sm_cs2u_diag`、`sm_cs16_stats`）在玩家版中已移除，旧教程中的这些命令不再适用。

## 4. 可选客户端组件

`client\` 是给玩家的可选目录，放到**游戏目录之外**（例如 `<CLIENT_DIR>\`）；编辑 `启动 L4D2（含模块）.cmd` 中的 `<GAME_DIR>`，再双击启动。它让分离档下客户端预测的弹孔跟随服务器弹道；不安装时服务器插件照常运行。使用前请读 `client\README.md` 与在线文档；它运行在游戏进程内，只应在 `-insecure` / 自建服务器环境使用。

## 5. 卸载

停服后删除本包安装的：

- `plugins\` 下的 `cs2feel.smx`、`cs2movement.smx`、`cs2unified.smx`；
- `gamedata\` 下的 `l4d2_cs2feel.txt`、`cs2movement.txt`、`cs16movement.txt`；
- 本包的 `configs\cs2feel\`、`configs\cs2unified\`、`configs\cs2movement*.cfg`、`configs\cs16movement_weapons.cfg` 与 `cfg\sourcemod\cs2movement.cfg`；
- 不再需要数据层时删除 `addons\cs2feel_r2_plugin.vpk`。

如曾备份旧文件，请恢复备份后重启服务器。可选客户端目录直接删除整个 `client` 文件夹即可。

## 6. 已知限制

- 仅 Windows；数据层 VPK 改动后须重新部署并重启；
- 玩家版移除了独立 CS 1.6 模型页和大部分开发/测量工具，不能按开发版教程操作这些命令；
- 真人多客户端菜单体验、多人手感、命中一致性与第三方平台兼容性不在公开 CI 覆盖范围；
- 客户端原生模块为进程内代码，可能触发安全软件告警，不保证 VAC 兼容性。

## 7. 许可

本项目按 **GNU GPL-3.0** 发布（见 `LICENSE`）。cs2feel 为项目作者本人作品，作者确认其随本项目按 GPL-3.0 发布；第三方来源、修改说明与数据层 VPK 的来源说明见 `NOTICE`。发布包不包含 SourceMod、MetaMod、DHooks 或游戏专用服二进制。
