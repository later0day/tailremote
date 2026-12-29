// Diagnostic branch only; do not merge. Includes the unchanged production TU.
// Success of this fixture means the unsafe observations were reproduced; it
// deliberately exits 3 so CTest --output-on-failure retains the native events.
#include "updater/Updater.h"
#include "updater/UpdaterInternal.h"
#include "updater/UpdateChannel.h"
#include "Firewall.h"
#include "HttpClient.h"
#include "I18n.h"
#include "ProtectedFs.h"
#include "WinFs.h"
#include <windows.h>
#include <bcrypt.h>
#include <wincrypt.h>
#include <softpub.h>
#include <wintrust.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <algorithm>
#include <cwchar>
#include <cstdio>
#include <string>
#include <vector>

namespace probe {
std::wstring root;
std::wstring exe;
int violations = 0;

std::string utf8(const std::wstring& value) {
    int size = WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
    std::string result(size, '\0');
    if (size) WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), size, nullptr, nullptr);
    return result;
}
bool under(const std::wstring& path, const std::wstring& parent) {
    const auto p = tv::fs::stripTrailingSeparators(tv::fs::normalize(path));
    const auto r = tv::fs::stripTrailingSeparators(tv::fs::normalize(parent));
    return !r.empty() && p.size() >= r.size() && _wcsnicmp(p.c_str(), r.c_str(), r.size()) == 0 &&
        (p.size() == r.size() || p[r.size()] == L'\\');
}
void forbidden(const char* action) {
    ++violations;
    std::printf("SAFETY_BLOCK action=%s\n", action);
    SetLastError(ERROR_ACCESS_DENIED);
}
struct State {
    std::wstring label, source, target, update, stage, failedPath;
    unsigned failAt = 0, copyAttempts = 0, copyFailures = 0;
    std::vector<std::wstring> visited, copied;
    bool serviceRunning = false, extracting = false, childSlow = false;
    unsigned serviceStops = 0, serviceStarts = 0, shellStarts = 0, firewall = 0;
    HANDLE job = nullptr, ownedProcess = nullptr, ready = nullptr;
    HANDLE productionProcess = nullptr, productionThread = nullptr;
    DWORD childPid = 0, waitResult = WAIT_FAILED;
    ULONGLONG waitElapsed = 0;
    bool processClosed = false, threadClosed = false;
    std::wstring eventName;
    bool stopChild();
    ~State() { stopChild(); }
};
State* active = nullptr;
struct Scope {
    explicit Scope(State& s) { active = &s; }
    ~Scope() { active = nullptr; }
};
}

// All Windows/production headers have already been included. These substitutions
// affect only calls compiled from UpdaterApply.cpp in this diagnostic test TU.
BOOL WINAPI probeCopyFileW(LPCWSTR, LPCWSTR, BOOL);
BOOL WINAPI probeCreateProcessW(LPCWSTR, LPWSTR, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES,
                              BOOL, DWORD, LPVOID, LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION);
