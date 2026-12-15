# `cs2u_client` — 客户端模块（getter-only，1.0.52）

配合服务器侧 `act:camratio` 的 **CS2 档**使用：让**客户端预测的弹孔**跟着服务器弹道走。
不装也能玩，只是分离档下弹孔仍画在相机方向。

## 它改哪一行代码

源码（`left4dead2_src@c6e36f88`）里同一份 punch 字段有两个消费者：

| 消费者 | 位置 | 读法 |
|---|---|---|
| 相机 | `shared/baseplayer_shared.cpp:1636` | 直接读字段 `m_Local.m_vecPunchAngle` |
| 开火 | `shared/terror/weapons/terrorgun.cpp:942` | 走 getter `GetPunchAngle()` |

所以只改 **getter** 就能得到"相机不动 / 弹道缩放"，而且客户端**预测**那次开火也会跟着缩放
—— 弹孔由客户端预测（`bullet.cpp:806 CreateImpactEffects`，`#ifdef CLIENT_DLL`），于是孔与命中一致。

## 怎么工作

1. 在 `client.dll` 的 `.text` 里找 **唯一一条** `lea eax,[ecx+disp32]; ret` 且 `disp32 == 0x1204`
   （= `m_Local.m_vecPunchAngle`）；找不到或不止一条 → **FAIL-CLOSED**，一个字节都不写。
2. 用 5 字节 `jmp` 盖掉那 7 字节，跳到本地 hook。
3. hook 每次调用从 `ICvar::FindVar("cs2u_aim_ratio")`（**服务器 REPLICATED 下发**）读 `r`，
   返回 `字段 × (1 + r)` 的**线程本地副本**；`r == 0`（原版档）时**原样返回引擎自己的地址**，
   逐位不变。
4. 注册一个只读 cvar `cs2u_client`（值 = 版本号），让服务器能
   `QueryClientConVar("cs2u_client")` 确认模块在跑。

没有 ini、没有文件监视、没有逐发网络流量；`r` 由服务器随结构变化发布。

## 编译

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
# 产出 cs2u_client.dll（i686）+ cs2u_launch.exe（i686，外部装载器）
```

工具链：`zig-x86_64-windows-0.14.1`（`$env:CS2U_ZIG`），`-target x86-windows-gnu`。

## 装载（不改游戏目录）

```powershell
# A. 启动并注入（只传 -insecure，不碰任何游戏文件）
.\cs2u_launch.exe

# B. 注入已在运行的游戏
.\cs2u_launch.exe --attach <pid>

# 日志
<DLL 同目录>\cs2u_client.log     # ATTACH / SITE / INSTALL / RATIO / READY 或 FAIL-CLOSED
```

`cs2u_launch.exe` 只做 `OpenProcess + VirtualAllocEx + WriteProcessMemory +
CreateRemoteThread(LoadLibraryW)`；它**不写**游戏目录、不改 Steam 文件。要卸载：
关掉游戏即可（进程退出即消失），没有任何持久化。

## 风险（必须读）

- 这是**进程内代码**。只在 `-insecure` / 局域网 / 自己服上使用。
- 反作弊只会对"进进程的第三方模块"有意见——**风险不为零**，只是本实现的着地面最小：
  只 patch 一个 7 字节函数、不写字段、不挂 vtable、不改磁盘文件、不注入逐发数据。
- 没有客户端模块的玩家依旧正常：服务器只发布 ratio，读不到就用 0（=原版行为）。

## 静态验证（不需要开游戏）

- 签名唯一性：`cs2u_client.exe` 启动时自己校验；另有 `tests\` 里的等价扫描
  可在当前 `client.dll`（8,305,664 B）上用 `check_site.py` 复核：命中 **1** 处、`disp=0x1204`。
- `m_Local` 偏移与 `FindSendPropInfo("m_Local", "m_vecPunchAngle")` 的一致性属于运行期断言
  （FAIL-CLOSED 只校验签名唯一性；偏移由签名自带的 `disp32` 决定，两者同源）。
