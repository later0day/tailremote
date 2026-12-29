#include "tailrtc_internal.h"
#include "test_common.h"
#include <stdio.h>
#include <string.h>
#if !defined(_WIN32)
#include <poll.h>
#include <unistd.h>
#endif

static void sleep_ms(unsigned ms)
{
#if defined(_WIN32)
    Sleep(ms);
#else
    usleep(ms * 1000u);
#endif
}

static int readable(tailrtc_sock_t sock, int timeout)
{
#if defined(_WIN32)
    WSAPOLLFD fd = {.fd = sock, .events = POLLRDNORM};
    return WSAPoll(&fd, 1, timeout) > 0;
#else
    struct pollfd fd = {.fd = sock, .events = POLLIN};
    return poll(&fd, 1, timeout) > 0;
#endif
}

static tailrtc_sock_t server(uint16_t *port)
{
    tailrtc_sock_t s = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(tailrtc_sock_is_valid(s));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(bind(s, (struct sockaddr *)&addr, sizeof(addr)) == 0);
    socklen_t len = sizeof(addr);
    CHECK(getsockname(s, (struct sockaddr *)&addr, &len) == 0);
    *port = ntohs(addr.sin_port);
    return s;
}

/* Controlled STUN responder. The returned public literal is synthetic; tests
 * below prove wire handling, not that this fake mapping is Internet-reachable. */
static size_t response(uint8_t *out, const uint8_t id[12])
{
    memset(out, 0, 40);
    tailrtc_wr_be16(out, 0x0101);
    tailrtc_wr_be16(out + 2, 20);
    tailrtc_wr_be32(out + 4, 0x2112a442u);
    memcpy(out + 8, id, 12);
    tailrtc_wr_be16(out + 20, 0x0020);
    tailrtc_wr_be16(out + 22, 8);
    out[25] = 1;
    tailrtc_wr_be16(out + 26, 45678u ^ 0x2112u);
    tailrtc_wr_be32(out + 28, 0x01020304u ^ 0x2112a442u);
    tailrtc_wr_be16(out + 32, 0x8028);
    tailrtc_wr_be16(out + 34, 4);
    tailrtc_wr_be32(out + 36, tailrtc_crc32(out, 32) ^ 0x5354554eu);
    return 40;
}

static void test_parser(void)
{
    uint8_t id[12] = {1, 2, 3}, out[64];
    struct sockaddr_in mapped;
    size_t len = response(out, id);
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) == 0);
    CHECK(ntohs(mapped.sin_port) == 45678);
    CHECK(ntohl(mapped.sin_addr.s_addr) == 0x01020304u);
    id[1] ^= 1;
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0);
    id[1] ^= 1;
    out[39] ^= 1; /* fingerprint */
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0);
    response(out, id); out[25] = 2; /* not IPv4 */
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0);
    response(out, id); tailrtc_wr_be16(out + 22, 12); /* malformed */
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0);
    response(out, id); tailrtc_wr_be32(out + 28, 0xc0a80102u ^ 0x2112a442u);
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0); /* never publish LAN mapping */
    response(out, id); tailrtc_wr_be16(out + 2, 24);
    CHECK(tailrtc_stun_parse_mapping(out, len, id, &mapped) < 0);
    response(out, id); /* duplicate XOR attribute (no fingerprint) */
    memcpy(out + 32, out + 20, 12); tailrtc_wr_be16(out + 2, 24);
    CHECK(tailrtc_stun_parse_mapping(out, 44, id, &mapped) < 0);
}

static tailrtc_t *gather(tailrtc_sock_t s, uint16_t port, uint8_t *request,
                         struct sockaddr_storage *from, socklen_t *from_len, unsigned timeout)
{
    tailrtc_config_t cfg = {0};
    tailrtc_t *rtc = tailrtc_create(&cfg);
    CHECK(rtc);
    const char *ips[] = {"127.0.0.1"};
    CHECK(tailrtc_start_ipv4_gather(rtc, ips, &port, 1, timeout) == 0);
    CHECK(readable(s, 1000));
    *from_len = sizeof(*from);
    CHECK(tailrtc_recvfrom(s, request, 128, 0, (struct sockaddr *)from, from_len) == 28);
    CHECK(tailrtc_rd_be16(request) == 1);
    CHECK(from->ss_family == AF_INET);
    CHECK(ntohs(((struct sockaddr_in *)from)->sin_port) == tailrtc_local_port(rtc));
    return rtc;
}

static tailrtc_stats_t stats(tailrtc_t *rtc) { tailrtc_stats_t st; tailrtc_get_stats(rtc, &st); return st; }

static void wait_done(tailrtc_t *rtc)
{
    uint64_t end = tailrtc_now_ms() + 2500;
    while (stats(rtc).ipv4_gather_state == TAILRTC_GATHER_PENDING && tailrtc_now_ms() < end) sleep_ms(5);
    CHECK(stats(rtc).ipv4_gather_state != TAILRTC_GATHER_PENDING);
}