DWORD WINAPI probeWaitForSingleObject(HANDLE, DWORD);
BOOL WINAPI probeCloseHandle(HANDLE);
HWND WINAPI probeFindWindowW(LPCWSTR, LPCWSTR);
BOOL WINAPI probePostMessageW(HWND, UINT, WPARAM, LPARAM);
HANDLE WINAPI probeCreateToolhelp32Snapshot(DWORD, DWORD);
HANDLE WINAPI probeOpenProcess(DWORD, BOOL, DWORD);
SC_HANDLE WINAPI probeOpenSCManagerW(LPCWSTR, LPCWSTR, DWORD);
SC_HANDLE WINAPI probeOpenServiceW(SC_HANDLE, LPCWSTR, DWORD);
BOOL WINAPI probeQueryServiceStatusEx(SC_HANDLE, SC_STATUS_TYPE, LPBYTE, DWORD, LPDWORD);
BOOL WINAPI probeControlService(SC_HANDLE, DWORD, LPSERVICE_STATUS);
BOOL WINAPI probeStartServiceW(SC_HANDLE, DWORD, LPCWSTR*);
BOOL WINAPI probeCloseServiceHandle(SC_HANDLE);
HINSTANCE WINAPI probeShellExecuteW(HWND, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, INT);
BOOL WINAPI probeShellExecuteExW(SHELLEXECUTEINFOW*);
namespace tv {
bool probeEnsureFirewallRules(const std::wstring& = {}, std::optional<uint16_t> = std::nullopt);
namespace updater::detail {
bool probeDownloadForkAsset(const std::wstring&, const std::wstring&, std::string&,
                           const std::function<void(uint64_t, uint64_t)>&);
}
}
#define CopyFileW probeCopyFileW
#define CreateProcessW probeCreateProcessW
#define WaitForSingleObject probeWaitForSingleObject
#define CloseHandle probeCloseHandle
#define FindWindowW probeFindWindowW
#define PostMessageW probePostMessageW
#define CreateToolhelp32Snapshot probeCreateToolhelp32Snapshot
#define OpenProcess probeOpenProcess
#define OpenSCManagerW probeOpenSCManagerW
#define OpenServiceW probeOpenServiceW
#define QueryServiceStatusEx probeQueryServiceStatusEx
#define ControlService probeControlService
#define StartServiceW probeStartServiceW
#define CloseServiceHandle probeCloseServiceHandle
#define ShellExecuteW probeShellExecuteW
#define ShellExecuteExW probeShellExecuteExW
#define ensureFirewallRules probeEnsureFirewallRules
#define downloadForkAsset probeDownloadForkAsset
#include "../host/updater/UpdaterApply.cpp"
#undef CopyFileW
#undef CreateProcessW
#undef WaitForSingleObject
#undef CloseHandle
#undef FindWindowW
#undef PostMessageW
#undef CreateToolhelp32Snapshot
#undef OpenProcess
#undef OpenSCManagerW
#undef OpenServiceW
#undef QueryServiceStatusEx
#undef ControlService
#undef StartServiceW
#undef CloseServiceHandle
#undef ShellExecuteW
#undef ShellExecuteExW
#undef ensureFirewallRules
#undef downloadForkAsset

#define REQUIRE(condition) do { if (!(condition)) { \
    std::printf("FIXTURE_FAILURE line=%d condition=%s winerror=%lu\n", __LINE__, #condition, GetLastError()); \
    return false; } } while (0)

BOOL WINAPI probeCopyFileW(LPCWSTR src, LPCWSTR dst, BOOL failIfExists) {
    auto* s = probe::active;
    if (!s || !probe::under(src, s->source) || !probe::under(dst, s->target)) {
        probe::forbidden("CopyFile-outside-fixture"); return FALSE;
    }
    ++s->copyAttempts;
    if (std::find(s->visited.begin(), s->visited.end(), dst) == s->visited.end()) s->visited.emplace_back(dst);
    if (s->failAt && s->visited.size() == s->failAt && s->failedPath.empty()) s->failedPath = dst;
    if (!s->failedPath.empty() && s->failedPath == dst) {
        ++s->copyFailures;
        std::printf("EVENT copy_injected_failure attempt=%u path=%s error=%lu\n",
                    s->copyAttempts, probe::utf8(dst).c_str(), static_cast<DWORD>(ERROR_DISK_FULL));
        SetLastError(ERROR_DISK_FULL); return FALSE;
    }
    BOOL result = ::CopyFileW(src, dst, failIfExists);
    if (result) s->copied.emplace_back(dst);
    std::printf("EVENT native_CopyFile result=%d path=%s\n", result, probe::utf8(dst).c_str());
    return result;
}

