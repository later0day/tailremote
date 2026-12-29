#include "host/tr_update.h"
#include "tr_json.h"

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int g_checks = 0;

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        ++g_checks;                                                                      \
        if (!(cond)) {                                                                   \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);              \
            exit(1);                                                                     \
        }                                                                                \
    } while (0)

static int64_t now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

static void nap_ms(int ms) {
    struct timespec nap = { ms / 1000, (long)(ms % 1000) * 1000000L };
    nanosleep(&nap, NULL);
}

static void test_semver_comparisons(void) {
    /* Strict upgrades */
    CHECK(tr_update_semver_is_newer("2.2.0", "2.1.0"));
    CHECK(tr_update_semver_is_newer("v2.2.0", "2.1.0"));
    CHECK(tr_update_semver_is_newer("V2.2.1", "v2.2.0"));
    CHECK(tr_update_semver_is_newer("3.0.0", "2.99.99"));
    CHECK(tr_update_semver_is_newer("2.10.0", "2.2.9"));
    CHECK(tr_update_semver_is_newer("2.1.1", "2.1"));
    CHECK(tr_update_semver_is_newer(" 2.2.0 \n", "2.1.0"));
    CHECK(tr_update_semver_is_newer("2.2.0", "2.2.0-rc1"));

    /* SemVer 2.0 prerelease precedence */
    CHECK(tr_update_semver_is_newer("2.2.0-rc.2", "2.2.0-rc.1"));
    CHECK(tr_update_semver_is_newer("2.2.0-rc.10", "2.2.0-rc.2"));
    CHECK(tr_update_semver_is_newer("2.2.0-rc2", "2.2.0-rc1"));
    CHECK(tr_update_semver_is_newer("2.2.0-alpha.beta", "2.2.0-alpha.1"));
    CHECK(tr_update_semver_is_newer("2.2.0-alpha.1", "2.2.0-alpha"));
    CHECK(tr_update_semver_is_newer("2.2.0-beta", "2.2.0-alpha.9"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc.1", "2.2.0-rc.2"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc.2", "2.2.0-rc.10"));
    CHECK(!tr_update_semver_is_newer("2.2.0-alpha.1", "2.2.0-alpha.beta"));
    CHECK(!tr_update_semver_is_newer("2.2.0-alpha", "2.2.0-alpha.1"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc.1", "2.2.0-rc.1"));

    /* Equal & downgrade rejections */
    CHECK(!tr_update_semver_is_newer("2.1.0", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("v2.1.0", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.1", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.0.9", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("1.9.9", "2.0.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc1", "2.2.0"));

    /* Malformed inputs */
    CHECK(!tr_update_semver_is_newer("", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0", ""));
    CHECK(!tr_update_semver_is_newer(NULL, "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0", NULL));
    CHECK(!tr_update_semver_is_newer("v", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2", "1.0.0"));
    CHECK(!tr_update_semver_is_newer("2..0", "2.0.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0.", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0abc", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("-2.2.0", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0-", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0+", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc..1", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0-.rc1", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0-rc1.", "2.1.0"));
    CHECK(!tr_update_semver_is_newer("2.2.0;rm -rf /", "2.1.0"));
}


static const char kForkFixture[] = "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"notes\":\"Linux update notifications and bug fixes.\",\"platforms\":{\"linux-arch-x86_64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-arm64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"}}}";
static void fork_fixture(char *out, size_t cap, const char *version) {
    CHECK(strlen(version) == 5);
    CHECK(strlen(kForkFixture) + 1 <= cap);
    strcpy(out, kForkFixture);
    for (char *p = out; (p = strstr(p, "9.9.9")) != NULL; p += 5) memcpy(p, version, 5);
}

static void test_manifest_parsing(void) {
    tr_update_info_t info;
    char manifest[4096];
    fork_fixture(manifest, sizeof(manifest), "9.9.9");
    const char *platforms[] = {"linux-arch-x86_64", "linux-deb-amd64", "linux-deb-arm64"};
    for (size_t i = 0; i < 3; ++i) {
        CHECK(tr_update_parse_manifest_for_platform(manifest, strlen(manifest), "2.0.0", platforms[i], &info));
        CHECK(info.available);
        CHECK(strcmp(info.latest, "9.9.9") == 0);
        CHECK(strcmp(info.release_url, "https://github.com/later0day/tailremote/releases/tag/v9.9.9") == 0);
        CHECK(strlen(info.sha256) == 64 && info.pkg_url[0]);
        CHECK(tr_update_parse_manifest_for_platform(manifest, strlen(manifest), "9.9.9", platforms[i], &info));
        CHECK(!info.available);
    }
    fork_fixture(manifest, sizeof(manifest), "2.5.2");
    CHECK(!tr_update_parse_manifest_for_platform(manifest, strlen(manifest), "2.0.0", platforms[0], &info));
    CHECK(!info.available);
    const char *bad[] = {"", "{}", "[]", "{bad", "{\"version\":\"9.9.9\",\"platforms\":{}}",
        "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"platforms\":{}}",
        "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"platforms\":{\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb\"]}}}"};
    for (size_t i = 0; i < sizeof(bad)/sizeof(bad[0]); ++i) {
        CHECK(!tr_update_parse_manifest_for_platform(bad[i], strlen(bad[i]), "2.0.0", "linux-deb-amd64", &info));
        CHECK(!info.available);
    }
}

static void test_command_formatting(void) {
    char cmd[TR_UPDATE_COMMAND_CAPACITY];
    const char *good_sha = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const char *keys[] = {"linux-arch-x86_64", "linux-deb-amd64", "linux-deb-arm64"};
    const char *urls[] = {
        "https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst",
        "https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb",
        "https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb"
    };
    for (size_t i = 0; i < 3; ++i) {
        CHECK(tr_update_format_command_for_platform("9.9.9", urls[i], good_sha, keys[i], cmd, sizeof(cmd)));
        CHECK(strstr(cmd, "d=$(mktemp -d)") && strstr(cmd, "sha256sum -c - &&"));
        CHECK(strstr(cmd, "curl -q --proto '=https' --max-redirs 0"));
        CHECK(strstr(cmd, urls[i]));
        CHECK(strstr(cmd, "systemctl --user restart tailremote-host.service"));
        CHECK(!tr_update_format_command_for_platform("9.9.9", urls[i], NULL, keys[i], cmd, sizeof(cmd)));
        CHECK(!cmd[0]);
        CHECK(!tr_update_format_command_for_platform("9.9.9", urls[i], "bad-hash", keys[i], cmd, sizeof(cmd)));
        CHECK(!cmd[0]);
        CHECK(!tr_update_format_command_for_platform("9.9.9", NULL, good_sha, keys[i], cmd, sizeof(cmd)));
    }
    CHECK(!tr_update_format_command_for_platform("2.5.2", "https://github.com/later0day/tailremote/releases/download/v2.5.2/tailremote_2.5.2_amd64.deb", good_sha, "linux-deb-amd64", cmd, sizeof(cmd)));
    CHECK(!tr_update_format_command_for_platform("9.9.9", "https://github.com/LewisOrton/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb", good_sha, "linux-deb-amd64", cmd, sizeof(cmd)));
    CHECK(!tr_update_format_command("9.9.9;id", NULL, NULL, cmd, sizeof(cmd)));
}

typedef struct {
    atomic_bool *stop_flag;
    bool result;
} cancel_ctx_t;

static void *fetch_worker(void *arg) {
    cancel_ctx_t *ctx = (cancel_ctx_t *)arg;
    tr_update_info_t info;
    ctx->result = tr_update_fetch("2.1.0", ctx->stop_flag, &info);
    return NULL;
}

static void write_exec_script(const char *path, const char *body);

static void test_fetch_cancellation(void) {
    atomic_bool pre_stop = true;
    tr_update_info_t info;
    CHECK(!tr_update_fetch("2.1.0", &pre_stop, &info));

    /* The disposable transport signals that the real subprocess is running
     * before we cancel it; no unsafe localhost manifest exception is needed. */
    char bin[] = "/tmp/tr-update-cancel-XXXXXX";
    CHECK(mkdtemp(bin) != NULL);
    char curl_path[320], marker[320], script[1024];
    snprintf(curl_path, sizeof(curl_path), "%s/curl", bin);
    snprintf(marker, sizeof(marker), "%s/started", bin);
    snprintf(script, sizeof(script), "#!/bin/sh\n: > '%s'\n/bin/sleep 30\n", marker);
    write_exec_script(curl_path, script);
    char *old_path = getenv("PATH") ? strdup(getenv("PATH")) : NULL;
    CHECK(setenv("PATH", bin, 1) == 0);
    CHECK(setenv("TAILREMOTE_UPDATE_URL", TR_UPDATE_DEFAULT_URL, 1) == 0);
    atomic_bool stop = false;
    cancel_ctx_t ctx = { .stop_flag = &stop, .result = true };
    pthread_t th;
    CHECK(pthread_create(&th, NULL, fetch_worker, &ctx) == 0);
    int64_t began = now_ms();
    while (access(marker, F_OK) != 0 && now_ms() - began < 3000) nap_ms(10);
    CHECK(access(marker, F_OK) == 0);
    int64_t cancelled = now_ms();
    atomic_store(&stop, true);
    CHECK(pthread_join(th, NULL) == 0);
    CHECK(!ctx.result);
    CHECK(now_ms() - cancelled < 2000);
    unsetenv("TAILREMOTE_UPDATE_URL");
    if (old_path) { CHECK(setenv("PATH", old_path, 1) == 0); free(old_path); } else unsetenv("PATH");
    unlink(marker); unlink(curl_path); rmdir(bin);
}

static void write_exec_script(const char *path, const char *body) {
    FILE *f = fopen(path, "w");
    CHECK(f != NULL);
    CHECK(fputs(body, f) >= 0);
    CHECK(fclose(f) == 0);
    CHECK(chmod(path, 0755) == 0);
}


static void mock_curl_transport(const char *path, uint16_t port) {
    char script[2048];
    snprintf(script, sizeof(script),
        "#!/usr/bin/python3\nimport urllib.request,urllib.error,sys\n"
        "o=urllib.request.build_opener(urllib.request.ProxyHandler({}))\n"
        "try:\n r=o.open('http://127.0.0.1:%u/latest.json',timeout=8)\n"
        "except urllib.error.HTTPError as e:\n r=e\n"
        "sys.stdout.buffer.write(r.read())\n"
        "sys.stdout.write('\\nTAILREMOTE_HTTP_STATUS='+str(r.code)+'\\nTAILREMOTE_REDIRECT=\\n')\n", port);
    write_exec_script(path, script);
}

typedef struct {
    int srv_fd;
    atomic_bool allow_manifest;
    atomic_int release;
    atomic_bool stop;
} manifest_srv_ctx_t;

static void *manifest_server_thread(void *arg) {
    manifest_srv_ctx_t *ctx = (manifest_srv_ctx_t *)arg;
    const char *kBody = kForkFixture;
    while (!atomic_load(&ctx->stop)) {
        struct pollfd pfd = { .fd = ctx->srv_fd, .events = POLLIN, .revents = 0 };
        if (poll(&pfd, 1, 50) <= 0) continue;
        int cfd = accept(ctx->srv_fd, NULL, NULL);
        if (cfd < 0) continue;
        char req_buf[1024];
        (void)recv(cfd, req_buf, sizeof(req_buf), 0);
        while (!atomic_load(&ctx->allow_manifest) && !atomic_load(&ctx->stop)) nap_ms(20);
        if (!atomic_load(&ctx->stop)) {
            char advancing_body[4096];
            const char *body = kBody;
            int release = atomic_load(&ctx->release);
            if (release) {
                fork_fixture(advancing_body, sizeof(advancing_body), release == 231 ? "9.3.1" : "9.4.0");
                body = advancing_body;
            }
            char resp[2048];
            int rn = snprintf(resp, sizeof(resp),
                              "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                              "Content-Length: %zu\r\nConnection: close\r\n\r\n%s",
                              strlen(body), body);
            if (rn > 0) (void)send(cfd, resp, (size_t)rn, 0);
        }
        close(cfd);
    }
    return NULL;
}

static uint16_t bind_ephemeral_port(int *out_fd) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(fd >= 0);
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    CHECK(bind(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0);
    CHECK(listen(fd, 8) == 0);
    socklen_t alen = sizeof(addr);
    CHECK(getsockname(fd, (struct sockaddr *)&addr, &alen) == 0);
    uint16_t port = ntohs(addr.sin_port);
    if (out_fd) *out_fd = fd;
    else close(fd);
    return port;
}

static void test_advancing_manifest_refresh(void) {
    if (!tr_update_platform_key()) { puts("SKIP native default-platform refresh: unsupported host OS"); return; }
    manifest_srv_ctx_t ctx = {0};
    uint16_t port = bind_ephemeral_port(&ctx.srv_fd);
    atomic_store(&ctx.allow_manifest, true);
    atomic_store(&ctx.release, 231);
    pthread_t thread;
    CHECK(pthread_create(&thread, NULL, manifest_server_thread, &ctx) == 0);
    char bin[] = "/tmp/tr-update-refresh-XXXXXX";
    CHECK(mkdtemp(bin) != NULL);
    char curl_path[256];
    snprintf(curl_path, sizeof(curl_path), "%s/curl", bin);
    mock_curl_transport(curl_path, port);
    char *old_path = getenv("PATH") ? strdup(getenv("PATH")) : NULL;
    CHECK(setenv("PATH", bin, 1) == 0);
    CHECK(setenv("TAILREMOTE_UPDATE_URL", TR_UPDATE_DEFAULT_URL, 1) == 0);
    tr_update_info_t cached = {0};
    uint64_t checked = 0;
    CHECK(tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 1000, 300000));
    CHECK(cached.available && strcmp(cached.latest, "9.3.1") == 0);
    atomic_store(&ctx.release, 240);
    CHECK(tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 2000, 300000));
    CHECK(strcmp(cached.latest, "9.3.1") == 0);
    CHECK(tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 301000, 300000));
    CHECK(strcmp(cached.latest, "9.4.0") == 0);
    atomic_store(&ctx.release, 231);
    CHECK(tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 302000, 0));
    CHECK(strcmp(cached.latest, "9.3.1") == 0);
    atomic_store(&ctx.release, 240);
    CHECK(tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 363000, 60000));
    CHECK(strcmp(cached.latest, "9.4.0") == 0);
    char command[TR_UPDATE_COMMAND_CAPACITY];
    if (tr_update_platform_key()) {
        CHECK(tr_update_format_command(cached.latest, cached.pkg_url, cached.sha256, command, sizeof(command)));
        CHECK(strstr(command, "9.4.0") && !strstr(command, "9.3.1"));
    } else {
        CHECK(!tr_update_format_command(cached.latest, cached.pkg_url, cached.sha256, command, sizeof(command)));
    }
    atomic_store(&ctx.stop, true);
    CHECK(pthread_join(thread, NULL) == 0);
    close(ctx.srv_fd);
    CHECK(!tr_update_refresh_if_stale("9.3.0", NULL, &cached, &checked, 424000, 60000));
    CHECK(cached.available && strcmp(cached.latest, "9.4.0") == 0);
    unsetenv("TAILREMOTE_UPDATE_URL");
    if (old_path) { setenv("PATH", old_path, 1); free(old_path); } else unsetenv("PATH");
    unlink(curl_path); rmdir(bin);
}

