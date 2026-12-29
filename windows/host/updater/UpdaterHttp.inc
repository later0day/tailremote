// Included inside tv::updater::detail. No automatic or cross-channel redirects.
namespace {
using UpdateHandle = std::unique_ptr<void, decltype(&WinHttpCloseHandle)>;
std::string asciiURL(const std::wstring& value) {
    std::string out;
    for (wchar_t c : value) { if (c < 33 || c > 126) return {}; out.push_back(static_cast<char>(c)); }
    return out;
}
bool transferFork(const std::wstring& initial, std::string* body, const std::wstring* destination,
                  std::string& error, const std::function<void(uint64_t, uint64_t)>& progress) {
    const auto start = asciiURL(initial);
    if ((body && !channel::manifestURL(start)) || (destination && !channel::assetURL(start))) {
        error = "Unapproved later0day/tailremote update URL"; return false;
    }
    UpdateHandle session(WinHttpOpen(L"TailRemote-Fork-Updater/1.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                         WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0), WinHttpCloseHandle);
    if (!session) { error = "Could not open update connection"; return false; }
    if (!WinHttpSetTimeouts(session.get(), 10000, 10000, 15000, 15000)) {
        error = "Could not bound update connection timeouts"; return false;
    }
    std::wstring current = initial;
    const ULONGLONG began = GetTickCount64();
    for (unsigned hop = 0; hop <= 4; ++hop) {
        if (GetTickCount64() - began > 300000) { error = "Fork update timed out"; return false; }
        URL_COMPONENTS components{};
        components.dwStructSize = sizeof(components);
        components.dwHostNameLength = components.dwUrlPathLength = components.dwExtraInfoLength = static_cast<DWORD>(-1);
        if (!WinHttpCrackUrl(current.c_str(), 0, 0, &components) || components.nScheme != INTERNET_SCHEME_HTTPS) {
            error = "Invalid fork update URL"; return false;
        }
        const std::wstring host(components.lpszHostName, components.dwHostNameLength);
        std::wstring path(components.lpszUrlPath, components.dwUrlPathLength);
        if (components.dwExtraInfoLength) path.append(components.lpszExtraInfo, components.dwExtraInfoLength);
        UpdateHandle connection(WinHttpConnect(session.get(), host.c_str(), components.nPort, 0), WinHttpCloseHandle);
        if (!connection) { error = "Fork update connection failed"; return false; }
        UpdateHandle request(WinHttpOpenRequest(connection.get(), L"GET", path.c_str(), nullptr,
                            WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE), WinHttpCloseHandle);
        if (!request) { error = "Could not create fork update request"; return false; }
        DWORD redirects = WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
        if (!WinHttpSetOption(request.get(), WINHTTP_OPTION_REDIRECT_POLICY, &redirects, sizeof(redirects))) {
            error = "Could not restrict update redirects"; return false;
        }
        DWORD disabled = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
        if (!WinHttpSetOption(request.get(), WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) {
            error = "Could not restrict update authentication"; return false;
        }
        if (!WinHttpSendRequest(request.get(), L"Cache-Control: no-cache\r\n", static_cast<DWORD>(-1),
                               WINHTTP_NO_REQUEST_DATA, 0, 0, 0) || !WinHttpReceiveResponse(request.get(), nullptr)) {
            error = "Fork update request failed"; return false;
        }
        DWORD status = 0, bytes = sizeof(status);
        if (!WinHttpQueryHeaders(request.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                                WINHTTP_HEADER_NAME_BY_INDEX, &status, &bytes, WINHTTP_NO_HEADER_INDEX)) {
            error = "Missing fork update HTTP status"; return false;
        }
        if (status == 301 || status == 302 || status == 303 || status == 307 || status == 308) {
            bytes = 0;
            WinHttpQueryHeaders(request.get(), WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX,
                                nullptr, &bytes, WINHTTP_NO_HEADER_INDEX);
            if (!bytes || bytes > 16384) { error = "Invalid fork update redirect"; return false; }
            std::wstring next(bytes / sizeof(wchar_t), L'\0');
            if (!WinHttpQueryHeaders(request.get(), WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX,
                                    next.data(), &bytes, WINHTTP_NO_HEADER_INDEX)) {
                error = "Missing fork update redirect"; return false;
            }
            while (!next.empty() && next.back() == L'\0') next.pop_back();
            if (!channel::redirectURL(asciiURL(next), hop + 1)) { error = "Unapproved fork update redirect"; return false; }
            current = std::move(next);
            continue;
        }
        if (status != 200) { error = "Fork update server returned HTTP " + std::to_string(status); return false; }
        const uint64_t limit = body ? 2ULL * 1024 * 1024 : 512ULL * 1024 * 1024;
        HANDLE file = INVALID_HANDLE_VALUE;
        std::wstring part;
        if (body) body->clear();
        if (destination) {
            part = *destination + L".part";
            fs::removePath(part);
            file = CreateFileW(part.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
            if (file == INVALID_HANDLE_VALUE) { error = "Could not create update staging file"; return false; }
        }
        uint64_t total = 0;
        bool ok = true;
        char buffer[32768];
        for (;;) {
            DWORD read = 0;
            if (GetTickCount64() - began > 300000 || !WinHttpReadData(request.get(), buffer, sizeof(buffer), &read)) { ok = false; break; }
            if (!read) break;
            if (read > limit - total) { ok = false; break; }
            total += read;
            if (body) body->append(buffer, read);
            else {
                DWORD offset = 0;
                while (offset < read) {
                    DWORD written = 0;
                    if (!WriteFile(file, buffer + offset, read - offset, &written, nullptr) || !written) { ok = false; break; }
                    offset += written;
                }
                if (!ok) break;
            }
            if (progress) progress(total, 0);
        }
        if (file != INVALID_HANDLE_VALUE) CloseHandle(file);
        if (!ok || !total) {
            if (!part.empty()) fs::removePath(part);
            error = "Fork update transfer failed, empty, or exceeded its bound"; return false;
        }
        if (destination && !MoveFileExW(part.c_str(), destination->c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            fs::removePath(part); error = "Could not finalize update download"; return false;
        }
        return true;
    }
    error = "Too many fork update redirects";
    return false;
}
} // namespace
bool getForkManifest(const std::wstring& url, std::string& body, std::string& error) {
    return transferFork(url, &body, nullptr, error, nullptr);
}
bool downloadForkAsset(const std::wstring& url, const std::wstring& destination, std::string& error,
                       const std::function<void(uint64_t, uint64_t)>& progress) {
    return transferFork(url, nullptr, &destination, error, progress);
}
