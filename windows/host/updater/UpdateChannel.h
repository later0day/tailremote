#pragma once
#include <array>
#include <climits>
#include <string>
#include <vector>

namespace tv::updater::channel {
inline constexpr const char* repository = "later0day/tailremote";
inline constexpr const char* name = "fork";
inline constexpr const char* minimumVersion = "2.5.3";
inline constexpr const char* manifest = "https://github.com/later0day/tailremote/releases/latest/download/latest.json";
inline constexpr const char* releaseBase = "https://github.com/later0day/tailremote/releases";

inline bool starts(const std::string& s, const std::string& prefix) { return s.compare(0, prefix.size(), prefix) == 0; }
inline bool stableVersion(const std::string& s, std::array<int, 3>* output = nullptr) {
    std::array<int, 3> parts{};
    size_t p = 0;
    for (size_t i = 0; i != 3; ++i) {
        const size_t begin = p;
        int n = 0;
        while (p < s.size() && s[p] >= '0' && s[p] <= '9') {
            const int d = s[p++] - '0';
            if (n > (INT_MAX - d) / 10) return false;
            n = n * 10 + d;
        }
        if (p == begin || (p - begin > 1 && s[begin] == '0')) return false;
        parts[i] = n;
        if (i < 2 && (p >= s.size() || s[p++] != '.')) return false;
    }
    if (p != s.size()) return false;
    if (output) *output = parts;
    return true;
}
inline bool eligibleVersion(const std::string& s) {
    std::array<int, 3> parts{};
    return stableVersion(s, &parts) && parts >= std::array<int, 3>{2, 5, 3};
}
inline std::string releaseURL(const std::string& version) {
    return eligibleVersion(version) ? std::string(releaseBase) + "/tag/v" + version : std::string{};
}
inline bool validHash(const std::string& s) {
    if (s.size() != 64) return false;
    for (unsigned char c : s) if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) return false;
    return true;
}
inline bool identity(const std::string& repo, const std::string& ch) { return repo == repository && ch == name; }
inline bool assetURL(const std::string& url, const std::string& version, bool setup) {
    return eligibleVersion(version) && url == std::string(releaseBase) + "/download/v" + version +
        "/TailRemote-" + version + "-windows-x64" + (setup ? "-setup.exe" : ".zip");
}
inline bool assetURL(const std::string& url) {
    const auto prefix = std::string(releaseBase) + "/download/v";
    if (!starts(url, prefix)) return false;
    const auto slash = url.find('/', prefix.size());
    if (slash == std::string::npos) return false;
    const auto version = url.substr(prefix.size(), slash - prefix.size());
    return assetURL(url, version, true) || assetURL(url, version, false);
}
inline bool manifestURL(const std::string& url) {
    if (url == manifest) return true;
    const auto prefix = std::string(releaseBase) + "/download/v";
    if (!starts(url, prefix)) return false;
    const auto slash = url.find('/', prefix.size());
    return slash != std::string::npos && stableVersion(url.substr(prefix.size(), slash - prefix.size())) &&
        url.substr(slash) == "/latest.json";
}
inline bool redirectURL(const std::string& url, unsigned hop) {
    if (hop > 4 || !starts(url, "https://") || url.size() > 8192) return false;
    for (unsigned char c : url) if (c <= 32 || c >= 127 || c == '\\' || c == '#') return false;
    const auto slash = url.find('/', 8);
    if (slash == std::string::npos) return false;
    const auto host = url.substr(8, slash - 8);
    if (host == "github.com") {
        return url.find('?') == std::string::npos && url.find('%') == std::string::npos &&
            url.find("..") == std::string::npos &&
            (starts(url, std::string(releaseBase) + "/download/") || url == manifest);
    }
    return (host == "release-assets.githubusercontent.com" || host == "objects.githubusercontent.com") &&
        starts(url.substr(slash), "/github-production-release-asset/");
}
inline bool package(const std::string& repo, const std::string& ch, const std::string& version,
                    const std::vector<std::string>& urls, const std::string& hash, bool setup) {
    if (!identity(repo, ch) || !eligibleVersion(version) || !validHash(hash) || urls.empty() || urls.size() > 4) return false;
    for (const auto& url : urls) if (!assetURL(url, version, setup)) return false;
    return true;
}
} // namespace tv::updater::channel