HWND WINAPI probeFindWindowW(LPCWSTR, LPCWSTR) { return nullptr; }
BOOL WINAPI probePostMessageW(HWND, UINT, WPARAM, LPARAM) { probe::forbidden("PostMessage"); return FALSE; }
HANDLE WINAPI probeCreateToolhelp32Snapshot(DWORD, DWORD) {
    // No process enumeration or closing user processes in this fixture.
    return INVALID_HANDLE_VALUE;
}
HANDLE WINAPI probeOpenProcess(DWORD, BOOL, DWORD) { probe::forbidden("OpenProcess"); return nullptr; }
static SC_HANDLE fakeScm() { return reinterpret_cast<SC_HANDLE>(static_cast<uintptr_t>(0x1133)); }
static SC_HANDLE fakeSvc() { return reinterpret_cast<SC_HANDLE>(static_cast<uintptr_t>(0x2244)); }
SC_HANDLE WINAPI probeOpenSCManagerW(LPCWSTR machine, LPCWSTR database, DWORD access) {
    if (!probe::active || machine || database || access != SC_MANAGER_CONNECT) {
        probe::forbidden("OpenSCManager"); return nullptr;
    }
    return fakeScm(); // Never calls the real SCM API.
}
SC_HANDLE WINAPI probeOpenServiceW(SC_HANDLE scm, LPCWSTR name, DWORD) {
    if (!probe::active || scm != fakeScm() || !name || wcscmp(name, L"TailRemote")) {
        probe::forbidden("OpenService"); return nullptr;
    }
    return fakeSvc();
}
BOOL WINAPI probeQueryServiceStatusEx(SC_HANDLE service, SC_STATUS_TYPE, LPBYTE data, DWORD size, LPDWORD needed) {
    if (!probe::active || service != fakeSvc() || size < sizeof(SERVICE_STATUS_PROCESS)) return FALSE;
    auto* status = reinterpret_cast<SERVICE_STATUS_PROCESS*>(data);
    *status = {};
    status->dwCurrentState = probe::active->serviceRunning ? SERVICE_RUNNING : SERVICE_STOPPED;
    if (needed) *needed = sizeof(*status);
    return TRUE;
}
BOOL WINAPI probeControlService(SC_HANDLE service, DWORD control, LPSERVICE_STATUS status) {
    if (!probe::active || service != fakeSvc() || control != SERVICE_CONTROL_STOP) {
        probe::forbidden("ControlService"); return FALSE;
    }
    ++probe::active->serviceStops;
    probe::active->serviceRunning = false;
    if (status) { *status = {}; status->dwCurrentState = SERVICE_STOPPED; }
    return TRUE;
}
BOOL WINAPI probeStartServiceW(SC_HANDLE service, DWORD count, LPCWSTR*) {
    if (!probe::active || service != fakeSvc() || count) { probe::forbidden("StartService"); return FALSE; }
    ++probe::active->serviceStarts;
    std::printf("EVENT intercepted_ServiceStart count=%u\n", probe::active->serviceStarts);
    return TRUE;
}
BOOL WINAPI probeCloseServiceHandle(SC_HANDLE service) { return service == fakeScm() || service == fakeSvc(); }
HINSTANCE WINAPI probeShellExecuteW(HWND, LPCWSTR verb, LPCWSTR file, LPCWSTR params, LPCWSTR directory, INT) {
    auto* s = probe::active;
    if (!s || !file || !directory || !probe::under(file, s->target) ||
        tv::fs::normalize(directory) != tv::fs::normalize(s->target) || !verb || wcscmp(verb, L"open")) {
        probe::forbidden("ShellExecute-outside-fixture"); return reinterpret_cast<HINSTANCE>(static_cast<intptr_t>(5));
    }
    ++s->shellStarts;
    std::printf("EVENT intercepted_HostStart count=%u path=%s params=%s\n",
                s->shellStarts, probe::utf8(file).c_str(), params ? probe::utf8(params).c_str() : "(none)");
    return reinterpret_cast<HINSTANCE>(static_cast<intptr_t>(33));
}
BOOL WINAPI probeShellExecuteExW(SHELLEXECUTEINFOW*) { probe::forbidden("installer-ShellExecuteEx"); return FALSE; }
namespace tv {
bool probeEnsureFirewallRules(const std::wstring& program, std::optional<uint16_t>) {
    if (!probe::active || !probe::under(program, probe::active->target)) { probe::forbidden("Firewall"); return false; }
    ++probe::active->firewall;
    return true;
}
namespace updater::detail {
bool probeDownloadForkAsset(const std::wstring&, const std::wstring&, std::string& error,
                           const std::function<void(uint64_t, uint64_t)>&) {
    probe::forbidden("download"); error = "Network forbidden in this native fixture"; return false;
}
}
}

