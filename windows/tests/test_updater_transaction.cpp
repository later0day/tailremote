// Native regression: includes the production TU; all mutations are confined to
// owned temporary fixtures. External service/Host/installer/network APIs are
// intercepted. Exit zero requires the product safety assertions and cleanup.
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
#include <cstddef>
#include <cstring>
#include <string>
#include <vector>

namespace probe {
std::wstring root;
std::wstring exe;
int violations = 0;
bool writeOwned(const std::wstring&, const std::string&);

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
    std::wstring recovery, failRelative, failDirectory;
    unsigned backupCopies = 0, backupFailures = 0, rollbackCopies = 0, rollbackFailures = 0;
    unsigned directoryFailures = 0, hardenMutations = 0;
    std::vector<std::wstring> createdDirectories;
    bool failBackup = false, failRollback = false, failHardening = false;
    bool failAssign = false, failResume = false, failWait = false, unknownRetirement = false;
    bool failCreate = false, failJob = false;
    bool caller = false;
    unsigned hardenCalls = 0, retireRequests = 0;
    unsigned primaryWaitCalls = 0, assignFailures = 0, resumeFailures = 0, queryFailures = 0;
    unsigned createFailures = 0, jobFailures = 0;
    unsigned memberQueries = 0, memberDelayLeft = 0, memberDelayInjected = 0, truncatedLists = 0;
    DWORD lastMemberCount = MAXDWORD, lastAssignedCount = MAXDWORD;
    bool serviceRunning = false, extracting = false, childSlow = false;
    unsigned serviceStops = 0, serviceStarts = 0, shellStarts = 0, firewall = 0;
    HANDLE job = nullptr, ownedProcess = nullptr, ready = nullptr;
    HANDLE productionProcess = nullptr, productionThread = nullptr;
    HANDLE productionJob = nullptr;
    DWORD childPid = 0, waitResult = WAIT_FAILED;
    ULONGLONG waitElapsed = 0;
    bool processClosed = false, threadClosed = false, jobClosed = false;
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
// affect only calls compiled from UpdaterApply.cpp in this regression TU.
BOOL WINAPI probeCopyFileW(LPCWSTR, LPCWSTR, BOOL);
BOOL WINAPI probeCreateDirectoryW(LPCWSTR, LPSECURITY_ATTRIBUTES);
HANDLE WINAPI probeCreateJobObjectW(LPSECURITY_ATTRIBUTES, LPCWSTR);
BOOL WINAPI probeSetInformationJobObject(HANDLE, JOBOBJECTINFOCLASS, LPVOID, DWORD);
BOOL WINAPI probeAssignProcessToJobObject(HANDLE, HANDLE);
DWORD WINAPI probeResumeThread(HANDLE);
BOOL WINAPI probeTerminateJobObject(HANDLE, UINT);
BOOL WINAPI probeTerminateProcess(HANDLE, UINT);
BOOL WINAPI probeQueryInformationJobObject(HANDLE, JOBOBJECTINFOCLASS, LPVOID, DWORD, LPDWORD);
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
namespace fs {
bool probeApplyProtectedInstallSecurity(const std::wstring&, bool, DWORD* = nullptr);
std::wstring probeCreateProtectedStagingDir(const std::wstring&, bool, DWORD* = nullptr);
}
namespace updater::detail {
bool probeDownloadForkAsset(const std::wstring&, const std::wstring&, std::string&,
                           const std::function<void(uint64_t, uint64_t)>&);
}
}
#define CopyFileW probeCopyFileW
#define CreateDirectoryW probeCreateDirectoryW
#define CreateJobObjectW probeCreateJobObjectW
#define SetInformationJobObject probeSetInformationJobObject
#define AssignProcessToJobObject probeAssignProcessToJobObject
#define ResumeThread probeResumeThread
#define TerminateJobObject probeTerminateJobObject
#define TerminateProcess probeTerminateProcess
#define QueryInformationJobObject probeQueryInformationJobObject
#define applyProtectedInstallSecurity probeApplyProtectedInstallSecurity
#define createProtectedStagingDir probeCreateProtectedStagingDir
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
#undef CreateDirectoryW
#undef CreateJobObjectW
#undef SetInformationJobObject
#undef AssignProcessToJobObject
#undef ResumeThread
#undef TerminateJobObject
#undef TerminateProcess
#undef QueryInformationJobObject
#undef applyProtectedInstallSecurity
#undef createProtectedStagingDir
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
    if (!s || !probe::under(src, probe::root) || !probe::under(dst, probe::root)) {
        probe::forbidden("CopyFile-outside-fixture"); return FALSE;
    }
    if (probe::under(src, s->target) &&
        tv::fs::filename(tv::fs::parentPath(dst)).starts_with(L"rollback-")) {
        s->recovery = tv::fs::parentPath(dst);
        if (s->failBackup && s->backupCopies == 2) { ++s->backupFailures; SetLastError(ERROR_DISK_FULL); return FALSE; }
        const BOOL ok = ::CopyFileW(src, dst, failIfExists);
        if (ok) ++s->backupCopies;
        std::printf("EVENT native_backup result=%d path=%s\n", ok, probe::utf8(dst).c_str());
        return ok;
    }
    if (!s->recovery.empty() && probe::under(src, s->recovery) && probe::under(dst, s->target)) {
        if (s->failRollback && !s->copied.empty() && s->copied.front() == dst) {
            ++s->rollbackFailures; SetLastError(ERROR_ACCESS_DENIED); return FALSE;
        }
        const BOOL ok = ::CopyFileW(src, dst, failIfExists);
        if (ok) ++s->rollbackCopies;
        std::printf("EVENT native_restore result=%d path=%s\n", ok, probe::utf8(dst).c_str());
        return ok;
    }
    if (!probe::under(src, s->source) || !probe::under(dst, s->target) || s->recovery.empty() ||
        !tv::fs::isRegularFile(tv::fs::join(s->recovery, L"plan.txt"))) {
        probe::forbidden("CopyFile-before-recovery-plan"); return FALSE;
    }
    ++s->copyAttempts;
    if (std::find(s->visited.begin(), s->visited.end(), dst) == s->visited.end()) s->visited.emplace_back(dst);
    if (s->failAt && s->visited.size() == s->failAt && s->failedPath.empty()) s->failedPath = dst;
    if (!s->failRelative.empty() && _wcsicmp(tv::fs::join(s->target, s->failRelative).c_str(), dst) == 0)
        s->failedPath = dst;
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

