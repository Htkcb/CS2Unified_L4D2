# PLAYER RELEASE — 游玩版裁剪记录（PLAYER-RELEASE-TRIM）

标记：**PLAYER-RELEASE-TRIM**

本文件记录公开仓库 `CS2Unified_L4D2.public` 玩家版相对开发主线 `main` 的裁剪口径与版本沿革。当前玩家版：**1.0.86**（`cs2feel` 0.5.7-m11 + `cs2movement` 0.5.9 + `cs2unified` 1.0.86）。

## 0. 基线

| 项 | 值 |
|---|---|
| 开发主线基线 | `main` 1.0.82（同步自上游 1.0.82 代码） |
| 玩家版分支 | `player-release`（`PLAYER-RELEASE-TRIM`） |
| 当前玩家版 | **1.0.86** |
| 构建 | `tools/build_release.ps1`，三插件同批：`cs2unified` / `cs2movement` / `cs2feel` |
| 运行依赖 | L4D2 Windows、SourceMod 1.12、MetaMod:Source 1.12、DHooks |
| 可选客户端 | `client/bin/cs2u_client.dll`（v2.2.0）+ `client/bin/cs2u_launch.exe` |

## 1. 裁剪了什么

### 1.1 开发期命令

玩家版不注册以下开发/测量命令（在 `tools/verify.ps1` 与 `tools/build_release.ps1` 中都有断言，防止合并时回流）：

- CS 1.6 测量床：`sm_cs16_stats`、`sm_cs16_anchor`、`sm_cs16_reset`、`sm_cs16_setpos`、`sm_cs16_probe`、`sm_cs16_forcewish`、`sm_cs16_trace`、`sm_cs16_callrate`、`sm_cs16_addr`；
- CS 1.6 注入/探针：`sm_cs16_fakejump`、`sm_cs16_fakeduck`、`sm_cs16_fakemove`、`sm_cs16_mvlift`、`sm_cs2m_log`；
- 手感自测：`sm_cs2feel_spreadtest`、`sm_cs2feel_recoiltest`、`sm_cs2feel_ballisticstest` 及对应触发入口；
- 移动自测：`sm_cs2movement_selftest`；
- 管理面诊断/回归工具：`sm_cs2u_diag`、`sm_cs2u_menudump`、`sm_cs2u_menuruler`、`sm_cs2u_menusel`，以及菜单“自检”行动行与 `diag_move` 布局键。

保留的运维命令包括：`sm_cs2u_status`、`sm_cs2u_save`、`sm_cs2u_reload`、`sm_cs2u_rollback`、`sm_cs2u_set`、`sm_cs2u_weapons`、`sm_cs2u_env`、`sm_cs2u_licence`、`sm_cs2u_split`、`sm_cs2feel_verify`、`sm_cs2movement_status`、`sm_cs2feel_status` 等。

### 1.2 调试开关、日志与仪器

删除或关闭：

- `cs16movement_debug`、`cs2feel_debug`、`cs2feel_recoil_log`、`cs2feel_ballistics_log`、`cs2movement_debug`、`cs2u_debug` 等开发期开关；
- 逐帧/逐事件写入的 `cs16_trace.log`（POP/TAKEOFF/DUCK/BHOP/JUMP 等行）、`MSTAT`、`M5/M6` 逐发日志、菜单布局转储与自测输出；
- 测量专用 cvar（`cs16movement_stats_every`、`_air_probe`、`_speed_probe`、`_vt_probe`、`_mv_lift*`、`_fake*` 等）及其 detour/计数代码；
- 手感自测函数、移动自测 native、管理面调试镜像输出。

保留 `ACTION` 与 `LogMessage` 产生的最小运营审计（BOOT/LAYERS/AUTH/MENU 迁移等）和状态页的功能诊断行；它们用于排障，不是开发期逐帧转储。

### 1.3 菜单、移动源与参数

