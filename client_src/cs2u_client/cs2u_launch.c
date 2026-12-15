/**
 * cs2u_launch.c -- smallest possible external loader for cs2u_client.dll.
 *
 * It does NOT touch the game directory: the DLL lives next to this EXE, and the
 * only thing that happens is a LoadLibraryW call inside the game process.
 *
 *   cs2u_launch.exe                 launch left4dead2.exe, inject, exit
 *   cs2u_launch.exe --attach PID    inject into an already running game
 *   cs2u_launch.exe --dll PATH      use another DLL path
 *   cs2u_launch.exe --game PATH     use another game executable
 *   cs2u_launch.exe                 no args: inject into a RUNNING game,
 *                                   or start the game and inject (this is the
 *                                   "double-click while playing" case)
 *   cs2u_launch.exe --watch         stay resident and inject into EVERY game
 *                                   start, no matter how it was launched (Steam,
 *                                   a shortcut, -insecure, double click).  The
 *                                   module has nothing to do with -insecure:
 *                                   that flag only disables VAC.
 *   cs2u_launch.exe --no-launch ... pass everything after -- to the game
 *
 * 32-bit EXE on purpose: the injection thread runs inside a 32-bit target, so
 * the code that calls LoadLibraryW must be 32-bit too.  A 32-bit EXE runs fine
 * on 64-bit Windows (WOW64).
 *
 * Risk statement (docs/70 section 4): any in-process module is only safe on
 * -insecure / LAN servers.  Nothing here modifies game files or Steam content.
 *
 * ASCII only.
 */

#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

#define CS2U_DEFAULT_DLL  "cs2u_client.dll"

static int HasModule(DWORD pid, const char* moduleName)
{
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid);
    MODULEENTRY32 me;
    int found = 0;
    if (snap == INVALID_HANDLE_VALUE) return 0;
    me.dwSize = sizeof(me);
    if (Module32First(snap, &me))
    {
        do
        {
            if (_stricmp(me.szModule, moduleName) == 0)
            {
                found = 1;
                break;
            }
        } while (Module32Next(snap, &me));
    }
    CloseHandle(snap);
    return found;
}

