#include "../../windows/host/updater/UpdateChannel.h"
#include "../../windows/host/updater/UpdateManifest.h"
#include <cassert>
#include <iostream>
using namespace tv::updater;
int main() {
    const std::string sha(64, 'a');
    const std::string own = "https://github.com/later0day/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-windows-x64.zip";
    assert(channel::package("later0day/tailremote", "fork", "2.5.3", {own}, sha, false));
    assert(!channel::package("LewisOrton/tailremote", "fork", "2.5.3", {own}, sha, false));
    assert(!channel::package("later0day/tailremote", "upstream", "2.5.3", {own}, sha, false));
    for (const auto& bad : {std::string{}, std::string("bad"), std::string(63, 'a'), std::string(64, 'z')})
        assert(!channel::package(channel::repository, channel::name, "2.5.3", {own}, bad, false));
    for (const auto& url : {"https://github.com/LewisOrton/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-windows-x64.zip",
                            "https://github.com/other/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-windows-x64.zip",
                            "https://dl.tailremote.com/releases/v2.5.3/TailRemote-2.5.3-windows-x64.zip"})
        assert(!channel::package(channel::repository, channel::name, "2.5.3", {url}, sha, false));
    for (const auto& version : {"2.5.2", "2.5.1", "2.5.3-rc.1", "2.05.3", "2.5.3x", "999999999999999.0.0"})
        assert(!channel::eligibleVersion(version));
    assert(channel::eligibleVersion("2.5.3") && channel::eligibleVersion("3.0.0"));
    assert(channel::manifestURL(channel::manifest));
    assert(!channel::manifestURL("https://updates.tailremote.com/latest.json"));
    assert(!channel::manifestURL("http://127.0.0.1/latest.json"));
    assert(channel::redirectURL("https://release-assets.githubusercontent.com/github-production-release-asset/1/file?sig=fixture", 2));
    for (const auto& url : {"http://release-assets.githubusercontent.com/github-production-release-asset/1/file",
                            "https://user@release-assets.githubusercontent.com/github-production-release-asset/1/file",
                            "https://release-assets.githubusercontent.com.evil.test/github-production-release-asset/1/file",
                            "https://github.com/other/tailremote/releases/download/v2.5.3/latest.json"})
        assert(!channel::redirectURL(url, 1));
    assert(!channel::redirectURL(own, 5));
    auto fixture = [&](std::string repo, std::string version, std::string hash, std::string url) {
        return "{\"repository\":\"" + repo + "\",\"channel\":\"fork\",\"version\":\"" + version +
            "\",\"notes\":\"fixture notes\",\"platforms\":{\"windows-x64\":{\"version\":\"" + version +
            "\",\"sha256\":\"" + hash + "\",\"urls\":[\"" + url + "\"]}}}";
    };
    auto parse = [&](const std::string& text, channel::ManifestPackage& value) {
        auto document = tv::JsonDoc::parse(text);
        std::string error;
        return channel::parseManifest(document.root(), false, "en", value, error);
    };
    channel::ManifestPackage parsed;
    assert(parse(fixture(channel::repository, "2.5.3", sha, own), parsed));
    assert(parsed.version == "2.5.3" && parsed.urls == std::vector<std::string>{own});
    assert(parsed.notes.find("later0day/tailremote") != std::string::npos);
    assert(parsed.notes.find(channel::releaseURL("2.5.3")) != std::string::npos);
    assert(!parse("{}", parsed));
    assert(!parse("{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"2.5.3\",\"platforms\":{}}", parsed));
    for (const auto& hash : {std::string{}, std::string("bad"), std::string(64, 'z')})
        assert(!parse(fixture(channel::repository, "2.5.3", hash, own), parsed));
    assert(!parse(fixture("LewisOrton/tailremote", "2.5.3", sha, own), parsed));
    assert(!parse(fixture(channel::repository, "2.5.2", sha, own), parsed));
    assert(!parse(fixture(channel::repository, "2.5.3", sha, "https://dl.tailremote.com/package.zip"), parsed));
    std::cout << "Windows updater production channel policy: PASS (portable C++ contract; not a Windows build)\n";
}