static void test_real_udp_source_transaction_and_answer(int cancel_before_refresh)
{
    uint16_t port, rogue_port;
    tailrtc_sock_t s = server(&port), rogue = server(&rogue_port);
    uint8_t req[128], out[64];
    struct sockaddr_storage from;
    socklen_t from_len;
    tailrtc_t *rtc = gather(s, port, req, &from, &from_len, 1200);
    size_t len = response(out, req + 8);
    CHECK(tailrtc_sendto(rogue, out, len, 0, (struct sockaddr *)&from, from_len) == (ssize_t)len);
    sleep_ms(30);
    CHECK(stats(rtc).ipv4_srflx_count == 0);
    out[8] ^= 1;
    CHECK(tailrtc_sendto(s, out, len, 0, (struct sockaddr *)&from, from_len) == (ssize_t)len);
    sleep_ms(30);
    CHECK(stats(rtc).ipv4_srflx_count == 0);
    response(out, req + 8);
    CHECK(tailrtc_sendto(s, out, len, 0, (struct sockaddr *)&from, from_len) == (ssize_t)len);
    wait_done(rtc);
    CHECK(stats(rtc).ipv4_gather_state == TAILRTC_GATHER_COMPLETE);
    CHECK(stats(rtc).ipv4_srflx_count == 1);
    CHECK(!stats(rtc).ice_connected && !stats(rtc).connected); /* gather != ICE */
    char offer[1500], answer[4096], related[80];
    snprintf(offer, sizeof(offer), "v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0\r\n"
        "m=video 9 UDP/TLS/RTP/SAVPF 104\r\na=mid:0\r\na=ice-ufrag:test\r\na=ice-pwd:testpassword012345678901\r\n"
        "a=fingerprint:sha-256 %s\r\na=setup:actpass\r\na=recvonly\r\na=rtcp-mux\r\na=rtpmap:104 H264/90000\r\n"
        "a=fmtp:104 packetization-mode=1;profile-level-id=640032\r\n", tailrtc_dtls_fingerprint(rtc->dtls));
    CHECK(tailrtc_handle_offer(rtc, offer, NULL, 0, answer, sizeof(answer)) == 0);
    CHECK(strstr(answer, "1.2.3.4 45678 typ srflx") != NULL);
    CHECK(strstr(answer, "m=video 45678 UDP/TLS/RTP/SAVPF") != NULL);
    snprintf(related, sizeof(related), "raddr 127.0.0.1 rport %u", (unsigned)tailrtc_local_port(rtc));
    CHECK(strstr(answer, related) != NULL);
    CHECK(strstr(answer, "typ host") == NULL);
    CHECK(tailrtc_renegotiate_offer(rtc, offer, NULL, 0, answer, sizeof(answer)) == 0);
    if (cancel_before_refresh) {
        tailrtc_cancel_ipv4_gather(rtc);
        tailrtc_gather_tick(rtc, tailrtc_now_ms() + 10001);
        CHECK(!readable(s, 30));
        CHECK(stats(rtc).ipv4_gather_state == TAILRTC_GATHER_CANCELLED);
        CHECK(stats(rtc).ipv4_srflx_count == 0 && !stats(rtc).ice_connected);
        tailrtc_destroy(rtc);
        tailrtc_sock_close(s); tailrtc_sock_close(rogue);
        return;
    }
    tailrtc_gather_tick(rtc, tailrtc_now_ms() + 10001);
    CHECK(readable(s, 500));
    uint8_t refresh[128];
    struct sockaddr_storage refreshed_from;
    socklen_t refreshed_len = sizeof(refreshed_from);
    CHECK(tailrtc_recvfrom(s, refresh, sizeof(refresh), 0, (struct sockaddr *)&refreshed_from, &refreshed_len) == 28);
    CHECK(memcmp(refresh + 8, req + 8, 12) != 0);
    CHECK(tailrtc_sockaddr_eq((struct sockaddr *)&from, (struct sockaddr *)&refreshed_from));
    response(out, refresh + 8);
    CHECK(tailrtc_sendto(s, out, 40, 0, (struct sockaddr *)&from, from_len) == 40);
    sleep_ms(30);
    tailrtc_gather_tick(rtc, tailrtc_now_ms() + 20001);
    CHECK(!readable(s, 30)); /* only one refresh, bounded until handshake deadline */
    CHECK(stats(rtc).ipv4_srflx_count == 1 && !stats(rtc).ice_connected);
    tailrtc_destroy(rtc);
    tailrtc_sock_close(s); tailrtc_sock_close(rogue);
}