BOOL WINAPI probeCreateDirectoryW(LPCWSTR path, LPSECURITY_ATTRIBUTES security) {
    auto* s = probe::active;
    if (!s || !path || !probe::under(path, probe::root)) { probe::forbidden("CreateDirectory-outside-root"); return FALSE; }
    if (!s->failDirectory.empty() && _wcsicmp(path, tv::fs::join(s->target, s->failDirectory).c_str()) == 0) {
        ++s->directoryFailures; SetLastError(ERROR_ACCESS_DENIED); return FALSE;
    }
    const BOOL ok = ::CreateDirectoryW(path, security);
    if (ok && probe::under(path,s->target)) s->createdDirectories.emplace_back(path);
    return ok;
}

HANDLE WINAPI probeCreateJobObjectW(LPSECURITY_ATTRIBUTES security, LPCWSTR name) {
    auto* s = probe::active;
    if (!s || !s->extracting || name || s->productionJob) { probe::forbidden("unowned-job-create"); return nullptr; }
    if (s->failJob) { ++s->jobFailures; SetLastError(ERROR_ACCESS_DENIED); return nullptr; }
    s->productionJob = ::CreateJobObjectW(security, nullptr);
    return s->productionJob;
}
BOOL WINAPI probeSetInformationJobObject(HANDLE job, JOBOBJECTINFOCLASS type, LPVOID info, DWORD size) {
    auto* s = probe::active;
    if (!s || job != s->productionJob || type != JobObjectExtendedLimitInformation ||
        size != sizeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION) ||
        static_cast<JOBOBJECT_EXTENDED_LIMIT_INFORMATION*>(info)->BasicLimitInformation.LimitFlags != JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE) {
        probe::forbidden("unowned-job-limits"); return FALSE;
    }
    return ::SetInformationJobObject(job, type, info, size);
}
BOOL WINAPI probeAssignProcessToJobObject(HANDLE job, HANDLE process) {
    auto* s = probe::active;
    if (!s || job != s->productionJob || process != s->productionProcess) { probe::forbidden("unowned-job-assign"); return FALSE; }
    if (s->failAssign) { ++s->assignFailures; SetLastError(ERROR_ACCESS_DENIED); return FALSE; }
    return ::AssignProcessToJobObject(job, process);
}
DWORD WINAPI probeResumeThread(HANDLE thread) {
    auto* s = probe::active;
    if (!s || thread != s->productionThread) { probe::forbidden("unowned-resume"); return static_cast<DWORD>(-1); }
    if (s->failResume) { ++s->resumeFailures; SetLastError(ERROR_ACCESS_DENIED); return static_cast<DWORD>(-1); }
    return ::ResumeThread(thread);
}
BOOL WINAPI probeTerminateJobObject(HANDLE job, UINT code) {
    auto* s = probe::active;
    if (!s || job != s->productionJob) { probe::forbidden("unowned-job-terminate"); return FALSE; }
    ++s->retireRequests;
    const BOOL ok = ::TerminateJobObject(job, code);
    std::printf("EVENT production_retire_job pid=%lu result=%d\n", s->childPid, ok);
    return ok;
}
BOOL WINAPI probeTerminateProcess(HANDLE process, UINT code) {
    auto* s = probe::active;
    if (!s || process != s->productionProcess) { probe::forbidden("unowned-process-terminate"); return FALSE; }
    ++s->retireRequests;
    return ::TerminateProcess(process, code);
}
BOOL WINAPI probeQueryInformationJobObject(HANDLE job, JOBOBJECTINFOCLASS type, LPVOID info, DWORD size, LPDWORD returned) {
    auto* s = probe::active;
    if (!s || job != s->productionJob) { probe::forbidden("unowned-job-query"); return FALSE; }
    if (s->unknownRetirement) {
        ++s->queryFailures;
        if (s->queryFailures == 1) std::printf("EVENT injected_job_query_failure pid=%lu\n",s->childPid);
        SetLastError(ERROR_ACCESS_DENIED); return FALSE;
    }
    const BOOL ok = ::QueryInformationJobObject(job, type, info, size, returned);
    const DWORD error = ok ? ERROR_SUCCESS : GetLastError();
    if (type == JobObjectBasicProcessIdList && ok) {
        ++s->memberQueries;
        auto* list = static_cast<JOBOBJECT_BASIC_PROCESS_ID_LIST*>(info);
        const DWORD actual = list->NumberOfProcessIdsInList;
        bool injected = false;
        if (s->memberDelayLeft && actual <= 1 && list->NumberOfAssignedProcesses == actual &&
            size >= offsetof(JOBOBJECT_BASIC_PROCESS_ID_LIST,ProcessIdList)+(actual+1)*sizeof(ULONG_PTR)) {
            // Negative control only: first report an extra member, then a
            // truncated list. Both must be rejected before a complete list.
            // No process is opened or killed by this synthetic membership.
            if (s->memberDelayLeft == 2) {
                const ULONG_PTR extra = GetCurrentProcessId();
                auto* slot = static_cast<BYTE*>(info)+offsetof(JOBOBJECT_BASIC_PROCESS_ID_LIST,ProcessIdList)+actual*sizeof(ULONG_PTR);
                std::memcpy(slot,&extra,sizeof(extra));
                list->NumberOfAssignedProcesses = list->NumberOfProcessIdsInList = actual+1;
            } else {
                list->NumberOfAssignedProcesses = actual+1;
                ++s->truncatedLists;
            }
            --s->memberDelayLeft; ++s->memberDelayInjected; injected = true;
        }
        if (s->lastMemberCount != list->NumberOfProcessIdsInList ||
            s->lastAssignedCount != list->NumberOfAssignedProcesses || injected) {
            JOBOBJECT_BASIC_ACCOUNTING_INFORMATION accounting{};
            const BOOL counted = ::QueryInformationJobObject(job,JobObjectBasicAccountingInformation,
                &accounting,sizeof(accounting),nullptr);
            std::printf("EVENT native_job_members pid=%lu actual=%lu reported=%lu assigned=%lu "
                        "accounting_ok=%d accounting_active=%lu delayed_member=%d\n",s->childPid,actual,
                        list->NumberOfProcessIdsInList,list->NumberOfAssignedProcesses,counted,accounting.ActiveProcesses,injected);
            s->lastMemberCount = list->NumberOfProcessIdsInList;
            s->lastAssignedCount = list->NumberOfAssignedProcesses;
        }
    } else if (!ok) std::printf("EVENT native_job_query_failed pid=%lu error=%lu\n",s->childPid,error);
    SetLastError(error);
    return ok;
}

