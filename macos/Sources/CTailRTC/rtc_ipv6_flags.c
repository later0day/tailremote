#include <net/if.h>
#include <netinet/in.h>
#include <netinet6/in6_var.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <string.h>
#include <unistd.h>

/* Read-only per-address state. Unknown state is not safe to publish as GUA. */
int tailrtc_ipv6_address_usable(const char *name, const struct sockaddr_in6 *address)
{
    if (!name || !address || strlen(name) >= IFNAMSIZ) return 0;
    int fd = socket(AF_INET6, SOCK_DGRAM, 0);
    if (fd < 0) return 0;
    struct in6_ifreq req;
    memset(&req, 0, sizeof(req));
    memcpy(req.ifr_name, name, strlen(name));
    req.ifr_ifru.ifru_addr = *address;
    int rc = ioctl(fd, SIOCGIFAFLAG_IN6, &req);
    close(fd);
    int excluded = IN6_IFF_ANYCAST | IN6_IFF_TENTATIVE | IN6_IFF_OPTIMISTIC | IN6_IFF_DUPLICATED | IN6_IFF_DETACHED | IN6_IFF_DEPRECATED;
    return rc == 0 && !(req.ifr_ifru.ifru_flags6 & excluded);
}