static int http_req(uint16_t port, const char *method, const char *path,
                    const char *origin, const char *cookie, const char *body,
                    char *resp_buf, size_t resp_cap, const char **json_out) {
    if (json_out) *json_out = NULL;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct timeval tv = { .tv_sec = 10, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    struct sockaddr_in addr = {
        .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK), .sin_port = htons(port)
    };
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) { close(fd); return -1; }
    char req[1024];
    int n = snprintf(req, sizeof(req),
                     "%s %s HTTP/1.1\r\nHost: 127.0.0.1:%u\r\n%s%s%s%s%s%s%s%zu\r\n"
                     "Connection: close\r\n\r\n%s",
                     method, path, (unsigned)port,
                     origin ? "Origin: " : "", origin ? origin : "", origin ? "\r\n" : "",
                     cookie ? "Cookie: tr_auth=" : "", cookie ? cookie : "", cookie ? "\r\n" : "",
                     body ? "Content-Type: application/json\r\nContent-Length: " : "Content-Length: ",
                     body ? strlen(body) : (size_t)0, body ? body : "");
    CHECK(n > 0 && (size_t)n < sizeof(req));
    CHECK(send(fd, req, (size_t)n, 0) == (ssize_t)n);
    size_t total = 0;
    while (total + 1 < resp_cap) {
        ssize_t r = recv(fd, resp_buf + total, resp_cap - 1 - total, 0);
        if (r <= 0) break;
        total += (size_t)r;
    }
    close(fd);
    resp_buf[total] = '\0';
    int status = -1;
    (void)sscanf(resp_buf, "HTTP/%*d.%*d %d", &status);
    char *sep = strstr(resp_buf, "\r\n\r\n");
    if (sep && json_out) *json_out = sep + 4;
    return status;
}

