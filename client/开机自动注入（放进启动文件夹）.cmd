@echo off
rem ---------------------------------------------------------------------------
rem  常驻监视模式：之后无论你怎么启动游戏（Steam / 快捷方式 / -insecure / 双击），
rem  只要 left4dead2.exe 出现，就会自动注入 cs2u_client.dll。
rem
rem  想开机自启：把本文件的快捷方式丢进
rem    %APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup
rem  想取消：删掉那个快捷方式，或结束 cs2u_launch.exe 进程。
rem ---------------------------------------------------------------------------
"%~dp0bin\cs2u_launch.exe" --watch