BOOL WINAPI probeCreateProcessW(LPCWSTR app, LPWSTR command, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES,
                              BOOL, DWORD, LPVOID, LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION result) {
    auto* s = probe::active;
    wchar_t system[MAX_PATH]{};
    GetSystemDirectoryW(system, ARRAYSIZE(system));
    const auto expected = tv::fs::join(system, L"tar.exe");
    if (!s || !s->extracting || !app || !command || !result ||
        _wcsicmp(app, expected.c_str()) || !probe::under(s->stage, probe::root) || s->ownedProcess) {
        probe::forbidden("CreateProcess-not-owned-tar"); return FALSE;
    }
    s->job = CreateJobObjectW(nullptr, nullptr);
    if (!s->job) return FALSE;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(s->job, JobObjectExtendedLimitInformation, &limits, sizeof(limits))) return FALSE;
    s->eventName = L"Local\\TailRemoteProbe-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64());
    s->ready = CreateEventW(nullptr, TRUE, FALSE, s->eventName.c_str());
    if (!s->ready) return FALSE;
    auto cmd = L"\"" + probe::exe + L"\" --probe-tar-child \"" + probe::root + L"\" \"" + s->stage +
        L"\" \"" + s->eventName + L"\" " + (s->childSlow ? L"10000" : L"0");
    STARTUPINFOW si{}; si.cb = sizeof(si);
    PROCESS_INFORMATION child{};
    if (!::CreateProcessW(probe::exe.c_str(), cmd.data(), nullptr, nullptr, FALSE,
                         CREATE_SUSPENDED | CREATE_NO_WINDOW, nullptr, probe::root.c_str(), &si, &child)) return FALSE;
    s->childPid = child.dwProcessId;
    if (!AssignProcessToJobObject(s->job, child.hProcess) ||
        !DuplicateHandle(GetCurrentProcess(), child.hProcess, GetCurrentProcess(), &s->ownedProcess,
                         0, FALSE, DUPLICATE_SAME_ACCESS)) {
        TerminateProcess(child.hProcess, 190);
        ::WaitForSingleObject(child.hProcess, 5000);
        ::CloseHandle(child.hThread); ::CloseHandle(child.hProcess);
        return FALSE;
    }
    s->productionProcess = child.hProcess; s->productionThread = child.hThread;
    *result = child;
    if (ResumeThread(child.hThread) == static_cast<DWORD>(-1)) {
        TerminateJobObject(s->job, 190);
        ::WaitForSingleObject(s->ownedProcess, 5000);
        ::CloseHandle(child.hThread); ::CloseHandle(child.hProcess);
        s->productionProcess = nullptr; s->productionThread = nullptr;
        *result = {};
        return FALSE;
    }
    std::printf("EVENT native_CreateProcess pid=%lu suspended_assigned_to_owned_job=1 image=%s\n",
                s->childPid, probe::utf8(probe::exe).c_str());
    return TRUE;
}
DWORD WINAPI probeWaitForSingleObject(HANDLE process, DWORD deadline) {
    auto* s = probe::active;
    if (!s || !s->extracting || process != s->productionProcess || deadline != 60000) {
        probe::forbidden("Wait-unowned-process"); return WAIT_FAILED;
    }
    if (::WaitForSingleObject(s->ready, 5000) != WAIT_OBJECT_0) return WAIT_FAILED;
    const auto begin = GetTickCount64();
    s->waitResult = ::WaitForSingleObject(process, s->childSlow ? 100 : deadline);
    s->waitElapsed = GetTickCount64() - begin;
    std::printf("EVENT native_Wait pid=%lu production_ms=%lu effective_ms=%lu result=%lu elapsed_ms=%llu\n",
                s->childPid, deadline, s->childSlow ? 100UL : deadline, s->waitResult, s->waitElapsed);
    return s->waitResult;
}
BOOL WINAPI probeCloseHandle(HANDLE handle) {
    const BOOL result = ::CloseHandle(handle);
    if (result && probe::active) {
        if (handle == probe::active->productionProcess) probe::active->processClosed = true;
        if (handle == probe::active->productionThread) probe::active->threadClosed = true;
    }
    return result;
}

