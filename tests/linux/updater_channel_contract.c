#include "host/tr_update.h"
#include "tr_proc.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *response_body;
static int calls;
static const char *next_redirect;
static int cancel_on_response;
static void fixture(char *out, size_t cap, const char *repo, const char *version, const char *url, const char *sha) {
    snprintf(out, cap, "{\"repository\":\"%s\",\"channel\":\"fork\",\"version\":\"%s\",\"platforms\":{\"linux-deb-amd64\":{\"version\":\"%s\",\"urls\":[\"%s\"],\"sha256\":\"%s\"}}}", repo, version, version, url, sha);
}
bool tr_proc_find_in_path(const char *name) { (void)name; return false; }
int tr_proc_spawn_detached_check(const char *const *argv, const char *const *extra_env, int timeout) { (void)argv; (void)extra_env; (void)timeout; return -1; }
int tr_proc_capture_cancellable(const char *const argv[], int timeout_ms, size_t max_output, bool merge_stderr,
                               const atomic_bool *stop, char **out, size_t *length, int *exit_code) {
    (void)timeout_ms; (void)max_output; (void)merge_stderr;
    assert(strcmp(argv[0], "curl") == 0 && strcmp(argv[1], "-q") == 0);
    ++calls;
    char value[12000];
    snprintf(value, sizeof(value), "%s\nTAILREMOTE_HTTP_STATUS=%s\nTAILREMOTE_REDIRECT=%s\n",
             next_redirect ? "" : response_body, next_redirect ? "302" : "200", next_redirect ? next_redirect : "");
    *out = strdup(value); *length = strlen(value); *exit_code = 0;
    if (cancel_on_response && stop) atomic_store((atomic_bool *)stop, true);
    return 0;
}
int main(int argc, char **argv) {
    const char *url = "https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb";
    char sha[65]; memset(sha, 'A', 64); sha[64] = 0;
    char command[TR_UPDATE_COMMAND_CAPACITY], json[6000];
    if (argc == 3 && strcmp(argv[1], "--command") == 0) {
        if (!tr_update_format_command_for_platform("9.9.9", url, argv[2], "linux-deb-amd64", command, sizeof(command))) return 2;
        puts(command); return 0;
    }
    fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, "9.9.9", url, sha);
    tr_update_info_t info;
    assert(tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
    assert(info.available && strcmp(info.release_url, "https://github.com/later0day/tailremote/releases/tag/v9.9.9") == 0);
    assert(info.sha256[0] == 'a');
    assert(tr_update_format_command_for_platform(info.latest, info.pkg_url, info.sha256, "linux-deb-amd64", command, sizeof(command)));
    assert(strstr(command, "sha256sum -c - &&") && strstr(command, "curl -q --proto '=https' --max-redirs 0"));
    char short_command[1024];
    assert(!tr_update_format_command_for_platform(info.latest, info.pkg_url, info.sha256, "linux-deb-amd64", short_command, sizeof(short_command)));
    assert(!short_command[0]);
    for (const char **bad = (const char*[]){"", "short", "zzzz", NULL}; *bad; ++bad) {
        fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, "9.9.9", url, *bad);
        assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
        assert(!info.available);
        assert(!tr_update_format_command_for_platform("9.9.9", url, *bad, "linux-deb-amd64", command, sizeof(command)));
        assert(!command[0]);
    }
    assert(!tr_update_format_command_for_platform("9.9.9", url, NULL, "linux-deb-amd64", command, sizeof(command)));
    assert(!tr_update_format_command_for_platform("9.9.9", NULL, sha, "linux-deb-amd64", command, sizeof(command)));
    for (const char **other = (const char*[]){"https://github.com/LewisOrton/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb",
            "https://dl.tailremote.com/releases/v9.9.9/tailremote_9.9.9_amd64.deb",
            "https://github.com/other/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb", NULL}; *other; ++other) {
        fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, "9.9.9", *other, sha);
        assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
        assert(!tr_update_format_command_for_platform("9.9.9", *other, sha, "linux-deb-amd64", command, sizeof(command)));
    }
    fixture(json, sizeof(json), "LewisOrton/tailremote", "9.9.9", url, sha);
    assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
    const char *missing = "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"platforms\":{}}";
    assert(!tr_update_parse_manifest_for_platform(missing, strlen(missing), "2.0.0", "linux-deb-amd64", &info));
    for (const char **bad_version = (const char*[]){"9.09.9", "9.9.9+build", "99999999999999.0.0", NULL}; *bad_version; ++bad_version) {
        fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, *bad_version, url, sha);
        assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
    }
    fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, "2.5.2", "https://github.com/later0day/tailremote/releases/download/v2.5.2/tailremote_2.5.2_amd64.deb", sha);
    assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-amd64", &info));
    assert(!info.available);
    fixture(json, sizeof(json), TR_UPDATE_REPOSITORY, "9.9.9", url, sha);
    response_body = json;
    calls = 0;
    const char *native_platform = tr_update_platform_key();
    /* The first fixture intentionally contains only Debian amd64. A real
       Arch/arm64 host must reject a manifest lacking its own platform. */
    bool listed = native_platform && strcmp(native_platform, "linux-deb-amd64") == 0;
    assert(tr_update_fetch("2.0.0", NULL, &info) == listed);
    assert(calls == 1);
    assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-arch-x86_64", &info));
    assert(!info.available);
    assert(!tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", "linux-deb-arm64", &info));
    assert(!info.available);
    /* A complete manifest exercises native selection without pretending the
       runner's package database is Debian. Keep all package policy checks. */
    snprintf(json, sizeof(json),
        "{\"repository\":\"%s\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"platforms\":{"
        "\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"%s\"],\"sha256\":\"%s\"},"
        "\"linux-deb-arm64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb\"],\"sha256\":\"%s\"},"
        "\"linux-arch-x86_64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst\"],\"sha256\":\"%s\"}}}",
        TR_UPDATE_REPOSITORY, url, sha, sha, sha);
    for (const char **key = (const char*[]){"linux-deb-amd64", "linux-deb-arm64", "linux-arch-x86_64", NULL}; *key; ++key) {
        assert(tr_update_parse_manifest_for_platform(json, strlen(json), "2.0.0", *key, &info));
        assert(info.available);
    }
    calls = 0;
    assert(tr_update_fetch("2.0.0", NULL, &info) == (tr_update_platform_key() != NULL));
    assert(calls == 1);
    calls = 0; next_redirect = "https://github.com/LewisOrton/tailremote/releases/download/v9.9.9/latest.json";
    assert(!tr_update_fetch("2.0.0", NULL, &info) && calls == 1); next_redirect = NULL;
    calls = 0; atomic_bool stop = false; cancel_on_response = 1;
    assert(!tr_update_fetch("2.0.0", &stop, &info) && calls == 1);
    assert(tr_update_manifest_url_allowed(TR_UPDATE_DEFAULT_URL));
    assert(!tr_update_manifest_url_allowed("https://updates.tailremote.com/latest.json"));
    assert(tr_update_redirect_url_allowed("https://release-assets.githubusercontent.com/github-production-release-asset/1/file?sig=fixture", 2));
    assert(!tr_update_redirect_url_allowed("https://release-assets.githubusercontent.com.evil.test/github-production-release-asset/1/file", 1));
    assert(!tr_update_redirect_url_allowed("http://release-assets.githubusercontent.com/github-production-release-asset/1/file", 1));
    puts("Linux updater production C policy: PASS (portable contract; transport stub, not Linux host build)");
    return 0;
}
