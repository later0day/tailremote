#include "tailrtc_internal.h"
#include "test_common.h"

#include <stdlib.h>
#include <string.h>
#if !defined(_WIN32)
#include <fcntl.h>
#endif
#if defined(__APPLE__)
#include <time.h>
#endif

typedef struct {
    uint8_t packet[128];
    unsigned expected_max;
    int count;
} playout_packet_t;

static uint8_t *acquire_packet(void *ctx, size_t *cap)
{
    playout_packet_t *packet = ctx;
    *cap = sizeof(packet->packet);
    return packet->packet;
}

static int check_packet(void *ctx, size_t len)
{
    playout_packet_t *packet = ctx;
    const uint8_t *p = packet->packet;
    CHECK(len >= 21u && p[0] == 0x90u);
    CHECK(tailrtc_rd_be16(p + 12) == 0xBEDEu);
    CHECK(p[16] == 0x52u && p[17] == 0u);
    CHECK((((unsigned)p[18] & 15u) << 8 | p[19]) == packet->expected_max);
    packet->count++;
    return 0;
}

static void check_playout(tailrtc_t *rtc, unsigned max_10ms)
{
    playout_packet_t packet = {.expected_max = max_10ms};
    const uint8_t frame[] = {0, 0, 0, 1, 0x41, 0x80};
    CHECK(tailrtc_h264_packetize_frame(&rtc->rtp_sender, frame, sizeof(frame),
          0, 90000u, 0, NULL, 0, NULL, 0, acquire_packet, check_packet, &packet) == 1);
    CHECK(packet.count == 1);
}

static void test_queued_audio_transport_service(tailrtc_t *rtc,
                                               tailrtc_sock_t peer_sock,
                                               tailrtc_srtp_t *srtp,
                                               const tailrtc_video_frame_t *frame)
{
    tailrtc_video_frame_t vf = *frame;
    vf.rtp_timestamp_90khz += 1500u;
    int fragments = tailrtc_send_video_frame_ex(rtc, &vf);
    CHECK(fragments > 450);
    CHECK(!atomic_load(&rtc->offer_ready));
    CHECK(atomic_load(&rtc->audio_head) == atomic_load(&rtc->audio_tail));
    const uint64_t video_base = atomic_load(&rtc->packets_sent);
    const uint64_t audio_base = rtc->audio_packets_sent;
    const uint8_t opus_frame[] = {0xf8u, 0xffu, 0xfeu};
    unsigned audio_enqueued = 0u, audio_received = 0u, video_received = 0u;
    unsigned turns = 0u;
    uint64_t queued_at_video = 0u, max_queued_video = 0u;
    int first_audio_at = -1;

    while (video_received < (unsigned)fragments || audio_received < audio_enqueued) {
        CHECK(++turns <= (unsigned)fragments);
        if (rtc->audio_packets_sent - audio_base == audio_enqueued &&
            tailrtc_slab_used(&rtc->tx_slab) > 0u) {
            /* The wait starts at publication to the sender, not at a receive.
             * No background media drain runs without an offer, so the packet
             * count is stable until the production send turn below. */
            queued_at_video = atomic_load(&rtc->packets_sent) - video_base;
            audio_enqueued++;
            CHECK(tailrtc_send_audio_packet(rtc, opus_frame, sizeof(opus_frame),
                                           48000u + audio_enqueued * 960u) == 0);
            CHECK(atomic_load(&rtc->audio_head) - atomic_load(&rtc->audio_tail) == 1u);
            CHECK(tailrtc_slab_used(&rtc->tx_slab) > 0u);
        }
        rtc->pacer_last_us -= 50000ULL;
        /* The real I/O loop calls this same turn. The test does not select
         * audio/video order or call either drain on its own in this scenario. */
        int result = tailrtc_transport_send_turn(rtc, tailrtc_now_ms());
        CHECK(result == 0 || result == 3);

        uint8_t rx[2048];
        ssize_t n;
        while ((n = tailrtc_recvfrom(peer_sock, rx, sizeof(rx), 0, NULL, NULL)) > 0) {
            int len = (int)n;
            CHECK(tailrtc_srtp_unprotect_rtp(srtp, rx, &len) == 0);
            if ((rx[1] & 127u) == 111u) {
                CHECK(audio_received + 1u == audio_enqueued);
                CHECK(tailrtc_rd_be32(rx + 4) == 48000u + audio_enqueued * 960u);
                CHECK(len == (int)(12u + sizeof(opus_frame)));
                CHECK(memcmp(rx + 12, opus_frame, sizeof(opus_frame)) == 0);
                CHECK(video_received >= queued_at_video);
                uint64_t queued_video = video_received - queued_at_video;
                if (queued_video > max_queued_video) max_queued_video = queued_video;
                if (first_audio_at < 0) first_audio_at = (int)video_received;
                audio_received++;
            } else {
                CHECK((rx[1] & 127u) == 96u);
                CHECK(++video_received <= (unsigned)fragments);
                if (rx[1] & 128u) CHECK(video_received == (unsigned)fragments);
            }
        }
        CHECK(video_received == atomic_load(&rtc->packets_sent) - video_base);
        CHECK(audio_received == rtc->audio_packets_sent - audio_base);
    }
    CHECK(video_received == (unsigned)fragments);
    CHECK(tailrtc_slab_used(&rtc->tx_slab) == 0u);
    CHECK(audio_enqueued > 1u && audio_received == audio_enqueued);
    CHECK(atomic_load(&rtc->audio_head) == atomic_load(&rtc->audio_tail));
    CHECK(first_audio_at >= 0 && first_audio_at <= 16);
    fprintf(stderr, "Transport audio service: IDR complete, %u video, %u queued/sent audio, "
                    "first audio at %d, pending 0, max queued wait %llu video packets\n",
            video_received, audio_received, first_audio_at, (unsigned long long)max_queued_video);
    CHECK(max_queued_video <= 30u);
}

