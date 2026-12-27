// SPDX-License-Identifier: GPL-2.0
// Keep one route socket open across the shell's state checks. Notifications are
// wakeups only: the service always checks the live Realtek interface and IP.
#include <errno.h>
#include <linux/rtnetlink.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

enum { ROUTE_FD = 3, CHANGED = 0, FAILED = 1, TIMEOUT = 2 };

static int subscribe(void)
{
    struct sockaddr_nl addr = {
        .nl_family = AF_NETLINK,
        .nl_groups = RTMGRP_LINK | RTMGRP_IPV4_IFADDR
    };
    int fd = socket(AF_NETLINK, SOCK_RAW, NETLINK_ROUTE);
    if (fd < 0)
        return -1;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        (fd != ROUTE_FD && dup2(fd, ROUTE_FD) < 0)) {
        int error = errno;
        close(fd);
        errno = error;
        return -1;
    }
    if (fd != ROUTE_FD)
        close(fd);
    return 0;
}

static int relevant(struct nlmsghdr *h, int bytes, unsigned int index)
{
    for (; NLMSG_OK(h, bytes); h = NLMSG_NEXT(h, bytes)) {
        switch (h->nlmsg_type) {
        case RTM_NEWLINK:
        case RTM_DELLINK: {
            if (h->nlmsg_len < NLMSG_LENGTH(sizeof(struct ifinfomsg)))
                return 1;
            struct ifinfomsg *link = NLMSG_DATA(h);
            if (index && (unsigned int)link->ifi_index == index)
                return 1; // includes a rename away from tether
            int len = IFLA_PAYLOAD(h);
            for (struct rtattr *a = IFLA_RTA(link); RTA_OK(a, len); a = RTA_NEXT(a, len))
                if (a->rta_type == IFLA_IFNAME && RTA_PAYLOAD(a) == sizeof("tether") &&
                    !memcmp(RTA_DATA(a), "tether", sizeof("tether")))
                    return 1;
            break;
        }
        case RTM_NEWADDR:
        case RTM_DELADDR: {
            if (h->nlmsg_len < NLMSG_LENGTH(sizeof(struct ifaddrmsg)))
                return 1;
            struct ifaddrmsg *ip = NLMSG_DATA(h);
            if (ip->ifa_family == AF_INET && ip->ifa_index == index)
                return 1;
            break;
        }
        case NLMSG_OVERRUN:
        case NLMSG_ERROR:
            return 1;
        }
    }
    return bytes != 0; // resync if a message was cut short
}

static int64_t now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int wait_for_change(unsigned int index, int seconds)
{
    struct pollfd p = { .fd = ROUTE_FD, .events = POLLIN };
    int64_t end = now_ms() + seconds * 1000;
    for (;;) {
        int timeout = seconds ? (int)(end - now_ms()) : -1;
        if (seconds && timeout <= 0)
            return TIMEOUT;
        int rc = poll(&p, 1, timeout);
        if (rc == 0)
            return TIMEOUT;
        if (rc < 0 && errno == EINTR)
            continue;
        if (rc < 0 || (p.revents & (POLLNVAL | POLLHUP)))
            return FAILED;
        struct sockaddr_nl from = {0};
        socklen_t len = sizeof(from);
        union { struct nlmsghdr hdr; char data[32768]; } buf;
        ssize_t n = recvfrom(ROUTE_FD, buf.data, sizeof(buf.data), MSG_TRUNC,
                             (struct sockaddr *)&from, &len);
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0 && errno == ENOBUFS)
            return CHANGED; // notifications dropped: reread live state
        if (n <= 0)
            return FAILED;
        if (from.nl_pid != 0)
            continue;
        if ((size_t)n > sizeof(buf.data) || relevant(&buf.hdr, n, index))
            return CHANGED;
    }
}

#ifndef WATCH_TEST
int main(int argc, char **argv)
{
    if (argc != 3)
        return FAILED;
    if (strcmp(argv[1], "start") == 0) {
        // Subscribe before the initial snapshot. The shell keeps FD 3 open
        // even while the hotspot starts, so plug/IP events queue up.
        int ok = subscribe() == 0;
        if (!ok)
            perror("wlan-watch subscribe");
        execl("/system/bin/sh", "sh", argv[2], ok ? "--subscribed" : "--fallback", (char *)NULL);
        perror("wlan-watch exec");
        return FAILED;
    }
    // A blocking wait must terminate when NEMESIS stops the service.
    if (prctl(PR_SET_PDEATHSIG, SIGTERM) < 0 || getppid() == 1)
        return FAILED;
    return wait_for_change(strtoul(argv[1], NULL, 10), atoi(argv[2]));
}
#endif
