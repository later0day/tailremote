#include "tailrtc_internal.h"

#include <string.h>

#define STUN_COOKIE 0x2112a442u
#define STUN_FP_XOR 0x5354554eu

/* Cloud Direct publishes public mappings only. A private/CGNAT/unspecified,
 * multicast, documentation or reserved mapping is not an Internet fallback. */
static int public_ipv4(uint32_t net)
{
    uint32_t a = ntohl(net);
    return (a >> 24) != 0 && (a >> 24) != 10 && (a >> 24) != 127 &&
        (a & 0xffc00000u) != 0x64400000u &&
        (a & 0xffff0000u) != 0xa9fe0000u &&
        (a & 0xfff00000u) != 0xac100000u &&
        (a & 0xffffff00u) != 0xc0000000u &&
        (a & 0xffffff00u) != 0xc0000200u &&
        (a & 0xffff0000u) != 0xc0a80000u &&
        (a & 0xfffe0000u) != 0xc6120000u &&
        (a & 0xffffff00u) != 0xc6336400u &&
        (a & 0xffffff00u) != 0xcb007100u && (a >> 28) < 14;
}

int tailrtc_stun_parse_mapping(const uint8_t *pkt, size_t len,
                               const uint8_t tx_id[12], struct sockaddr_in *mapped)
{
    if (!pkt || !mapped || len < 20 || len > 1500 ||
        tailrtc_rd_be16(pkt) != 0x0101 || tailrtc_rd_be32(pkt + 4) != STUN_COOKIE ||
        memcmp(pkt + 8, tx_id, 12) != 0 ||
        tailrtc_rd_be16(pkt + 2) != len - 20 || ((len - 20) & 3u)) return -1;
    int found = 0, fingerprint = 0;
    struct sockaddr_in result;
    memset(&result, 0, sizeof(result));
    result.sin_family = AF_INET;
    for (size_t off = 20; off < len;) {
        if (off + 4 > len || fingerprint) return -1;
        uint16_t type = tailrtc_rd_be16(pkt + off);
        size_t n = tailrtc_rd_be16(pkt + off + 2);
        size_t padded = (n + 3u) & ~3u;
        if (padded > len - off - 4) return -1;
        const uint8_t *v = pkt + off + 4;
        if (type == 0x0020) {
            if (found || n != 8 || v[0] != 0 || v[1] != 1) return -1;
            result.sin_port = htons((uint16_t)(tailrtc_rd_be16(v + 2) ^ 0x2112u));
            result.sin_addr.s_addr = htonl(tailrtc_rd_be32(v + 4) ^ STUN_COOKIE);
            if (!result.sin_port || !public_ipv4(result.sin_addr.s_addr)) return -1;
            found = 1;
        } else if (type == 0x8028) {
            if (n != 4 || off + 8 != len ||
                tailrtc_rd_be32(v) != (tailrtc_crc32(pkt, off) ^ STUN_FP_XOR)) return -1;
            fingerprint = 1;
        } else if (type < 0x8000 && type != 0x0001 && type != 0x0008 && type != 0x001c) {
            /* Unknown comprehension-required attribute. */
            return -1;
        }
        off += 4 + padded;
    }
    if (!found) return -1;
    *mapped = result;
    return 0;
}