static struct {
    pid_t host_pid;
    manifest_srv_ctx_t mctx;
    pthread_t mth;
    bool mth_started;
    char tmpdir[256];
} g_http_cleanup = { .host_pid = 0, .mctx = { .srv_fd = -1 } };

static void cleanup_http_contract(void) {
    if (g_http_cleanup.host_pid > 0) {
        kill(g_http_cleanup.host_pid, SIGTERM);
        (void)waitpid(g_http_cleanup.host_pid, NULL, 0);
        g_http_cleanup.host_pid = 0;
    }
    if (g_http_cleanup.mth_started) {
        atomic_store(&g_http_cleanup.mctx.stop, true);
        (void)pthread_join(g_http_cleanup.mth, NULL);
        g_http_cleanup.mth_started = false;
    }
    if (g_http_cleanup.mctx.srv_fd >= 0) {
        close(g_http_cleanup.mctx.srv_fd);
        g_http_cleanup.mctx.srv_fd = -1;
    }
    if (g_http_cleanup.tmpdir[0]) {
        static const char *const kFiles[] = {
            "launched", "fail_term", "settings.json",
            "bin/omarchy-launch-floating-terminal-with-presentation", "bin/curl",
            "web/index.html"
        };
        char p[384];
        for (size_t i = 0; i < sizeof(kFiles) / sizeof(kFiles[0]); ++i) {
            snprintf(p, sizeof(p), "%s/%s", g_http_cleanup.tmpdir, kFiles[i]);
            (void)unlink(p);
        }
        snprintf(p, sizeof(p), "%s/bin", g_http_cleanup.tmpdir);
        (void)rmdir(p);
        snprintf(p, sizeof(p), "%s/web", g_http_cleanup.tmpdir);
        (void)rmdir(p);
        (void)rmdir(g_http_cleanup.tmpdir);
        g_http_cleanup.tmpdir[0] = '\0';
    }
}