namespace tv::fs {
bool probeApplyProtectedInstallSecurity(const std::wstring& path, bool, DWORD*) {
    auto* s = probe::active;
    if (!s || !probe::under(path, s->target)) { probe::forbidden("hardening-outside-target"); return false; }
    ++s->hardenCalls;
    // Real native ACL mutation, confined to our own root. Simulate a hardener
    // which mutates before reporting failure, including directory inheritance.
    const auto sid = currentUserSidString();
    const auto sddl = L"D:P(A;OICI;FA;;;" + sid + L")";
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(), SDDL_REVISION_1, &sd, nullptr)) return false;
    PACL dacl = nullptr; BOOL present = FALSE, defaulted = FALSE;
    const bool got = GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted) && present && dacl;
    const bool changed = got && SetNamedSecurityInfoW(const_cast<wchar_t*>(path.c_str()), SE_FILE_OBJECT,
        DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION, nullptr, nullptr, dacl, nullptr) == ERROR_SUCCESS;
    LocalFree(sd);
    if (changed) ++s->hardenMutations;
    return changed && !(s->failHardening && s->hardenCalls == 3);
}
std::wstring probeCreateProtectedStagingDir(const std::wstring& prefix, bool, DWORD*) {
    auto* s = probe::active;
    if (!s || !s->caller || prefix != L"TailRemoteUpdate" || !probe::under(s->update, probe::root)) {
        probe::forbidden("staging-outside-root"); return {};
    }
    return createDirectories(s->update) ? s->update : std::wstring{};
}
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
bool probeDownloadForkAsset(const std::wstring& url, const std::wstring& dest, std::string& error,
                           const std::function<void(uint64_t, uint64_t)>&) {
    if (probe::active && probe::active->caller &&
        url == L"https://github.com/later0day/tailremote/releases/download/v99.0.0/TailRemote-99.0.0-windows-x64.zip" &&
        probe::under(dest, probe::active->update)) return probe::writeOwned(dest, "synthetic archive");
    probe::forbidden("download"); error = "Network forbidden in this native fixture"; return false;
}
}
}