static void test_timeout_cancel_destroy_late_response(void)
{
    for (int mode = 0; mode < 3; ++mode) {
        uint16_t port;
        tailrtc_sock_t s = server(&port);
        uint8_t req[128], out[64];
        struct sockaddr_storage from;
        socklen_t from_len;
        tailrtc_t *rtc = gather(s, port, req, &from, &from_len, 120);
        if (mode == 0) { wait_done(rtc); CHECK(stats(rtc).ipv4_gather_state == TAILRTC_GATHER_TIMED_OUT); }
        else if (mode == 1) tailrtc_cancel_ipv4_gather(rtc);
        else {
            uint64_t start = tailrtc_now_ms();
            tailrtc_destroy(rtc); rtc = NULL;
            CHECK(tailrtc_now_ms() - start < 200); /* destroy joins, no sleep until timeout */
        }
        size_t len = response(out, req + 8);
        CHECK(tailrtc_sendto(s, out, len, 0, (struct sockaddr *)&from, from_len) == (ssize_t)len);
        if (rtc) {
            sleep_ms(30);
            CHECK(stats(rtc).ipv4_srflx_count == 0);
            CHECK(!stats(rtc).ice_connected);
            CHECK(stats(rtc).ipv4_gather_state == (mode == 0 ? TAILRTC_GATHER_TIMED_OUT : TAILRTC_GATHER_CANCELLED));
            tailrtc_destroy(rtc);
        }
        tailrtc_sock_close(s);
    }
}

static void test_two_servers_do_not_cross_bind_and_deduplicate(void)
{
    for (int duplicate = 0; duplicate <= 1; ++duplicate) {
        uint16_t ports[2];
        tailrtc_sock_t sockets[2] = {server(&ports[0]), server(&ports[1])};
        const char *ips[] = {"127.0.0.1", "127.0.0.1"};
        tailrtc_config_t cfg = {0};
        tailrtc_t *rtc = tailrtc_create(&cfg);
        CHECK(rtc && tailrtc_start_ipv4_gather(rtc, ips, ports, 2, 1000) == 0);
        uint8_t req[2][128], out[64];
        struct sockaddr_storage from[2];
        socklen_t lens[2] = {sizeof(from[0]), sizeof(from[1])};
        for (int i = 0; i < 2; ++i) {
            CHECK(readable(sockets[i], 1000));
            CHECK(tailrtc_recvfrom(sockets[i], req[i], sizeof(req[i]), 0, (struct sockaddr *)&from[i], &lens[i]) == 28);
        }
        CHECK(memcmp(req[0] + 8, req[1] + 8, 12) != 0);
        response(out, req[0] + 8);
        CHECK(tailrtc_sendto(sockets[1], out, 40, 0, (struct sockaddr *)&from[0], lens[0]) == 40);
        sleep_ms(20);
        CHECK(stats(rtc).ipv4_srflx_count == 0);
        CHECK(tailrtc_sendto(sockets[0], out, 40, 0, (struct sockaddr *)&from[0], lens[0]) == 40);
        response(out, req[1] + 8);
        if (!duplicate) {
            tailrtc_wr_be16(out + 26, 45679u ^ 0x2112u);
            tailrtc_wr_be32(out + 36, tailrtc_crc32(out, 32) ^ 0x5354554eu);
        }
        CHECK(tailrtc_sendto(sockets[1], out, 40, 0, (struct sockaddr *)&from[1], lens[1]) == 40);
        wait_done(rtc);
        CHECK(stats(rtc).ipv4_srflx_count == (duplicate ? 1u : 2u));
        tailrtc_destroy(rtc);
        tailrtc_sock_close(sockets[0]); tailrtc_sock_close(sockets[1]);
    }
}

static void test_real_retransmission_backoff_and_bound(void)
{
    uint16_t port;
    tailrtc_sock_t s = server(&port);
    uint8_t req[128], original_id[12];
    struct sockaddr_storage from;
    socklen_t len;
    tailrtc_t *rtc = gather(s, port, req, &from, &len, 1800);
    memcpy(original_id, req + 8, 12);
    uint64_t first = tailrtc_now_ms();
    CHECK(readable(s, 900));
    CHECK(tailrtc_recvfrom(s, req, sizeof(req), 0, (struct sockaddr *)&from, &len) == 28);
    uint64_t second = tailrtc_now_ms();
    CHECK(second - first >= 450);
    CHECK(!memcmp(original_id, req + 8, 12));
    CHECK(readable(s, 1300));
    CHECK(tailrtc_recvfrom(s, req, sizeof(req), 0, (struct sockaddr *)&from, &len) == 28);
    CHECK(tailrtc_now_ms() - second >= 900);
    CHECK(!memcmp(original_id, req + 8, 12));
    wait_done(rtc);
    CHECK(stats(rtc).ipv4_gather_state == TAILRTC_GATHER_TIMED_OUT);
    CHECK(!readable(s, 100)); /* no fourth request after the application bound */
    tailrtc_destroy(rtc);
    tailrtc_sock_close(s);
}

int main(void)
{
#if defined(_WIN32)
    WSADATA wsa;
    CHECK(WSAStartup(MAKEWORD(2, 2), &wsa) == 0);
#endif
    test_parser();
    test_real_udp_source_transaction_and_answer(0);
    test_real_udp_source_transaction_and_answer(1);
    test_timeout_cancel_destroy_late_response();
    test_two_servers_do_not_cross_bind_and_deduplicate();
    test_real_retransmission_backoff_and_bound();
    puts("test_stun_gather: PASS (parser, source/transaction, same socket, SDP, timeout/cancel/destroy/late)");
    return 0;
}
