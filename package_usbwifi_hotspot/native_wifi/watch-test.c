// Run under qemu-arm in the build container. No changes to host networking.
#define WATCH_TEST
#include "wlan-watch.c"
#include <assert.h>

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "request-ip")) {
        // Queue real IPv4 messages on the subscription inherited from mksh.
        struct sockaddr_nl kernel = { .nl_family = AF_NETLINK };
        struct { struct nlmsghdr h; struct ifaddrmsg addr; } req = {
            .h = { .nlmsg_type = RTM_GETADDR, .nlmsg_len = sizeof(req),
                   .nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP },
            .addr = { .ifa_family = AF_INET }
        };
        assert(sendto(ROUTE_FD, &req, sizeof(req), 0,
                      (struct sockaddr *)&kernel, sizeof(kernel)) == sizeof(req));
        return 0;
    }
    struct {
        struct nlmsghdr h;
        struct ifinfomsg info;
        struct rtattr attr;
        char name[8];
    } link = {
        .h = { .nlmsg_type = RTM_NEWLINK, .nlmsg_len = sizeof(link) },
        .info = { .ifi_index = 9 },
        .attr = { .rta_type = IFLA_IFNAME, .rta_len = RTA_LENGTH(7) },
        .name = "tether"
    };
    assert(relevant(&link.h, sizeof(link), 0));
    link.h.nlmsg_type = RTM_DELLINK;
    assert(relevant(&link.h, sizeof(link), 9));
    strcpy(link.name, "wlan0"); // the car's own Wi-Fi
    link.attr.rta_len = RTA_LENGTH(6);
    assert(!relevant(&link.h, sizeof(link), 8));

    struct {
        struct nlmsghdr h;
        struct ifaddrmsg ip;
    } addr = {
        .h = { .nlmsg_type = RTM_NEWADDR, .nlmsg_len = sizeof(addr) },
        .ip = { .ifa_family = AF_INET, .ifa_index = 9 }
    };
    assert(relevant(&addr.h, sizeof(addr), 9));
    assert(!relevant(&addr.h, sizeof(addr), 8));
    addr.h.nlmsg_type = RTM_DELADDR;
    assert(relevant(&addr.h, sizeof(addr), 9));
    addr.ip.ifa_family = AF_INET6;
    assert(!relevant(&addr.h, sizeof(addr), 9));
    addr.h.nlmsg_type = NLMSG_OVERRUN;
    assert(relevant(&addr.h, sizeof(addr), 9));

    assert(subscribe() == 0);
    // Ask the kernel for real interface messages (including loopback).
    struct sockaddr_nl kernel = { .nl_family = AF_NETLINK };
    struct { struct nlmsghdr h; struct ifinfomsg info; } req = {
        .h = { .nlmsg_type = RTM_GETLINK, .nlmsg_len = sizeof(req),
               .nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP }
    };
    assert(sendto(ROUTE_FD, &req, sizeof(req), 0,
                  (struct sockaddr *)&kernel, sizeof(kernel)) == sizeof(req));
    assert(wait_for_change(1, 2) == CHANGED);
    assert(wait_for_change(0, 1) == TIMEOUT);
    puts("ARM Netlink tests passed");
}