static void test_http_update_contract(const char *host_bin) {
    char tmpdir[] = "/tmp/tr-update-http-XXXXXX";
    CHECK(mkdtemp(tmpdir) != NULL);
    snprintf(g_http_cleanup.tmpdir, sizeof(g_http_cleanup.tmpdir), "%s", tmpdir);
    atexit(cleanup_http_contract);

    char bin_dir[256], web_dir[256], idx_path[300], settings_path[300];
    char curl_link[300], term_path[320], fail_path[300], marker_path[300];
    snprintf(bin_dir, sizeof(bin_dir), "%s/bin", tmpdir);
    snprintf(web_dir, sizeof(web_dir), "%s/web", tmpdir);
    snprintf(idx_path, sizeof(idx_path), "%s/index.html", web_dir);
    snprintf(settings_path, sizeof(settings_path), "%s/settings.json", tmpdir);
    snprintf(curl_link, sizeof(curl_link), "%s/curl", bin_dir);
    snprintf(term_path, sizeof(term_path), "%s/omarchy-launch-floating-terminal-with-presentation", bin_dir);
    snprintf(fail_path, sizeof(fail_path), "%s/fail_term", tmpdir);
    snprintf(marker_path, sizeof(marker_path), "%s/launched", tmpdir);

    CHECK(mkdir(bin_dir, 0755) == 0);
    CHECK(mkdir(web_dir, 0755) == 0);
    write_exec_script(idx_path, "<!doctype html><script></script>");
    const char *curl_real = access("/usr/bin/curl", X_OK) == 0 ? "/usr/bin/curl" : "/bin/curl";
    (void)curl_real; // curl transport is replaced after the fixture port is known.

    char term_script[768];
    snprintf(term_script, sizeof(term_script),
             "#!/bin/sh\nif [ -f '%s' ]; then exit 1; fi\necho x >> '%s'\nexit 0\n",
             fail_path, marker_path);
    write_exec_script(term_path, term_script);
    write_exec_script(fail_path, "1");

    uint16_t manifest_port = bind_ephemeral_port(&g_http_cleanup.mctx.srv_fd);
    uint16_t host_port = bind_ephemeral_port(NULL);

    atomic_store(&g_http_cleanup.mctx.allow_manifest, false);
    atomic_store(&g_http_cleanup.mctx.stop, false);
    CHECK(pthread_create(&g_http_cleanup.mth, NULL, manifest_server_thread, &g_http_cleanup.mctx) == 0);
    g_http_cleanup.mth_started = true;

    char port_str[16], upd_url[128], origin[64];
    snprintf(port_str, sizeof(port_str), "%u", (unsigned)host_port);
    snprintf(upd_url, sizeof(upd_url), "%s", TR_UPDATE_DEFAULT_URL);
    mock_curl_transport(curl_link, manifest_port);
    snprintf(origin, sizeof(origin), "http://127.0.0.1:%u", (unsigned)host_port);

    pid_t pid = fork();
    CHECK(pid >= 0);
    if (pid == 0) {
        int devnull = open("/dev/null", O_RDWR);
        if (devnull >= 0) {
            dup2(devnull, STDOUT_FILENO);
            dup2(devnull, STDERR_FILENO);
            close(devnull);
        }
        setenv("TAILREMOTE_UPDATE_URL", upd_url, 1);
        setenv("TAILREMOTE_SETTINGS_PATH", settings_path, 1);
        setenv("PATH", bin_dir, 1);
        setenv("XDG_RUNTIME_DIR", tmpdir, 1);
        unsetenv("WAYLAND_DISPLAY");
        unsetenv("HYPRLAND_INSTANCE_SIGNATURE");
        char *const argv[] = {
            (char *)host_bin, "up", "--direct",
            "--port", port_str, "--token", "TEST12",
            "--no-serve", "--web-dir", web_dir, NULL
        };
        execv(host_bin, argv);
        _exit(127);
    }
    g_http_cleanup.host_pid = pid;

    char resp[8192];
    const char *body = NULL;
    int st = -1;
    for (int i = 0; i < 100; ++i) {
        st = http_req(host_port, "GET", "/api/status", NULL, NULL, NULL, resp, sizeof(resp), &body);
        if (st == 401) break;
        nap_ms(50);
    }
    CHECK(st == 401);

    /* Auth and Origin guards on POST /api/update/install */
    CHECK(http_req(host_port, "POST", "/api/update/install", "http://evil.example", NULL, NULL,
                   resp, sizeof(resp), &body) == 403);
    CHECK(http_req(host_port, "POST", "/api/update/install", origin, NULL, NULL,
                   resp, sizeof(resp), &body) == 401);
    CHECK(http_req(host_port, "POST", "/api/auth", origin, NULL, "{\"token\":\"TEST12\"}",
                   resp, sizeof(resp), &body) == 200);

    /* Idle /api/status omits "available" and /api/update/install returns 409 */
    CHECK(http_req(host_port, "GET", "/api/status", NULL, "TEST12", NULL,
                   resp, sizeof(resp), &body) == 200);
    tr_jv_t *root = tr_json_parse(body, strlen(body));
    CHECK(root != NULL);
    const tr_jv_t *upd = tr_jv_get(root, "update");
    CHECK(upd != NULL);
    CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "idle") == 0);
    CHECK(tr_jv_get(upd, "available") == NULL);
    tr_json_free(root);

    CHECK(http_req(host_port, "POST", "/api/update/install", origin, "TEST12", NULL,
                   resp, sizeof(resp), &body) == 409);

    /* Release manifest and wait for update availability */
    atomic_store(&g_http_cleanup.mctx.allow_manifest, true);
    bool got_avail = false;
    for (int i = 0; i < 80; ++i) {
        st = http_req(host_port, "GET", "/api/status", NULL, "TEST12", NULL,
                      resp, sizeof(resp), &body);
        if (st == 200 && body) {
            root = tr_json_parse(body, strlen(body));
            upd = tr_jv_get(root, "update");
            if (upd && strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "available") == 0) {
                CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "available"), ""), "9.9.9") == 0);
                CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "latest"), ""), "9.9.9") == 0);
                CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "notes"), ""), "Linux update notifications and bug fixes.") == 0);
                got_avail = true;
                tr_json_free(root);
                break;
            }
            tr_json_free(root);
        }
        nap_ms(50);
    }
    CHECK(got_avail);

    /* Wrong Origin is rejected even when authenticated */
    CHECK(http_req(host_port, "POST", "/api/update/install", "http://evil.example", "TEST12", NULL,
                   resp, sizeof(resp), &body) == 403);

    /* Unsupported distro rejects /api/update/install with 409 without spawning a terminal */
    if (!tr_update_platform_key()) {
        CHECK(http_req(host_port, "POST", "/api/update/install", origin, "TEST12", NULL,
                       resp, sizeof(resp), &body) == 409);
        CHECK(access(marker_path, F_OK) != 0);
        cleanup_http_contract();
        return;
    }

    /* Terminal work is queued without blocking the HTTP handler. */
    CHECK(http_req(host_port, "POST", "/api/update/install", origin, "TEST12", NULL,
                   resp, sizeof(resp), &body) == 200);
    root = tr_json_parse(body, strlen(body));
    CHECK(root != NULL);
    upd = tr_jv_get(root, "update");
    CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "available") == 0);
    CHECK(tr_jv_bool(tr_jv_get(upd, "launching"), false));
    tr_json_free(root);
    bool failed_launch = false;
    for (int i = 0; i < 100; ++i) {
        CHECK(http_req(host_port, "GET", "/api/status", NULL, "TEST12", NULL,
                       resp, sizeof(resp), &body) == 200);
        root = tr_json_parse(body, strlen(body));
        upd = tr_jv_get(root, "update");
        failed_launch = strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "error") == 0;
        if (failed_launch) CHECK(tr_jv_str(tr_jv_get(upd, "error"), "")[0]);
        tr_json_free(root);
        if (failed_launch) break;
        nap_ms(20);
    }
    CHECK(failed_launch);

    /* Terminal launch success returns 200 with state "available" */
    CHECK(unlink(fail_path) == 0);
    CHECK(http_req(host_port, "POST", "/api/update/install", origin, "TEST12", NULL,
                   resp, sizeof(resp), &body) == 200);
    root = tr_json_parse(body, strlen(body));
    CHECK(root != NULL);
    CHECK(tr_jv_bool(tr_jv_get(root, "ok"), false) == true);
    CHECK(tr_jv_bool(tr_jv_get(root, "queued"), false) == true);
    upd = tr_jv_get(root, "update");
    CHECK(upd != NULL);
    CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "available"), ""), "9.9.9") == 0);
    CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "latest"), ""), "9.9.9") == 0);
    CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "available") == 0);
    CHECK(tr_jv_bool(tr_jv_get(upd, "launching"), false));
    tr_json_free(root);

    struct stat mst;
    bool launched = false;
    for (int i = 0; i < 100; ++i) {
        if (stat(marker_path, &mst) == 0 && mst.st_size >= 2) {
            launched = true;
            break;
        }
        nap_ms(10);
    }
    CHECK(launched);
    off_t first_size = mst.st_size;
    bool ready = false;
    for (int i = 0; i < 100; ++i) {
        CHECK(http_req(host_port, "GET", "/api/status", NULL, "TEST12", NULL,
                       resp, sizeof(resp), &body) == 200);
        root = tr_json_parse(body, strlen(body));
        upd = tr_jv_get(root, "update");
        CHECK(strcmp(tr_jv_str(tr_jv_get(upd, "state"), ""), "available") == 0);
        ready = !tr_jv_bool(tr_jv_get(upd, "launching"), true);
        tr_json_free(root);
        if (ready) break;
        nap_ms(10);
    }
    CHECK(ready);

    /* Repeated POST within cooldown returns 200 with launched:false and does not re-spawn */
    CHECK(http_req(host_port, "POST", "/api/update/install", origin, "TEST12", NULL,
                   resp, sizeof(resp), &body) == 200);
    root = tr_json_parse(body, strlen(body));
    CHECK(root != NULL);
    CHECK(tr_jv_bool(tr_jv_get(root, "ok"), false) == true);
    CHECK(tr_jv_bool(tr_jv_get(root, "launched"), true) == false);
    tr_json_free(root);
    CHECK(stat(marker_path, &mst) == 0 && mst.st_size == first_size);

    kill(pid, SIGTERM);
    int wstatus = 0;
    CHECK(waitpid(pid, &wstatus, 0) == pid);
    g_http_cleanup.host_pid = 0;
    CHECK(WIFEXITED(wstatus) && WEXITSTATUS(wstatus) == 0);

    cleanup_http_contract();
}