static void test_clean_lan_post_idr_pacer_debt_bound(void)
{
    tailrtc_config_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    tailrtc_t *rtc = tailrtc_create(&cfg);
    CHECK(rtc != NULL);

    tailrtc_srtp_keys_t keys;
    memset(&keys, 0x33, sizeof(keys));
    keys.profile = TAILRTC_SRTP_AES128_CM_HMAC_SHA1_80;
    keys.local_key_len = 30u;
    keys.remote_key_len = 30u;
    tailrtc_srtp_t *srtp = tailrtc_srtp_create(&keys);
    CHECK(srtp != NULL);

    /* Keep reception separate from rtc->sock, which its I/O thread can read. */
    tailrtc_sock_t peer_sock = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(tailrtc_sock_is_valid(peer_sock));
#if defined(_WIN32)
    u_long one = 1;
    CHECK(ioctlsocket(peer_sock, FIONBIO, &one) == 0);
#else
    int flags = fcntl(peer_sock, F_GETFL, 0);
    CHECK(flags >= 0 && fcntl(peer_sock, F_SETFL, flags | O_NONBLOCK) == 0);
#endif
    struct sockaddr_storage norm;
    socklen_t norm_len = 0;
    struct sockaddr_in dst4;
    memset(&dst4, 0, sizeof(dst4));
    dst4.sin_family = AF_INET;
    dst4.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(bind(peer_sock, (struct sockaddr *)&dst4, sizeof(dst4)) == 0);
    socklen_t peer_len = sizeof(dst4);
    CHECK(getsockname(peer_sock, (struct sockaddr *)&dst4, &peer_len) == 0);
    struct sockaddr_storage raw;
    memset(&raw, 0, sizeof(raw));
    memcpy(&raw, &dst4, sizeof(dst4));
    CHECK(tailrtc_normalize_peer_addr(rtc, &raw, &norm, &norm_len) == 0);

    rtc->remote_addr = norm;
    rtc->remote_addr_len = norm_len;
    rtc->has_remote_addr = 1;
    rtc->io_rtt_ms = 2.0;
    rtc->bwe.min_rtt_ms = 2.0;
    rtc->bwe.target_bps = 4000000u;
    atomic_store(&rtc->srtp, srtp);
    atomic_store(&rtc->connected, 1);
    atomic_store(&rtc->video_enabled, 1);
    tailrtc_rtp_sender_init(&rtc->rtp_sender, 0x11223344u, 96u, 1180u);

    const size_t idr_len = 560000u;
    uint8_t *idr = (uint8_t *)calloc(1, 4u + idr_len);
    CHECK(idr != NULL);
    idr[3] = 1u;
    idr[4] = 0x65u;
    tailrtc_video_frame_t vf;
    memset(&vf, 0, sizeof(vf));
    vf.codec = TAILRTC_CODEC_H264;
    vf.data = idr;
    vf.len = 4u + idr_len;
    vf.rtp_timestamp_90khz = 90000u;
    vf.is_keyframe = 1;

    CHECK(tailrtc_send_video_frame_ex(rtc, &vf) > 450);
    CHECK(tailrtc_drain_tx_slab(rtc) == 0);
    CHECK(tailrtc_slab_used(&rtc->tx_slab) == 0u);
    CHECK(rtc->pacer_tokens_bytes >= -32768.0);

    uint8_t sink[2048];
    while (tailrtc_recvfrom(peer_sock, sink, sizeof(sink), 0, NULL, NULL) > 0) {}

    rtc->pacer_last_us -= 5000ULL;
    const size_t p_len = 16000u;
    idr[4] = 0x41u;
    vf.len = 4u + p_len;
    vf.rtp_timestamp_90khz = 91500u;
    vf.is_keyframe = 0;
    CHECK(tailrtc_send_video_frame_ex(rtc, &vf) > 10);
    CHECK(tailrtc_drain_tx_slab(rtc) == 0);
    CHECK(tailrtc_slab_used(&rtc->tx_slab) == 0u);
    CHECK(rtc->pacer_next_wait_us == 0ULL);
    while (tailrtc_recvfrom(peer_sock, sink, sizeof(sink), 0, NULL, NULL) > 0) {}

    atomic_store(&rtc->audio_enabled, 1);
    atomic_store(&rtc->audio_pt, 111u);
    tailrtc_rtp_sender_init(&rtc->audio_rtp_sender, rtc->audio_ssrc, 111u, 1200u);
    rtc->last_audio_send_us = tailrtc_now_us();
    rtc->bwe.burst_delivery_bps = 150000000.0;
    idr[4] = 0x65u;
    vf.len = 4u + idr_len;
    vf.rtp_timestamp_90khz = 93000u;
    vf.is_keyframe = 1;
    int fragments = tailrtc_send_video_frame_ex(rtc, &vf);
    CHECK(fragments > 450);
    /* With no offer, the I/O thread does not drain media. Queue audio before
     * each controlled TX turn instead of waiting for the receiver to run. */
    CHECK(!atomic_load(&rtc->offer_ready));
    const uint8_t opus_frame[] = {0xf8u, 0xffu, 0xfeu};
    unsigned audio_sent = 0u;
    int video_received = 0, last_audio_at = 0, peak_burst = 0;
    do {
        CHECK(++audio_sent <= (unsigned)fragments);
        CHECK(tailrtc_send_audio_packet(rtc, opus_frame, sizeof(opus_frame), audio_sent * 960u) == 0);
        tailrtc_drain_audio_ring(rtc);
        CHECK(rtc->audio_packets_sent == audio_sent);
        rtc->pacer_last_us -= 50000ULL;
        uint64_t before = rtc->bytes_sent;
        int result = tailrtc_drain_tx_slab(rtc);
        uint64_t burst = rtc->bytes_sent - before;
        CHECK(burst > 0 && burst <= 16384u);
        unsigned audio_received = 0u;
        ssize_t n;
        while ((n = tailrtc_recvfrom(peer_sock, sink, sizeof(sink), 0, NULL, NULL)) > 0) {
            int len = (int)n;
            CHECK(tailrtc_srtp_unprotect_rtp(srtp, sink, &len) == 0);
            if ((sink[1] & 127u) == 111u) {
                CHECK(audio_received++ == 0u);
                CHECK(tailrtc_rd_be32(sink + 4) == audio_sent * 960u);
                CHECK(len == (int)(12u + sizeof(opus_frame)));
                CHECK(memcmp(sink + 12, opus_frame, sizeof(opus_frame)) == 0);
                last_audio_at = video_received;
            } else {
                CHECK((sink[1] & 127u) == 96u);
                CHECK(audio_received == 1u);
                int run = ++video_received - last_audio_at;
                if (run > peak_burst) peak_burst = run;
            }
        }
        CHECK(audio_received == 1u);
        if (result == 0) break;
        CHECK(result == 3);
    } while (1);
    CHECK(tailrtc_slab_used(&rtc->tx_slab) == 0u);
    CHECK(video_received == fragments);
    CHECK(peak_burst <= 30);
    printf("Audio priority: %d video packets, %u queued audio packets, longest video run %d packets\n",
           video_received, audio_sent, peak_burst);

    test_queued_audio_transport_service(rtc, peer_sock, srtp, &vf);

    free(idr);
    tailrtc_destroy(rtc);
    tailrtc_sock_close(peer_sock);
}