BOOL WINAPI probeCreateProcessW(LPCWSTR app, LPWSTR command, LPSECURITY_ATTRIBUTES, LPSECURITY_ATTRIBUTES,
                              BOOL, DWORD flags, LPVOID, LPCWSTR, LPSTARTUPINFOW, LPPROCESS_INFORMATION result) {
    auto* s = probe::active;
    wchar_t system[MAX_PATH]{};
    GetSystemDirectoryW(system, ARRAYSIZE(system));
    const auto expected = tv::fs::join(system, L"tar.exe");
    if (!s || !s->extracting || !app || !command || !result ||
        _wcsicmp(app, expected.c_str()) || !(flags & CREATE_SUSPENDED) ||
        !probe::under(s->stage, probe::root) || s->ownedProcess) {
        probe::forbidden("CreateProcess-not-owned-tar"); return FALSE;
    }
    if (s->failCreate) { ++s->createFailures; SetLastError(ERROR_ACCESS_DENIED); return FALSE; }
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
    // The production code must assign its own job and resume this thread.
    std::printf("EVENT native_CreateProcess pid=%lu suspended_assigned_to_owned_job=1 image=%s\n",
                s->childPid, probe::utf8(probe::exe).c_str());
    return TRUE;
}
DWORD WINAPI probeWaitForSingleObject(HANDLE process, DWORD deadline) {
    auto* s = probe::active;
    if (!s || !s->extracting || process != s->productionProcess || (deadline != 60000 && deadline != 0)) {
        probe::forbidden("Wait-unowned-process"); return WAIT_FAILED;
    }
    if (deadline == 0) return ::WaitForSingleObject(process, 0);
    ++s->primaryWaitCalls;
    if (::WaitForSingleObject(s->ready, 5000) != WAIT_OBJECT_0) return WAIT_FAILED;
    const auto begin = GetTickCount64();
    s->waitResult = s->failWait ? WAIT_FAILED : ::WaitForSingleObject(process, s->childSlow ? 100 : deadline);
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
        if (handle == probe::active->productionJob) probe::active->jobClosed = true;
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

std::wstring securityText(const std::wstring& path) {
    if (!under(path, root)) { forbidden("security-query-outside-root"); return {}; }
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (GetNamedSecurityInfoW(const_cast<wchar_t*>(path.c_str()), SE_FILE_OBJECT,
        OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
        nullptr, nullptr, nullptr, nullptr, &sd) != ERROR_SUCCESS) return {};
    LPWSTR text = nullptr;
    std::wstring result;
    if (ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, SDDL_REVISION_1,
        OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION, &text, nullptr)) {
        result = text; LocalFree(text);
    }
    LocalFree(sd);
    return result;
}

