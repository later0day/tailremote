#pragma once
#include <string>
#include <functional>
#include <cstdint>

namespace tv::updater::detail {

std::wstring selfExecutablePath();
std::wstring selfExecutableDir();
std::string toLowerAscii(std::string s);
bool isValidSha256Hex(const std::string& s);
bool pathsEquivalent(const std::wstring& a, const std::wstring& b);
bool getForkManifest(const std::wstring& url, std::string& body, std::string& error);
bool downloadForkAsset(const std::wstring& url, const std::wstring& destination, std::string& error,
                       const std::function<void(uint64_t, uint64_t)>& progress);

} // namespace tv::updater::detail