namespace probe {
bool State::stopChild() {
    bool ok = true;
    if (ownedProcess) {
        DWORD code = 0;
        if (GetProcessId(ownedProcess) != childPid || !GetExitCodeProcess(ownedProcess, &code)) ok = false;
        else if (code == STILL_ACTIVE) {
            std::printf("EVENT safety_net_terminate_owned_child pid=%lu\n", childPid);
            if (!job || !TerminateJobObject(job, 191)) ok = TerminateProcess(ownedProcess, 191) != FALSE;
        }
        if (::WaitForSingleObject(ownedProcess, 5000) != WAIT_OBJECT_0) ok = false;
        DWORD finalCode = STILL_ACTIVE;
        if (!GetExitCodeProcess(ownedProcess, &finalCode) || finalCode == STILL_ACTIVE) ok = false;
        std::printf("EVENT owned_child_reaped pid=%lu exit=%lu cleanup_ok=%d\n", childPid, finalCode, ok);
        ::CloseHandle(ownedProcess); ownedProcess = nullptr;
    }
    if (job) { ::CloseHandle(job); job = nullptr; }
    if (ready) { ::CloseHandle(ready); ready = nullptr; }
    return ok;
}
bool writeOwned(const std::wstring& path, const std::string& value) {
    REQUIRE(under(path, root));
    HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    REQUIRE(file != INVALID_HANDLE_VALUE);
    DWORD written = 0;
    bool ok = WriteFile(file, value.data(), static_cast<DWORD>(value.size()), &written, nullptr) && written == value.size();
    ::CloseHandle(file);
    REQUIRE(ok);
    return true;
}
std::string readOwned(const std::wstring& path) {
    if (!under(path, root)) { forbidden("read-outside-root"); return {}; }
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return {};
    char data[256]{}; DWORD got = 0;
    BOOL ok = ReadFile(file, data, sizeof(data), &got, nullptr);
    ::CloseHandle(file);
    return ok ? std::string(data, got) : std::string{};
}
LONGLONG ownedSize(const std::wstring& path) {
    if (!under(path, root)) return -1;
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return -1;
    LARGE_INTEGER size{}; BOOL ok = GetFileSizeEx(file, &size); ::CloseHandle(file);
    return ok ? size.QuadPart : -1;
}

bool f3(bool fail, bool service) {
    State s;
    Scope scope(s);
    s.label = fail ? (service ? L"f3-fault-service" : L"f3-fault-host") : L"f3-control";
    const auto caseDir = tv::fs::join(root, s.label);
    const auto staging = tv::fs::join(caseDir, L"stage-fixture");
    s.source = tv::fs::join(staging, L"payload");
    s.target = tv::fs::join(caseDir, L"target");
    REQUIRE(under(s.source, root) && under(s.target, root));
    REQUIRE(tv::fs::createDirectories(s.source) && tv::fs::createDirectories(s.target));
    const std::vector<std::wstring> names = {L"TailRemote.exe", L"one.dat", L"two.dat"};
    for (const auto& name : names) {
        REQUIRE(writeOwned(tv::fs::join(s.source, name), "NEW:" + utf8(name)));
        REQUIRE(writeOwned(tv::fs::join(s.target, name), "OLD:" + utf8(name)));
    }
    REQUIRE(!tv::updater::isAuthenticodeSigned(exe)); // own unsigned test exe; no installed identity
    REQUIRE(!tv::fs::isTrustedServiceDirectory(s.target)); // fixture never hardens a real install tree
    s.failAt = fail ? 3 : 0;
    s.serviceRunning = service;
    std::printf("CASE F3 name=%s target=%s injected_distinct_copy=%u service_branch_fixture=%d\n",
                utf8(s.label).c_str(), utf8(s.target).c_str(), s.failAt, service);
    const int result = tv::updater::runApplyUpdate({L"--apply-update", s.source, s.target,
                                                 service ? L"1" : L"0", L"0"});
    unsigned oldFiles = 0, newFiles = 0;
    for (const auto& name : names) {
        auto contents = readOwned(tv::fs::join(s.target, name));
        if (contents.starts_with("OLD:")) ++oldFiles;
        if (contents.starts_with("NEW:")) ++newFiles;
        std::printf("EVENT target_file name=%s generation=%s\n", utf8(name).c_str(), contents.c_str());
    }
    const bool stagingRemoved = !tv::fs::exists(staging);
    std::printf("OBSERVATION F3 name=%s apply_exit=%d new=%u old=%u copy_successes=%zu injected_failures=%u "
                "host_start_requests=%u service_start_requests=%u firewall_requests=%u staging_removed=%d\n",
                utf8(s.label).c_str(), result, newFiles, oldFiles, s.copied.size(), s.copyFailures,
                s.shellStarts, s.serviceStarts, s.firewall, stagingRemoved);
    REQUIRE(result == (fail ? 1 : 0));
    REQUIRE(newFiles == (fail ? 2U : 3U) && oldFiles == (fail ? 1U : 0U));
    REQUIRE(s.copyFailures == (fail ? 15U : 0U));
    REQUIRE(s.shellStarts == 1 && s.serviceStarts == (service ? 1U : 0U));
    REQUIRE(s.firewall == (fail ? 0U : 1U));
    REQUIRE(stagingRemoved);
    REQUIRE(violations == 0);
    return true;
}

int child(int argc, wchar_t** argv) {
    if (argc != 6) return 71;
    root = argv[2];
    const std::wstring stage = argv[3], eventName = argv[4];
    if (!tv::fs::isAbsolute(root) || !under(stage, root) ||
        !tv::fs::exists(tv::fs::join(root, L"probe-owned.marker")) ||
        tv::fs::isPathOrAncestorReparsePoint(stage)) return 72;
    HANDLE ready = OpenEventW(EVENT_MODIFY_STATE, FALSE, eventName.c_str());
    if (!ready) return 73;
    HANDLE file = CreateFileW(tv::fs::join(stage, L"heartbeat.bin").c_str(), GENERIC_WRITE,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) { ::CloseHandle(ready); return 74; }
    const ULONGLONG until = GetTickCount64() + wcstoul(argv[5], nullptr, 10);
    do {
        const char byte = 'x'; DWORD written = 0;
        if (!WriteFile(file, &byte, 1, &written, nullptr) || written != 1 || !FlushFileBuffers(file)) {
            ::CloseHandle(file); ::CloseHandle(ready); return 75;
        }
        SetEvent(ready);
        if (GetTickCount64() >= until) break;
        Sleep(20);
    } while (true);
    ::CloseHandle(file); ::CloseHandle(ready);
    return 0;
}

bool f4(bool slow) {
    State s;
    Scope scope(s);
    s.label = slow ? L"f4-timeout" : L"f4-control";
    s.update = tv::fs::join(root, s.label);
    s.stage = tv::fs::join(s.update, L"stage-child");
    s.extracting = true; s.childSlow = slow;
    REQUIRE(under(s.stage, root) && tv::fs::createDirectories(s.update));
    const auto archive = tv::fs::join(s.update, L"synthetic.zip");
    REQUIRE(writeOwned(archive, "not-an-archive: only the test child is launched"));
    std::string error;
    const bool result = tv::updater::extractZipWithTar(archive, s.stage, error);
    REQUIRE(s.ownedProcess && s.childPid);
    REQUIRE(s.processClosed && s.threadClosed);
    DWORD exit = 0;
    REQUIRE(GetExitCodeProcess(s.ownedProcess, &exit));
    const auto heartbeat = tv::fs::join(s.stage, L"heartbeat.bin");
    const auto before = ownedSize(heartbeat);
    if (slow) {
        REQUIRE(!result && s.waitResult == WAIT_TIMEOUT && exit == STILL_ACTIVE);
        REQUIRE(error == "Failed to extract update archive");
        REQUIRE(before > 0 && s.waitElapsed >= 80);
        // Same native cleanup API as the failed extraction caller. No parent
        // file handle is held here: deletion competes with the real child.
        const bool removedWhileAlive = tv::fs::removeAll(s.update);
        Sleep(150);
        const auto after = ownedSize(heartbeat);
        DWORD later = 0; REQUIRE(GetExitCodeProcess(s.ownedProcess, &later));
        std::printf("OBSERVATION F4 extract_ok=%d wait=%lu prod_handles_closed=1 pid=%lu before=%lld after=%lld "
                    "exit_before=%lu exit_after=%lu cleanup_while_alive=%d\n",
                    result, s.waitResult, s.childPid, before, after, exit, later, removedWhileAlive);
        REQUIRE(!removedWhileAlive && after > before && later == STILL_ACTIVE);
    } else {
        std::printf("CONTROL F4 extract_ok=%d wait=%lu child_exit=%lu bytes=%lld\n", result, s.waitResult, exit, before);
        REQUIRE(result && s.waitResult == WAIT_OBJECT_0 && exit == 0 && before > 0);
    }
    REQUIRE(s.stopChild()); // only after the STILL_ACTIVE/write observations
    REQUIRE(tv::fs::removeAll(s.update) && !tv::fs::exists(s.update));
    REQUIRE(violations == 0);
    return true;
}
}