bool f3(const wchar_t* name, bool service = false) {
    State s;
    Scope scope(s);
    s.label = name;
    const bool control = s.label == L"f3-control";
    const bool extra = s.label == L"f3-new-nested" || s.label == L"f3-create-fail";
    const bool hardening = s.label == L"f3-hardening-fail";
    const bool rollbackFailure = s.label == L"f3-rollback-fail";
    s.failBackup = s.label == L"f3-backup-fail";
    s.failRollback = rollbackFailure;
    s.failHardening = hardening;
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
    const auto legacy = tv::fs::join(s.target, L"legacy");
    REQUIRE(tv::fs::createDirectories(legacy));
    REQUIRE(writeOwned(tv::fs::join(legacy, L"keep.dat"), "UNTOUCHED"));
    std::vector<std::wstring> securedPaths = {s.target, legacy, tv::fs::join(legacy,L"keep.dat")};
    for (const auto& name : names) securedPaths.push_back(tv::fs::join(s.target,name));
    std::vector<std::wstring> originalSecurity;
    for (const auto& path : securedPaths) {
        originalSecurity.push_back(securityText(path));
        REQUIRE(!originalSecurity.back().empty());
    }
    if (extra) {
        REQUIRE(tv::fs::createDirectories(tv::fs::join(s.source, L"nested\\deeper")));
        REQUIRE(writeOwned(tv::fs::join(s.source, L"fresh.dat"), "NEW:fresh"));
        REQUIRE(writeOwned(tv::fs::join(s.source, L"nested\\new.dat"), "NEW:nested"));
        REQUIRE(writeOwned(tv::fs::join(s.source, L"nested\\deeper\\new.bin"), "NEW:deep"));
        if (s.label == L"f3-create-fail") s.failDirectory = L"nested\\deeper";
        else s.failRelative = L"nested\\deeper\\new.bin";
    }
    REQUIRE(!tv::updater::isAuthenticodeSigned(exe)); // own unsigned test exe; no installed identity
    REQUIRE(!tv::fs::isTrustedServiceDirectory(s.target)); // fixture never hardens a real install tree
    s.failAt = !control && !extra && !hardening && !s.failBackup ? 3 : 0;
    s.serviceRunning = service;
    std::printf("CASE F3 name=%s target=%s injected_distinct_copy=%u service_branch_fixture=%d\n",
                utf8(s.label).c_str(), utf8(s.target).c_str(), s.failAt, service);
    int result = 1;
    if (hardening) {
        // The same real transaction, with a temp-only hardening seam. No need
        // to pretend this temp tree is a protected system install directory.
        const auto copied = tv::updater::copyDirectoryWithRetry(s.source, s.target, true);
        REQUIRE(!copied.installed && copied.restored && s.hardenCalls == 3 && s.hardenMutations == 3);
        result = -1; // this case calls the real transaction, not runApplyUpdate
        REQUIRE(tv::fs::removeAll(staging));
    } else result = tv::updater::runApplyUpdate({L"--apply-update", s.source, s.target,
                                               service ? L"1" : L"0", L"0"});
    unsigned oldFiles = 0, newFiles = 0;
    for (const auto& name : names) {
        auto contents = readOwned(tv::fs::join(s.target, name));
        if (contents.starts_with("OLD:")) ++oldFiles;
        if (contents.starts_with("NEW:")) ++newFiles;
        std::printf("EVENT target_file name=%s generation=%s\n", utf8(name).c_str(), contents.c_str());
    }
    const bool stagingRemoved = !tv::fs::exists(staging);
    std::printf("REGRESSION F3 name=%s apply_exit=%d transaction_only=%d new=%u old=%u copy_successes=%zu injected_failures=%u "
                "host_start_requests=%u service_start_requests=%u firewall_requests=%u staging_removed=%d "
                "backups=%u backup_failures=%u restores=%u restore_failures=%u\n",
                utf8(s.label).c_str(), result, hardening, newFiles, oldFiles, s.copied.size(), s.copyFailures,
                s.shellStarts, s.serviceStarts, s.firewall, stagingRemoved,
                s.backupCopies, s.backupFailures, s.rollbackCopies, s.rollbackFailures);
    REQUIRE(result == (control ? 0 : hardening ? -1 : rollbackFailure ? 2 : 1));
    REQUIRE(newFiles == (control ? 3U : rollbackFailure ? 1U : 0U));
    REQUIRE(oldFiles == (control ? 0U : rollbackFailure ? 2U : 3U));
    REQUIRE(s.shellStarts == (control ? 1U : 0U) && s.serviceStarts == 0);
    REQUIRE(s.firewall == (control ? 1U : 0U));
    REQUIRE(s.serviceStops == (service ? 1U : 0U));
    REQUIRE(readOwned(tv::fs::join(legacy, L"keep.dat")) == "UNTOUCHED");
    if (!control && !rollbackFailure) {
        for (size_t i = 0; i < securedPaths.size(); ++i) REQUIRE(securityText(securedPaths[i]) == originalSecurity[i]);
        REQUIRE(!tv::fs::exists(tv::fs::join(s.target,L"fresh.dat")));
        REQUIRE(!tv::fs::exists(tv::fs::join(s.target,L"nested")));
    }
    if (rollbackFailure) {
        REQUIRE(!stagingRemoved && s.rollbackFailures == 15);
        REQUIRE(tv::fs::isRegularFile(tv::fs::join(s.recovery,L"plan.txt")));
        unsigned oldBackups = 0;
        REQUIRE(tv::fs::forEachDirEntry(s.recovery,[&](const tv::fs::DirEntry& entry) {
            if (tv::fs::extension(entry.name) == L".old" && readOwned(entry.path).starts_with("OLD:")) ++oldBackups;
        }));
        REQUIRE(oldBackups == 3);
        std::printf("REGRESSION F3 recovery_retained=1 old_backup_files=%u path=%s\n",oldBackups,utf8(s.recovery).c_str());
    } else REQUIRE(stagingRemoved && !tv::fs::exists(s.recovery));
    if (s.failAt) REQUIRE(s.copyFailures == 15 && s.copied.size() == 2);
    if (s.failBackup) REQUIRE(s.copyAttempts == 0 && s.backupFailures == 15);
    if (!s.failRelative.empty()) {
        REQUIRE(s.copyFailures == 15 && s.copied.size() == 5 && s.rollbackCopies == 3);
        for (const auto* relative : {L"fresh.dat",L"nested\\new.dat"})
            REQUIRE(std::find(s.copied.begin(),s.copied.end(),tv::fs::join(s.target,relative)) != s.copied.end());
    }
    if (!s.failDirectory.empty()) {
        REQUIRE(s.directoryFailures == 1 && s.copyAttempts == 0 && s.createdDirectories.size() == 1);
        REQUIRE(s.createdDirectories.front() == tv::fs::join(s.target,L"nested"));
    }
    std::printf("PRECONDITIONS F3 name=%s directory_failures=%u created_directories=%zu hardening_mutations=%u valid=1\n",
        utf8(s.label).c_str(),s.directoryFailures,s.createdDirectories.size(),s.hardenMutations);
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

bool f4(const wchar_t* name) {
    State s;
    Scope scope(s);
    s.label = name;
    const bool control = s.label == L"f4-control" || s.label == L"f4-members-pending";
    if (s.label == L"f4-members-pending") s.memberDelayLeft = 2;
    s.failJob = s.label == L"f4-job-failed";
    s.failCreate = s.label == L"f4-create-failed";
    s.failAssign = s.label == L"f4-assign-failed";
    s.failResume = s.label == L"f4-resume-failed";
    s.failWait = s.label == L"f4-wait-failed";
    s.unknownRetirement = s.label == L"f4-unknown" || s.label == L"f4-caller-retain";
    s.caller = s.label == L"f4-caller-retain" || s.label == L"f4-caller-clean";
    s.update = tv::fs::join(root, s.label);
    s.stage = tv::fs::join(s.update, s.caller ? L"stage-" + std::to_wstring(GetCurrentProcessId()) : L"stage-child");
    s.extracting = true; s.childSlow = !control;
    REQUIRE(under(s.stage, root) && tv::fs::createDirectories(s.update));
    const auto archive = tv::fs::join(s.update, L"synthetic.zip");
    REQUIRE(writeOwned(archive, "not-an-archive: only the test child is launched"));
    std::string error;
    bool safe = false;
    bool result = false;
    if (s.caller) {
        const auto seed = tv::fs::join(root,s.label + L"-seed");
        REQUIRE(writeOwned(seed,"synthetic archive"));
        tv::updater::UpdateInfo info;
        info.version = "99.0.0";
        info.urls = {"https://github.com/later0day/tailremote/releases/download/v99.0.0/TailRemote-99.0.0-windows-x64.zip"};
        info.sha256 = tv::updater::computeFileSha256(seed);
        REQUIRE(tv::updater::channel::package(tv::updater::channel::repository,tv::updater::channel::name,
            info.version,info.urls,info.sha256,false));
        const auto applied = tv::updater::downloadAndApplyUpdate(info,false,0);
        REQUIRE(!applied.ok);
        error = applied.error;
        const bool retained = tv::fs::exists(s.update);
        REQUIRE(retained == s.unknownRetirement);
        if (retained) REQUIRE(error.find(utf8(s.update)) != std::string::npos);
        std::printf("REGRESSION F4 caller=%s update_retained=%d error_has_recovery_path=%d\n",
            utf8(s.label).c_str(),retained,error.find(utf8(s.update)) != std::string::npos);
    } else result = tv::updater::extractZipWithTar(archive, s.stage, error, &safe);
    std::printf("F4_RESULT name=%s result=%d safe_to_cleanup=%d error=%s\n",utf8(s.label).c_str(),
        result,s.caller ? -1 : static_cast<int>(safe),error.c_str());
    if (s.failJob || s.failCreate) {
        REQUIRE(!result && safe && !s.ownedProcess && !s.childPid);
        REQUIRE((s.failJob && s.jobFailures == 1) || (s.failCreate && s.createFailures == 1 && s.jobClosed));
        REQUIRE(tv::fs::removeAll(s.update) && !tv::fs::exists(s.update));
        std::printf("REGRESSION F4 name=%s no_child=1 safe_to_cleanup=1\n",utf8(s.label).c_str());
        return true;
    }
    REQUIRE(s.ownedProcess && s.childPid);
    REQUIRE(s.processClosed && s.threadClosed && s.jobClosed);
    REQUIRE(s.primaryWaitCalls == (s.failAssign || s.failResume ? 0U : 1U));
    if (s.failAssign) REQUIRE(s.assignFailures == 1);
    if (s.failResume) REQUIRE(s.resumeFailures == 1);
    if (s.unknownRetirement) REQUIRE(s.queryFailures > 0);
    DWORD exit = 0;
    REQUIRE(GetExitCodeProcess(s.ownedProcess, &exit));
    REQUIRE(exit != STILL_ACTIVE); // observed before any test safety-net action
    const auto heartbeat = tv::fs::join(s.stage, L"heartbeat.bin");
    const auto before = ownedSize(heartbeat);
    Sleep(150);
    const auto after = ownedSize(heartbeat);
    DWORD later = STILL_ACTIVE; REQUIRE(GetExitCodeProcess(s.ownedProcess,&later));
    std::printf("F4_EXIT_OBSERVATION name=%s result=%d wait=%lu exit=%lu later=%lu before=%lld after=%lld\n",
        utf8(s.label).c_str(),result,s.waitResult,exit,later,before,after);
    REQUIRE(after == before && later != STILL_ACTIVE);
    if (control) {
        REQUIRE(result && s.waitResult == WAIT_OBJECT_0 && exit == 0 && before > 0);
        REQUIRE(s.retireRequests == 0);
    } else {
        REQUIRE(!result && s.retireRequests > 0);
        if (!s.failAssign && !s.failResume && !s.failWait) REQUIRE(s.waitResult == WAIT_TIMEOUT && s.waitElapsed >= 80);
    }
    if (!s.caller) REQUIRE(safe == !s.unknownRetirement);
    if (s.unknownRetirement) REQUIRE(error.find("staging retained") != std::string::npos);
    if (s.label == L"f4-members-pending")
        REQUIRE(s.memberDelayInjected == 2 && s.memberDelayLeft == 0 && s.truncatedLists == 1 && s.memberQueries >= 3);
    std::printf("REGRESSION F4 name=%s result=%d wait=%lu elapsed_ms=%llu safe_to_cleanup=%d "
                "pid=%lu exit_before=%lu exit_after=%lu bytes_before=%lld bytes_after=%lld retired_by_product=%u\n",
                utf8(s.label).c_str(),result,s.waitResult,s.waitElapsed,s.caller ? -1 : static_cast<int>(safe),
                s.childPid,exit,later,before,after,s.retireRequests);
    std::printf("PRECONDITIONS F4 primary_waits=%u assign_failures=%u resume_failures=%u query_failures=%u "
                "production_job_closed=%d member_queries=%u delayed_members=%u truncated_lists=%u valid=1\n",s.primaryWaitCalls,
                s.assignFailures,s.resumeFailures,s.queryFailures,s.jobClosed,s.memberQueries,s.memberDelayInjected,s.truncatedLists);
    REQUIRE(s.stopChild()); // child exit/no-write already verified above
    REQUIRE(tv::fs::removeAll(s.update) && !tv::fs::exists(s.update));
    REQUIRE(violations == 0);
    return true;
}

bool helperRetention() {
    State s; Scope scope(s);
    s.update = tv::fs::join(root,L"helper-retention");
    REQUIRE(tv::fs::createDirectories(s.update));
    REQUIRE(writeOwned(tv::fs::join(s.update,L"unique-old-backup"),"OLD"));
    std::string error = "failed";
    tv::updater::cleanupFailedPortableHelper(s.update,2,error);
    REQUIRE(tv::fs::exists(s.update) && error.find(utf8(s.update)) != std::string::npos);
    tv::updater::cleanupFailedPortableHelper(s.update,STILL_ACTIVE,error);
    REQUIRE(tv::fs::exists(s.update));
    tv::updater::cleanupFailedPortableHelper(s.update,1,error);
    REQUIRE(!tv::fs::exists(s.update));
    std::printf("REGRESSION F3 helper_cleanup confirmed_2=retain unknown=retain confirmed_1=clean\n");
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
    std::printf("NATIVE_REGRESSION baseline=fa0a1b27c4ce6a2a9808a476ddaeb4323ec1d5cb source_sha256=%s test_sha256=%s "
                "compiler=%s sdk=%s msc_full_ver=%d root=%s\n",
                TV_REGRESSION_SOURCE_SHA, TV_REGRESSION_TEST_SHA, TV_REGRESSION_COMPILER, TV_REGRESSION_SDK,
                _MSC_FULL_VER, probe::utf8(probe::root).c_str());
    bool valid = true;
    valid &= probe::f3(L"f3-control");
    valid &= probe::f3(L"f3-copy-fail");
    valid &= probe::f3(L"f3-copy-fail-service",true);
    valid &= probe::f3(L"f3-new-nested");
    valid &= probe::f3(L"f3-create-fail");
    valid &= probe::f3(L"f3-hardening-fail");
    valid &= probe::f3(L"f3-backup-fail");
    valid &= probe::f3(L"f3-rollback-fail");
    valid &= probe::helperRetention();
    for (const auto* name : {L"f4-control", L"f4-members-pending", L"f4-timeout", L"f4-job-failed", L"f4-create-failed",
         L"f4-assign-failed", L"f4-resume-failed", L"f4-wait-failed", L"f4-unknown", L"f4-caller-clean", L"f4-caller-retain"})
        valid &= probe::f4(name);
    const bool cleaned = tv::fs::removeAll(probe::root) && !tv::fs::exists(probe::root);
    std::printf("SAFETY_SUMMARY prohibited_real_actions=%d owned_temp_removed=%d fixtures_valid=%d\n",
                probe::violations, cleaned, valid);
    if (!valid || !cleaned || probe::violations) return 2;
    std::printf("NATIVE_REGRESSION_PASS rollback_and_no_mixed_restart=1 child_retired_or_staging_retained=1 exit=0\n");
    return 0;
}
