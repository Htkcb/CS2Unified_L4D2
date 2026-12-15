@echo off
rem ---------------------------------------------------------------------------
rem  CS2Unified_L4D2 客户端组件 - 启动器
rem
rem  用法：双击本文件。它会先把 cs2u_client.dll 注入，再启动 L4D2。
rem  想改启动参数：改下面 "--" 后面的那串（保持一行，用 ^ 续行）。
rem  游戏路径不同：改 --game 后面的路径。
rem ---------------------------------------------------------------------------
"%~dp0bin\cs2u_launch.exe" --game "<GAME_DIR>\left4dead2.exe" -- ^
 -heapsize 2097151 -lv -novid -nojoy -tickrate 64 -processheap -high -vulkan -highhpriority -steam