static int Inject(DWORD pid, const char* dllPath)
{
    HANDLE proc;
    SIZE_T slen;
    void* remote;
    HMODULE k32;
    FARPROC loadLib;
    HANDLE th;
    DWORD waited;

    proc = OpenProcess(PROCESS_CREATE_THREAD | PROCESS_QUERY_INFORMATION |
                       PROCESS_VM_OPERATION | PROCESS_VM_WRITE | PROCESS_VM_READ,
                       FALSE, pid);
    if (proc == NULL)
    {
        printf("FAIL open process %lu (err %lu)\n", (unsigned long)pid, GetLastError());
        return 0;
    }

    slen = (SIZE_T)(strlen(dllPath) + 1) * sizeof(wchar_t);
    remote = VirtualAllocEx(proc, NULL, slen, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (remote == NULL)
    {
        printf("FAIL VirtualAllocEx (err %lu)\n", GetLastError());
        CloseHandle(proc);
        return 0;
    }

    {
        wchar_t wide[MAX_PATH];
        int n = MultiByteToWideChar(CP_ACP, 0, dllPath, -1, wide, MAX_PATH);
        if (n <= 0 ||
            !WriteProcessMemory(proc, remote, wide, slen, NULL))
        {
            printf("FAIL WriteProcessMemory (err %lu)\n", GetLastError());
            VirtualFreeEx(proc, remote, 0, MEM_RELEASE);
            CloseHandle(proc);
            return 0;
        }
    }

    k32 = GetModuleHandleA("kernel32.dll");
    loadLib = GetProcAddress(k32, "LoadLibraryW");
    if (loadLib == NULL)
    {
        printf("FAIL GetProcAddress(LoadLibraryW)\n");
        VirtualFreeEx(proc, remote, 0, MEM_RELEASE);
        CloseHandle(proc);
        return 0;
    }

    th = CreateRemoteThread(proc, NULL, 0,
                            (LPTHREAD_START_ROUTINE)loadLib, remote, 0, NULL);
    if (th == NULL)
    {
        printf("FAIL CreateRemoteThread (err %lu)\n", GetLastError());
        VirtualFreeEx(proc, remote, 0, MEM_RELEASE);
        CloseHandle(proc);
        return 0;
    }

    waited = WaitForSingleObject(th, 15000);
    CloseHandle(th);
    VirtualFreeEx(proc, remote, 0, MEM_RELEASE);
    CloseHandle(proc);

    if (waited != WAIT_OBJECT_0)
    {
        printf("FAIL injection thread did not finish\n");
        return 0;
    }
    printf("OK injected %s into pid %lu\n", dllPath, (unsigned long)pid);
    return 1;
}

/* ---- watch mode ---------------------------------------------------------
 *
 * The module is injected, it is NOT loaded by the game: `-insecure` only turns
 * VAC off and has no effect on DLL loading, so a plain start of left4dead2.exe
 * runs without it (owner question 2026-12-12 20:2x).  Instead of asking the
 * owner to always start through this launcher, --watch sits in the background
 * and injects into whatever process appears under that image name. */
static DWORD FindPidByName(const char* image)
{
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    PROCESSENTRY32 pe;
    DWORD found = 0;
    if (snap == INVALID_HANDLE_VALUE) return 0;
    pe.dwSize = sizeof(pe);
    if (Process32First(snap, &pe))
    {
        do
        {
            if (_stricmp(pe.szExeFile, image) == 0)
            {
                found = pe.th32ProcessID;
                break;
            }
        } while (Process32Next(snap, &pe));
    }
    CloseHandle(snap);
    return found;
}

static int WatchLoop(const char* dllPath, const char* image)
{
    DWORD pending = 0;      /* pid we are waiting for client.dll on */
    DWORD injected = 0;     /* pid already injected in this run        */
    int announced = 0;

    printf("watch: waiting for %s (ctrl-c to stop)\n", image);
    for (;;)
    {
        DWORD pid = FindPidByName(image);

        if (pid == 0)
        {
            if (injected != 0) printf("watch: pid %lu gone, watching again\n", (unsigned long)injected);
            injected = 0;
            pending = 0;
            announced = 0;
            Sleep(1500);
            continue;
        }

        if (pid != injected && pid != pending)
        {
            if (!announced) { printf("watch: found pid %lu, waiting for client.dll\n", (unsigned long)pid); announced = 1; }
            if (HasModule(pid, "client.dll")) pending = pid;
            Sleep(500);
            continue;
        }

        if (pid == pending)
        {
            if (!HasModule(pid, "client.dll")) { Sleep(500); continue; }
            if (Inject(pid, dllPath)) { injected = pid; pending = 0; }
            else Sleep(2000);
        }
        Sleep(800);
    }
    return 0;
}

int main(int argc, char** argv)
{
    const char* dll = CS2U_DEFAULT_DLL;
    const char* game = "left4dead2.exe";
    int forward = -1;
    int gameSet = 0;
    int watch = 0;
    char dllFull[MAX_PATH];
    char gameFull[MAX_PATH];
    DWORD pid = 0;
    int i;

    if (!GetFullPathNameA(dll, MAX_PATH, dllFull, NULL)) strcpy(dllFull, dll);

    for (i = 1; i < argc; i++)
    {
        if (_stricmp(argv[i], "--dll") == 0 && i + 1 < argc)
        {
            strcpy(dllFull, argv[++i]);
            if (!GetFullPathNameA(dllFull, MAX_PATH, dllFull, NULL)) { /* keep as is */ }
        }
        else if (_stricmp(argv[i], "--game") == 0 && i + 1 < argc)
        {
            strcpy(gameFull, argv[++i]);
            gameSet = 1;
        }
        else if (_stricmp(argv[i], "--attach") == 0 && i + 1 < argc)
            pid = (DWORD)strtoul(argv[++i], NULL, 10);
        else if (_stricmp(argv[i], "--watch") == 0)
            watch = 1;
        else if (strcmp(argv[i], "--") == 0)
            break;
    }

    /* Everything after "--" is forwarded to the game, so the launcher can start
     * it with the same flags the user normally uses (e.g. -vulkan +connect). */
    {
        int k;
        for (k = 1; k < argc; k++)
        {
            if (strcmp(argv[k], "--") == 0) { forward = k; break; }
        }
    }

    if (watch && pid == 0)
        return WatchLoop(dllFull, "left4dead2.exe");

    /* No arguments and a game already running?  Inject into that one.  This is
     * what "double-click the exe while playing" means, and spawning a second
     * copy of the game instead would be the wrong answer. */
    if (!watch && pid == 0 && !gameSet && forward < 0)
    {
        DWORD running = FindPidByName("left4dead2.exe");
        if (running != 0)
        {
            int tries = 0;
            printf("attach: found a running game (pid %lu)\n", (unsigned long)running);
            while (tries++ < 600 && !HasModule(running, "client.dll")) Sleep(100);
            if (!HasModule(running, "client.dll"))
            {
                printf("FAIL client.dll never appeared in pid %lu\n", (unsigned long)running);
                return 2;
            }
            return (Inject(running, dllFull) ? 0 : 2);
        }
    }

    if (pid != 0)
    {
        int tries = 0;
        while (tries++ < 600 && !HasModule(pid, "client.dll")) Sleep(100);
        if (!Inject(pid, dllFull)) return 2;
        return 0;
    }

    /* Launch mode: start the game, wait for client.dll, then inject. */
    /* Only resolve the default here: resolving unconditionally clobbered an
     * explicit --game back to the bare "left4dead2.exe" (measured 2026-12-12). */
    if (!gameSet)
    {
        if (GetFullPathNameA(game, MAX_PATH, gameFull, NULL) == 0)
            strcpy(gameFull, game);
    }
    {
        STARTUPINFOA si;
        PROCESS_INFORMATION pi;
        char cmd[MAX_PATH * 2];
        int tries;

        ZeroMemory(&si, sizeof(si));
        si.cb = sizeof(si);
        ZeroMemory(&pi, sizeof(pi));
        _snprintf(cmd, sizeof(cmd) - 1, "\"%s\" -insecure", gameFull);
        cmd[sizeof(cmd) - 1] = '\0';
        if (forward > 0)
        {
            size_t used = strlen(cmd);
            for (i = forward + 1; i < argc && used + 260 < sizeof(cmd); i++)
            {
                _snprintf(cmd + used, sizeof(cmd) - used - 1, " %s", argv[i]);
                cmd[sizeof(cmd) - 1] = '\0';
                used = strlen(cmd);
            }
        }

        if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
        {
            printf("FAIL CreateProcess %s (err %lu)\n", gameFull, GetLastError());
            return 2;
        }
        CloseHandle(pi.hThread);
        printf("launched pid %lu (waiting for client.dll)\n", (unsigned long)pi.dwProcessId);

        for (tries = 0; tries < 600; tries++)
        {
            if (HasModule(pi.dwProcessId, "client.dll")) break;
            if (WaitForSingleObject(pi.hProcess, 100) == WAIT_OBJECT_0)
            {
                printf("FAIL game exited before client.dll loaded\n");
                CloseHandle(pi.hProcess);
                return 2;
            }
        }
        if (tries >= 600)
        {
            printf("FAIL client.dll never appeared\n");
            CloseHandle(pi.hProcess);
            return 2;
        }
        if (!Inject(pi.dwProcessId, dllFull))
        {
            CloseHandle(pi.hProcess);
            return 2;
        }
        CloseHandle(pi.hProcess);
    }
    return 0;
}