int tailrtc_start_ipv4_gather(tailrtc_t *rtc, const char *const *server_ips,
                             const uint16_t *server_ports, size_t count, uint32_t timeout_ms)
{
    if (!rtc || !server_ips || !server_ports || !count || count > TAILRTC_MAX_STUN_SERVERS ||
        rtc->has_offer || atomic_load_explicit(&rtc->stop_flag, memory_order_acquire) ||
        atomic_load_explicit(&rtc->tailscale_only, memory_order_acquire)) return -1;
    tailrtc_gather_transaction_t txs[TAILRTC_MAX_STUN_SERVERS];
    memset(txs, 0, sizeof(txs));
    for (size_t i = 0; i < count; ++i) {
        struct sockaddr_storage raw;
        memset(&raw, 0, sizeof(raw));
        struct sockaddr_in *server = (struct sockaddr_in *)&raw;
        server->sin_family = AF_INET;
        server->sin_port = htons(server_ports[i]);
        if (!server_ports[i] || !server_ips[i] || inet_pton(AF_INET, server_ips[i], &server->sin_addr) != 1 ||
            tailrtc_random_bytes(txs[i].id, sizeof(txs[i].id)) != 0 ||
            tailrtc_normalize_peer_addr(rtc, &raw, &txs[i].server, &txs[i].server_len) != 0) return -1;
        /* Route lookup only; no packet leaves this temporary socket. The actual
         * Binding request and mapping always use rtc->sock / rtc->local_port. */
        tailrtc_sock_t probe = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (tailrtc_sock_is_valid(probe)) {
            struct sockaddr_in base;
            socklen_t n = sizeof(base);
            if (connect(probe, (const struct sockaddr *)server, sizeof(*server)) == 0 &&
                getsockname(probe, (struct sockaddr *)&base, &n) == 0) {
                (void)inet_ntop(AF_INET, &base.sin_addr, txs[i].related_ip, sizeof(txs[i].related_ip));
            }
            tailrtc_sock_close(probe);
        }
        if (!txs[i].related_ip[0]) memcpy(txs[i].related_ip, "0.0.0.0", 8);
    }
    tailrtc_mutex_lock(&rtc->stats_lock);
    if (rtc->gather_state != TAILRTC_GATHER_IDLE) {
        tailrtc_mutex_unlock(&rtc->stats_lock);
        return -1;
    }
    memcpy(rtc->gather_txs, txs, sizeof(txs));
    rtc->gather_tx_count = count;
    rtc->gather_state = TAILRTC_GATHER_PENDING;
    rtc->gather_deadline_ms = tailrtc_now_ms() + (timeout_ms < 100 ? 100 : timeout_ms > 2000 ? 2000 : timeout_ms);
    tailrtc_mutex_unlock(&rtc->stats_lock);
    if (tailrtc_transport_start_io(rtc) != 0) {
        tailrtc_cancel_ipv4_gather(rtc);
        return -1;
    }
    tailrtc_wake_io_thread(rtc);
    return 0;
}

void tailrtc_cancel_ipv4_gather(tailrtc_t *rtc)
{
    if (!rtc) return;
    tailrtc_mutex_lock(&rtc->stats_lock);
    rtc->gather_state = TAILRTC_GATHER_CANCELLED;
    rtc->srflx_count = 0;
    memset(rtc->srflx, 0, sizeof(rtc->srflx));
    tailrtc_mutex_unlock(&rtc->stats_lock);
    tailrtc_wake_io_thread(rtc);
}

static void send_mapping_request(tailrtc_t *rtc, const tailrtc_gather_transaction_t *tx, const uint8_t id[12])
{
    uint8_t req[28] = {0};
    tailrtc_wr_be16(req, 0x0001);
    tailrtc_wr_be16(req + 2, 8);
    tailrtc_wr_be32(req + 4, STUN_COOKIE);
    memcpy(req + 8, id, 12);
    tailrtc_wr_be16(req + 20, 0x8028);
    tailrtc_wr_be16(req + 22, 4);
    tailrtc_wr_be32(req + 24, tailrtc_crc32(req, 20) ^ STUN_FP_XOR);
    (void)tailrtc_sendto(rtc->sock, req, sizeof(req), 0, (const struct sockaddr *)&tx->server, tx->server_len);
}

