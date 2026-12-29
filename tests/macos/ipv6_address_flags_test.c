/* Exercise the production ioctl bridge with real Darwin SDK flag constants.
 * Only ioctl's read result is injected; no interface/route flags are changed. */
#include <net/if.h>
#include <netinet/in.h>
#include <netinet6/in6_var.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>

static int injected_flags;
static int injected_result;
static unsigned ioctl_calls;

static int flags_test_ioctl(int fd, unsigned long request, ...)
{
    va_list args;
    va_start(args, request);
    struct in6_ifreq *req = va_arg(args, struct in6_ifreq *);
    va_end(args);
    ++ioctl_calls;
    if (fd < 0 || request != SIOCGIFAFLAG_IN6 || !req || strcmp(req->ifr_name, "flag-fixture")) return -1;
    if (injected_result == 0) req->ifr_ifru.ifru_flags6 = injected_flags;
    return injected_result;
}

#define ioctl flags_test_ioctl
#include "../../macos/Sources/CTailRTC/rtc_ipv6_flags.c"
#undef ioctl

int main(void)
{
    static const struct { const char *name; int flags; int usable; } cases[] = {
        {"stable", 0, 1},
        {"optimistic-only", IN6_IFF_OPTIMISTIC, 0},
        {"tentative-only", IN6_IFF_TENTATIVE, 0},
        {"optimistic-and-tentative", IN6_IFF_OPTIMISTIC | IN6_IFF_TENTATIVE, 0},
        {"dad-in-progress", IN6_IFF_DADPROGRESS, 0},
        {"stable-temporary", IN6_IFF_TEMPORARY, 1},
        {"stable-temporary-autoconf", IN6_IFF_TEMPORARY | IN6_IFF_AUTOCONF, 1},
        {"temporary-optimistic", IN6_IFF_TEMPORARY | IN6_IFF_OPTIMISTIC, 0},
        {"temporary-tentative", IN6_IFF_TEMPORARY | IN6_IFF_TENTATIVE, 0},
        {"deprecated", IN6_IFF_DEPRECATED, 0},
        {"duplicate", IN6_IFF_DUPLICATED, 0},
        {"detached", IN6_IFF_DETACHED, 0},
        {"anycast", IN6_IFF_ANYCAST, 0},
    };
    struct sockaddr_in6 address;
    memset(&address, 0, sizeof(address));
    address.sin6_len = sizeof(address);
    address.sin6_family = AF_INET6;
    address.sin6_addr = in6addr_loopback; /* only an ioctl argument; never sent */
    unsigned failed = 0;
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        injected_flags = cases[i].flags;
        unsigned before = ioctl_calls;
        int got = tailrtc_ipv6_address_usable("flag-fixture", &address);
        if (got != cases[i].usable || ioctl_calls != before + 1) {
            fprintf(stderr, "FAIL %s expected=%d actual=%d ioctl-called=%u\n",
                    cases[i].name, cases[i].usable, got, ioctl_calls - before);
            ++failed;
        }
    }
    injected_result = -1;
    if (tailrtc_ipv6_address_usable("flag-fixture", &address) != 0) ++failed;
    if (tailrtc_ipv6_address_usable(NULL, &address) != 0 ||
        tailrtc_ipv6_address_usable("flag-fixture", NULL) != 0 ||
        tailrtc_ipv6_address_usable("interface-name-exceeding-limit", &address) != 0) ++failed;
    printf("Darwin IPv6 address flags: vectors=13 boundary-groups=2 failures=%u\n", failed);
    return failed ? 1 : 0;
}
