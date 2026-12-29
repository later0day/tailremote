#pragma once
#include "UpdateChannel.h"
#include "../json/Json.h"
#include <utility>

namespace tv::updater::channel {
struct ManifestPackage {
    std::string version, notes, sha256;
    std::vector<std::string> urls;
    bool setup = false;
};

// Shared by the real Windows checker and portable parser regressions.
inline bool parseManifest(JsonVal root, bool installed, const std::string& language,
                          ManifestPackage& output, std::string& error) {
    output = {};
    if (!root.isObject() || !identity(root.str("repository"), root.str("channel")) ||
        !eligibleVersion(root.str("version"))) {
        error = "No eligible later0day/tailremote fork manifest (requires 2.5.3+; historical packages blocked)";
        return false;
    }
    const auto version = root.str("version");
    if (root.contains("releaseUrl") &&
        (!root["releaseUrl"].isString() || root.str("releaseUrl") != releaseURL(version))) {
        error = "Unapproved fork release page"; return false;
    }
    auto platforms = root["platforms"];
    if (!platforms.isObject()) { error = "Manifest missing platforms section"; return false; }
    JsonVal platform;
    bool setup = false;
    if (installed && platforms["windows-x64-setup"].isObject()) {
        platform = platforms["windows-x64-setup"]; setup = true;
    } else if (platforms["windows-x64"].isObject()) {
        platform = platforms["windows-x64"];
    } else if (platforms["windows-x64-setup"].isObject()) {
        platform = platforms["windows-x64-setup"]; setup = true;
    } else {
        error = "Fork manifest has no package for this Windows architecture"; return false;
    }
    if (platform.contains("version") &&
        (!platform["version"].isString() || platform.str("version") != version)) {
        error = "Invalid fork platform version"; return false;
    }
    std::vector<std::string> urls;
    bool malformed = !platform["urls"].isArray();
    platform["urls"].forEachArray([&](JsonVal value) {
        if (!value.isString() || value.str().empty()) malformed = true;
        else urls.push_back(value.str());
    });
    const auto hash = platform.str("sha256");
    if (malformed || !package(repository, name, version, urls, hash, setup)) {
        error = "Fork manifest platform entry is missing a valid SHA-256 or repository URL"; return false;
    }
    std::string notes;
    if (auto localized = root["notesI18n"]; localized.isObject()) notes = localized[language].str();
    if (notes.empty()) notes = root.str("notes");
    output.version = version;
    output.notes = "Source: later0day/tailremote | fork channel\n" + releaseURL(version) + "\n\n" + notes;
    output.urls = std::move(urls);
    output.sha256 = hash;
    output.setup = setup;
    return true;
}
} // namespace tv::updater::channel