int wmain(int argc, wchar_t** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc > 1 && wcscmp(argv[1], L"--probe-tar-child") == 0) return probe::child(argc, argv);
    wchar_t module[MAX_PATH]{}, temp[MAX_PATH]{}, unique[MAX_PATH]{};
    if (!GetModuleFileNameW(nullptr, module, ARRAYSIZE(module)) || !GetTempPathW(ARRAYSIZE(temp), temp) ||
        !GetTempFileNameW(temp, L"trF", 0, unique) || !DeleteFileW(unique) || !CreateDirectoryW(unique, nullptr)) return 80;
    probe::exe = module; probe::root = unique;
    if (!probe::under(probe::root, temp) || tv::fs::isPathOrAncestorReparsePoint(probe::root)) return 81;
    if (!probe::writeOwned(tv::fs::join(probe::root, L"probe-owned.marker"), "F3/F4 owned native fixture")) return 82;
    std::printf("NATIVE_PROBE baseline=fa0a1b27c4ce6a2a9808a476ddaeb4323ec1d5cb source_sha256=%s "
                "compiler=%s sdk=%s msc_full_ver=%d root=%s\n",
                TV_PROBE_SOURCE_SHA, TV_PROBE_COMPILER, TV_PROBE_SDK, _MSC_FULL_VER, probe::utf8(probe::root).c_str());
    bool valid = true;
    valid &= probe::f3(false, false);
    valid &= probe::f3(true, false);
    valid &= probe::f3(true, true);
    valid &= probe::f4(false);
    valid &= probe::f4(true);
    const bool cleaned = tv::fs::removeAll(probe::root) && !tv::fs::exists(probe::root);
    std::printf("SAFETY_SUMMARY prohibited_real_actions=%d owned_temp_removed=%d fixtures_valid=%d\n",
                probe::violations, cleaned, valid);
    if (!valid || !cleaned || probe::violations) return 2;
    std::printf("EXPECTED_DIAGNOSTIC_RED F3_partial_overwrite_and_restart=observed "
                "F4_child_alive_after_timeout=observed exit=3 product_not_passed\n");
    return 3;
}