- 删除独立 CS 1.6 模型菜单页及其武器表页：菜单上下文 **8 → 7**（root、feel、move、local、visual、status、config）；
- 小跳两项（`cs16movement_duck_pop` / `_duck_pop_mode`）迁移到“移动 · cs2 模型”页最上方；
- 受管参数 **59 → 45**（玩家版不暴露已移除 CS 1.6 页上的模型旋钮；底层 cvar 保留供小跳/连跳实现使用）；
- 移动源仅保留 **0 原版 / 1 cs2**；旧配置中的值 `2` 自动迁移到 `1`，直接设置 `2` 被拒绝并提示；
- 旧 `menu.cfg` 中的 `order.cs16`、`visible.basic` 的 `cs16`、`act:model`、`act:cs16_weapons` 与旧模型键按退役键处理：记录 `MENU-CFG-MIGRATE ... retired`，不整段回退；
- 小跳开关打开时自动启用其底层前置（`cs16movement_enable=1`）；关闭时恢复；
- 本地页（`本地开挂 / Local assists`）在 cs2 移动源下直接可用；小跳/连跳辅助在 cs2 路径下生效，底层仍读取 `cs16movement_*` cvar。

### 1.4 配置与产物

- `configs/cs2movement.cfg` 中删除已不存在的 `cs2movement_debug 0`；
- 玩家包只含运行时文件，不含 `docs/`、`tests/`、`tools/`、`src/`、`patches/`、开发交接与构建缓存；
- 公开仓库的 `src/` 为已经裁剪好的源码快照；生成器与 patch 链不随公开仓库分发，公开构建不依赖私有仓库。

## 2. 保留了哪些开发期能力，以及为什么

| 保留项 | 原因 |
|---|---|
| `cs16movement_engine_friction`、`cs16movement_vel_hook`、`cs16movement_listen_detours` 等行为开关 | 它们是移动写入/监听的分支开关，删除会改变默认行为，超出“去调试代码”的范围 |
| `sm_cs2u_env` 与环境适配页 | 按服务器实际 tick 对齐参数，是运维功能 |
| `sm_cs2u_status` 的层表和 `diag_verify` / `diag_gamedata` / `diag_client` 状态行 | 玩家/服主定位缺包、签名或客户端检测问题的入口 |
| `sm_cs2feel_verify` | gamedata 签名失效时重新校验的运维命令 |
| 小跳/连跳用于玩法判定的计数（CJ/DCJ/MCJ、落地、sustain 等） | 它们参与行为判定，不只是日志 |
| 可选客户端组件 | 分离档下让客户端预测弹孔跟随服务器弹道；服务器插件可独立运行，不装该组件也正常加载 |

## 3. 玩家版沿革（1.0.74 → 1.0.86）

- **1.0.74**：移除 CS 1.6 菜单页，小跳入口迁入 cs2 移动页，受管参数 60 → 45。
- **1.0.75**：本地页自动连跳（bhop）在 cs2 模型路径生效。
- **1.0.76**：移动源去掉 cs1.6，仅剩原版/cs2；本地页在 cs2 源下不再被 cs16 层门控隐藏；开启小跳自动启底层前置；旧值 2 迁移为 cs2。
- **1.0.77**：cs2 模型下的半蹲松键小跳路径。
- **1.0.83**：同步开发主线 1.0.82 的手感/移动修复（tick-aware punch 衰减、AWP/SSG08 view-only 通道、更多武器 punch 表、只读采样接口），同时保留玩家裁剪面。
- **1.0.84**：修正 cs2 源下跳跃高度（跳跃冲量默认 301.993 对应 57u，变更立即作用于 listen host 常量）；支持 cs2 模型下蹲键自动小跳的 0/1/2 档。
- **1.0.85**：cs2 自动连跳改为落地 command 直接起跳，避免落地一拍地面摩擦造成的掉速与视角下沉。
- **1.0.86**：自动连跳辅助改用客户端原始按键判定，避免误清自动小跳注入的 `IN_JUMP`，使自动连跳与自动小跳可以同时开启；受管参数仍 45，菜单上下文仍 7。

## 4. 未在公开环境完成的人机验证

以下内容属于观感/真人操作，公开 CI 不覆盖：

- 真人多客户端下的菜单点击、翻页与落盘体验；
- **1.0.86 在 cs2 移动源下同时开启自动连跳与自动小跳的真人实测**仍标为 `UNVERIFIED`（代码路径与静态断言通过）；
- 不同 tick、延迟与多人环境下的小跳/连跳手感及稳定性；
- 第三方平台或 VAC 服务器兼容性（不提供保证）。

公开的构建、静态验收与本地专用服冒烟结果见仓内发布说明与验证文档。