void tailrtc_gather_tick(tailrtc_t *rtc, uint64_t now)
{
    int state = atomic_load_explicit(&rtc->gather_state, memory_order_acquire);
    if (state != TAILRTC_GATHER_PENDING && state != TAILRTC_GATHER_COMPLETE) return;
    if (atomic_load_explicit(&rtc->stop_flag, memory_order_acquire)) return;
    if (state == TAILRTC_GATHER_COMPLETE &&
        (!atomic_load_explicit(&rtc->gather_keepalive_at_ms, memory_order_acquire) ||
         now < atomic_load_explicit(&rtc->gather_keepalive_at_ms, memory_order_acquire) ||
         !atomic_load_explicit(&rtc->offer_ready, memory_order_acquire) ||
         atomic_load_explicit(&rtc->ice_connected, memory_order_acquire))) return;
    tailrtc_mutex_lock(&rtc->stats_lock);
    if (rtc->gather_state == TAILRTC_GATHER_COMPLETE) {
        /* One bounded refresh while the native <=15 s handshake is pending.
         * Once ICE has a verified peer, its checks/consent maintain that path.
         * Refresh replies never modify the already-published SDP or ICE state. */
        if (rtc->gather_keepalive_at_ms && now >= rtc->gather_keepalive_at_ms &&
            atomic_load_explicit(&rtc->offer_ready, memory_order_acquire) &&
            !atomic_load_explicit(&rtc->ice_connected, memory_order_acquire)) {
            for (size_t i = 0; i < rtc->gather_tx_count; ++i) {
                uint8_t id[12];
                if (rtc->gather_txs[i].complete && tailrtc_random_bytes(id, sizeof(id)) == 0)
                    send_mapping_request(rtc, &rtc->gather_txs[i], id);
            }
            rtc->gather_keepalive_at_ms = 0;
        }
        goto done;
    }
    if (rtc->gather_state != TAILRTC_GATHER_PENDING) goto done;
    if (now >= rtc->gather_deadline_ms) {
        rtc->gather_state = rtc->srflx_count ? TAILRTC_GATHER_COMPLETE : TAILRTC_GATHER_TIMED_OUT;
        if (rtc->srflx_count) rtc->gather_keepalive_at_ms = now + 10000;
        goto done;
    }
    for (size_t i = 0; i < rtc->gather_tx_count; ++i) {
        tailrtc_gather_transaction_t *tx = &rtc->gather_txs[i];
        if (tx->complete || tx->attempts >= 3 || now < tx->next_send_ms) continue;
        send_mapping_request(rtc, tx, tx->id);
        tx->attempts++;
        /* RFC 8489 initial RTO 500 ms, then exponential backoff. */
        tx->next_send_ms = now + (tx->attempts == 1 ? 500 : 1000);
    }
done:
    tailrtc_mutex_unlock(&rtc->stats_lock);
}

int tailrtc_gather_handle_packet(tailrtc_t *rtc, const uint8_t *pkt, size_t len,
                                 const struct sockaddr_storage *from)
{
    if (atomic_load_explicit(&rtc->gather_state, memory_order_acquire) != TAILRTC_GATHER_PENDING) return 0;
    int consumed = 0;
    tailrtc_mutex_lock(&rtc->stats_lock);
    if (rtc->gather_state != TAILRTC_GATHER_PENDING) goto done;
    if (tailrtc_now_ms() >= rtc->gather_deadline_ms) goto done;
    for (size_t i = 0; i < rtc->gather_tx_count; ++i) {
        tailrtc_gather_transaction_t *tx = &rtc->gather_txs[i];
        if (len < 20 || !tx->attempts || tx->complete || memcmp(pkt + 8, tx->id, 12) ||
            !tailrtc_sockaddr_eq((const struct sockaddr *)from, (const struct sockaddr *)&tx->server)) continue;
        consumed = 1;
        struct sockaddr_in mapped;
        if (tailrtc_stun_parse_mapping(pkt, len, tx->id, &mapped) != 0) break;
        tx->complete = 1;
        tailrtc_srflx_candidate_t candidate;
        memset(&candidate, 0, sizeof(candidate));
        (void)inet_ntop(AF_INET, &mapped.sin_addr, candidate.ip, sizeof(candidate.ip));
        candidate.port = ntohs(mapped.sin_port);
        memcpy(candidate.related_ip, tx->related_ip, sizeof(candidate.related_ip));
        candidate.related_port = rtc->local_port;
        int duplicate = 0, pending = 0;
        for (size_t j = 0; j < rtc->srflx_count; ++j) {
            if (rtc->srflx[j].port == candidate.port && !strcmp(rtc->srflx[j].ip, candidate.ip)) duplicate = 1;
        }
        if (!duplicate && rtc->srflx_count < TAILRTC_MAX_STUN_SERVERS) rtc->srflx[rtc->srflx_count++] = candidate;
        for (size_t j = 0; j < rtc->gather_tx_count; ++j) if (!rtc->gather_txs[j].complete) pending = 1;
        if (!pending) {
            rtc->gather_keepalive_at_ms = tailrtc_now_ms() + 10000;
            rtc->gather_state = TAILRTC_GATHER_COMPLETE;
        }
        break;
    }
done:
    tailrtc_mutex_unlock(&rtc->stats_lock);
    return consumed;
}