void test_media_clock_contract(void)
{
    test_clean_lan_post_idr_pacer_debt_bound();

    tailrtc_t *rtc = calloc(1, sizeof(*rtc));
    CHECK(rtc != NULL);
    tailrtc_mutex_init(&rtc->send_lock);
    tailrtc_rtp_sender_init(&rtc->rtp_sender, 123u, 104u, 1180u);
    tailrtc_rtp_sender_set_playout_delay(&rtc->rtp_sender, 5u);
    atomic_store(&rtc->audio_enabled, 1);
    tailrtc_update_playout_delay(rtc, 1.0);
    check_playout(rtc, 0u);

    rtc->last_audio_send_us = tailrtc_now_us();
    tailrtc_update_playout_delay(rtc, 1.0);
    check_playout(rtc, 8u);
    tailrtc_update_playout_delay(rtc, 16.0);
    check_playout(rtc, 11u);
    tailrtc_update_playout_delay(rtc, 60.0);
    check_playout(rtc, 20u);
    tailrtc_update_playout_delay(rtc, 140.0);
    check_playout(rtc, 35u);
    rtc->bwe.qdelay_ms = 25.0;
    tailrtc_update_playout_delay(rtc, 2.0);
    check_playout(rtc, 35u);
    rtc->bwe.qdelay_ms = 0.0;

    atomic_store(&rtc->audio_enabled, 0);
    tailrtc_drain_audio_ring(rtc);
    check_playout(rtc, 0u);
    tailrtc_update_playout_delay(rtc, 16.0);
    check_playout(rtc, 0u);

    atomic_store(&rtc->audio_enabled, 1);
    rtc->last_audio_send_us = tailrtc_now_us();
    tailrtc_update_playout_delay(rtc, 16.0);
    check_playout(rtc, 11u);
    rtc->last_audio_send_us = tailrtc_now_us() - 2000001ULL;
    tailrtc_drain_audio_ring(rtc);
    check_playout(rtc, 0u);
    tailrtc_update_playout_delay(rtc, 16.0);
    check_playout(rtc, 0u);

#if defined(__APPLE__)
    uint64_t host_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#else
    uint64_t host_ns = tailrtc_now_ms() * 1000000ULL;
#endif
    host_ns -= 17000000ULL;
    tailrtc_set_media_clock(rtc, host_ns);
    uint64_t anchor_ms = rtc->rtp_sender.clock_mono_ms;
    CHECK(anchor_ms == host_ns / 1000000ULL);
    uint64_t now_ms;
    do {
        now_ms = tailrtc_media_now_ms();
    } while (now_ms < anchor_ms + 2u);
    CHECK(now_ms - anchor_ms < 1000u);
    uint8_t sr[28];
    const uint32_t rates[] = {90000u, 48000u};
    const uint64_t ticks[] = {now_ms, now_ms + 17u, now_ms + 2000u};
    for (size_t stream = 0; stream < 2u; stream++) {
        tailrtc_rtp_sender_t *sender = stream ? &rtc->audio_rtp_sender : &rtc->rtp_sender;
        uint32_t rate = rates[stream];
        uint32_t anchor = (uint32_t)((host_ns / 1000000000ULL) * rate +
                          (host_ns % 1000000000ULL) * rate / 1000000000ULL);
        sender->last_rtp_ts = 0xDEADBEEFu;
        sender->last_rtp_mono_ms = now_ms;
        for (size_t tick = 0; tick < 3u; tick++) {
            CHECK(tailrtc_rtcp_build_sr_clock(sender, rate, 1700000000000000ULL + tick * 10000000ULL,
                  ticks[tick], sr, sizeof(sr)) == 28);
            uint32_t expected = anchor + (uint32_t)((ticks[tick] - anchor_ms) * rate / 1000ULL);
            CHECK(tailrtc_rd_be32(sr + 16) == expected);
        }
    }
    tailrtc_mutex_destroy(&rtc->send_lock);
    free(rtc);
}