static void test_notes_i18n(void) {
    static const char *const k_vars[3] = { "LC_ALL", "LC_MESSAGES", "LANG" };
    char *saved[3] = {0};
    for (int i = 0; i < 3; ++i) {
        const char *v = getenv(k_vars[i]);
        saved[i] = v ? strdup(v) : NULL;
    }
    const char *i18n_json = "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"notes\":\"Top notes\",\"platforms\":{\"linux-arch-x86_64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-arm64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"}},\"notesI18n\":{\"en\":\"En notes\",\"zh-Hans\":\"Hans notes\",\"zh-Hant\":\"Hant notes\",\"ja\":\"Ja notes\"}}";
    const char *empty_i18n = "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"notes\":\"Top notes\",\"platforms\":{\"linux-arch-x86_64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-arm64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"}},\"notesI18n\":{}}";
    const char *partial_i18n = "{\"repository\":\"later0day/tailremote\",\"channel\":\"fork\",\"version\":\"9.9.9\",\"notes\":\"Top notes\",\"platforms\":{\"linux-arch-x86_64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote-9.9.9-1-x86_64.pkg.tar.zst\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-amd64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"},\"linux-deb-arm64\":{\"version\":\"9.9.9\",\"urls\":[\"https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_arm64.deb\"],\"sha256\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"}},\"notesI18n\":{\"en\":\"En fb\",\"ja\":\"\"}}";
    static const struct { const char *all, *msg, *lang, *want; } k_cases[] = {
        { NULL, NULL, "zh_CN.UTF-8", "Hans notes" },
        { NULL, NULL, "zh_TW.UTF-8", "Hant notes" },
        { NULL, "ja_JP.UTF-8", "zh_CN.UTF-8", "Ja notes" },
        { "C", "POSIX", "sv_SE.UTF-8", "En notes" },
        { "C", NULL, NULL, "En notes" },
    };
    tr_update_info_t info;
    for (size_t i = 0; i < sizeof(k_cases) / sizeof(k_cases[0]); ++i) {
        const char *vals[3] = { k_cases[i].all, k_cases[i].msg, k_cases[i].lang };
        for (int j = 0; j < 3; ++j)
            (void)(vals[j] ? setenv(k_vars[j], vals[j], 1) : unsetenv(k_vars[j]));
        CHECK(tr_update_parse_manifest_for_platform(i18n_json, strlen(i18n_json), "2.0.0", "linux-deb-amd64", &info));
        CHECK(strcmp(info.notes, k_cases[i].want) == 0);
    }
    setenv("LC_ALL", "ja_JP.UTF-8", 1);
    CHECK(tr_update_parse_manifest_for_platform(partial_i18n, strlen(partial_i18n), "2.0.0", "linux-deb-amd64", &info));
    CHECK(strcmp(info.notes, "En fb") == 0);
    CHECK(tr_update_parse_manifest_for_platform(empty_i18n, strlen(empty_i18n), "2.0.0", "linux-deb-amd64", &info));
    CHECK(strcmp(info.notes, "Top notes") == 0);
    for (int i = 0; i < 3; ++i) {
        if (saved[i]) { setenv(k_vars[i], saved[i], 1); free(saved[i]); }
        else unsetenv(k_vars[i]);
    }
}

extern int test_update_platform_contracts(void);

int main(int argc, char **argv) {
    test_semver_comparisons();
    test_manifest_parsing();
    test_notes_i18n();
    test_command_formatting();
    g_checks += test_update_platform_contracts();
    test_fetch_cancellation();
    test_advancing_manifest_refresh();
    if (argc > 1 && argv[1][0]) {
        test_http_update_contract(argv[1]);
    }
    printf("[test_update_check] PASS (%d checks)\n", g_checks);
    return 0;
}
