// SPDX-License-Identifier: GPL-2.0
// The adapter's own hotspot on tether, next to the car's Wi-Fi if it has any.
//   tether-ap run <hostapd> <entropy file> <hostapd.conf>   hostapd, and DHCP for its phones, until either ends
//   tether-ap copy <hostapd> <copy>                         the car's hostapd with a client list of its own
// DHCP goes over a packet socket: the car's DHCP server may hold UDP port 67, and its firewall may close it.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/filter.h>
#include <linux/if_packet.h>
#include <net/ethernet.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define IFACE "tether"
#define EXTERNAL_AP "/data/nemesis/epp/external-ap"
#define NET 0xC0A8C100u // 192.168.193.0/24, the subnet in service.sh
#define SERVER (NET + 1)
#define LEASE 86400
enum { FIRST = 10, POOL = 50, DISCOVER = 1, OFFER, REQUEST, DECLINE, ACK, NAK };

struct packet {
    uint8_t vihl, tos;
    uint16_t len, id, frag;
    uint8_t ttl, proto;
    uint16_t ipsum;
    uint32_t src, dst;
    uint16_t sport, dport, udplen, udpsum;
    uint8_t op, htype, hlen, hops;
    uint32_t xid;
    uint16_t secs, flags;
    uint32_t ciaddr, yiaddr, siaddr, giaddr;
    uint8_t chaddr[16], names[192];
    uint32_t magic;
    uint8_t opt[60]; // 300 bytes of BOOTP: some clients drop less
} __attribute__((packed));

static uint8_t leases[POOL][6];

static uint32_t sum(const void *data, size_t n, uint32_t s)
{
    const uint8_t *p = data;
    for (size_t i = 0; i < n; i++)
        s += i & 1 ? p[i] : p[i] << 8;
    return s;
}

static uint16_t fold(uint32_t s)
{
    while (s >> 16)
        s = (s & 0xffff) + (s >> 16);
    return htons(~s);
}

// The address of this phone: the one it has, else the one it asks for if that is free, else the next free one.
static uint32_t address(const uint8_t *mac, uint32_t want)
{
    static const uint8_t none[6];
    static int oldest;
    int i, slot = -1;
    for (i = 0; i < POOL; i++)
        if (!memcmp(leases[i], mac, 6))
            return NET + FIRST + i;
    if (want >= NET + FIRST && want < NET + FIRST + POOL && !memcmp(leases[want - NET - FIRST], none, 6))
        slot = want - NET - FIRST;
    for (i = 0; slot < 0 && i < POOL; i++)
        if (!memcmp(leases[i], none, 6))
            slot = i;
    if (slot < 0)
        slot = oldest++ % POOL;
    memcpy(leases[slot], mac, 6);
    return NET + FIRST + slot;
}

static uint8_t *option(uint8_t *o, uint8_t code, uint32_t value)
{
    *o++ = code;
    *o++ = 4;
    value = htonl(value);
    memcpy(o, &value, 4);
    return o + 4;
}

// Turns a DHCP request into its answer. 0: nothing to say to it.
static int answer(const uint8_t *in, size_t n, struct packet *out)
{
    size_t ip = n ? (in[0] & 15) * 4 : 0, i;
    const size_t fixed = offsetof(struct packet, opt) - 20;
    uint32_t want = 0, server = 0, mine;
    uint8_t type = 0, *o;
    struct packet q;

    if (n < 20 || in[0] >> 4 != 4 || ip < 20 || n < ip + fixed)
        return 0;
    memcpy(&q.sport, in + ip, fixed);
    if (in[9] != IPPROTO_UDP || q.dport != htons(67) || q.op != 1 || q.htype != 1 || q.hlen != 6 ||
        q.magic != htonl(0x63825363) || (q.chaddr[0] & 1))
        return 0;
    for (i = ip + fixed; i < n && in[i] != 255; i += in[i] ? 2 + in[i + 1] : 1) {
        if (!in[i])
            continue;
        if (i + 1 >= n || i + 2 + in[i + 1] > n)
            return 0;
        if (in[i] == 53 && in[i + 1] == 1)
            type = in[i + 2];
        else if (in[i] == 50 && in[i + 1] == 4)
            memcpy(&want, in + i + 2, 4);
        else if (in[i] == 54 && in[i + 1] == 4)
            memcpy(&server, in + i + 2, 4);
    }
    if ((type != DISCOVER && type != REQUEST) || (server && server != htonl(SERVER)))
        return 0;
    want = ntohl(want ? want : q.ciaddr);
    mine = address(q.chaddr, want);

    memset(out, 0, sizeof(*out));
    out->op = 2;
    out->htype = 1;
    out->hlen = 6;
    out->xid = q.xid;
    out->flags = q.flags;
    memcpy(out->chaddr, q.chaddr, 6);
    out->magic = q.magic;
    o = out->opt;
    *o++ = 53;
    *o++ = 1;
    *o++ = type == DISCOVER ? OFFER : want == mine ? ACK : NAK;
    o = option(o, 54, SERVER);
    out->dst = INADDR_BROADCAST;
    if (out->opt[2] != NAK) {
        // No router and no DNS: the phone keeps its own internet.
        out->yiaddr = htonl(mine);
        o = option(o, 51, LEASE);
        o = option(o, 1, 0xffffff00);
        if (type == REQUEST && q.ciaddr)
            out->dst = q.ciaddr; // a renewal
    }
    *o = 255;

    out->vihl = 0x45;
    out->len = htons(sizeof(*out));
    out->ttl = 64;
    out->proto = IPPROTO_UDP;
    out->src = htonl(SERVER);
    out->sport = htons(67);
    out->dport = htons(68);
    out->udplen = htons(sizeof(*out) - 20);
    out->ipsum = fold(sum(out, 20, 0));
    out->udpsum = fold(sum(&out->src, sizeof(*out) - 12, IPPROTO_UDP + sizeof(*out) - 20));
    return 1;
}

#ifndef AP_TEST
static int dhcp_socket(int ifindex)
{
    // UDP to port 67, not a later fragment: CarPlay's own packets never wake this up
    static struct sock_filter code[] = {
        BPF_STMT(BPF_LD | BPF_B | BPF_ABS, 9),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, IPPROTO_UDP, 0, 6),
        BPF_STMT(BPF_LD | BPF_H | BPF_ABS, 6),
        BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, 0x1fff, 4, 0),
        BPF_STMT(BPF_LDX | BPF_B | BPF_MSH, 0),
        BPF_STMT(BPF_LD | BPF_H | BPF_IND, 2),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 67, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, 0xffff),
        BPF_STMT(BPF_RET | BPF_K, 0),
    };
    struct sock_fprog filter = { sizeof(code) / sizeof(code[0]), code };
    struct sockaddr_ll at = { .sll_family = AF_PACKET, .sll_protocol = htons(ETH_P_IP), .sll_ifindex = ifindex };
    int fd = socket(AF_PACKET, SOCK_DGRAM | SOCK_CLOEXEC, 0); // no packets before the filter is on
    if (fd >= 0 && (setsockopt(fd, SOL_SOCKET, SO_ATTACH_FILTER, &filter, sizeof(filter)) ||
                    bind(fd, (struct sockaddr *)&at, sizeof(at)))) {
        close(fd);
        fd = -1;
    }
    return fd;
}

static int serve(int fd, int ifindex)
{
    uint8_t in[1500];
    struct packet out;
    struct sockaddr_ll to = { .sll_family = AF_PACKET, .sll_protocol = htons(ETH_P_IP),
                              .sll_ifindex = ifindex, .sll_halen = 6 };
    ssize_t n = recv(fd, in, sizeof(in), 0);
    if (n < 0) // the link goes down and up while hostapd starts
        return errno == EINTR || errno == EAGAIN || errno == ENETDOWN;
    if (!answer(in, n, &out))
        return 1;
    if (out.dst == INADDR_BROADCAST)
        memset(to.sll_addr, 255, 6);
    else
        memcpy(to.sll_addr, out.chaddr, 6);
    sendto(fd, &out, sizeof(out), 0, (struct sockaddr *)&to, sizeof(to));
    return 1;
}

static int run(char *hostapd, char *entropy, char *conf)
{
    sigset_t mask, old;
    int ifindex = if_nametoindex(IFACE), fd = ifindex ? dhcp_socket(ifindex) : -1, sig;
    pid_t child;

    sigemptyset(&mask);
    sigaddset(&mask, SIGTERM);
    sigaddset(&mask, SIGINT);
    sigaddset(&mask, SIGCHLD);
    sigprocmask(SIG_BLOCK, &mask, &old);
    sig = signalfd(-1, &mask, SFD_CLOEXEC);
    // The service may be killed without a chance to clean up.
    if (fd < 0 || sig < 0 || prctl(PR_SET_PDEATHSIG, SIGTERM) < 0) {
        perror("tether-ap");
        return 1;
    }
    child = fork();
    if (child == 0) {
        sigprocmask(SIG_SETMASK, &old, NULL);
        execl(hostapd, "hostapd", "-e", entropy, conf, (char *)NULL);
        perror("hostapd");
        _exit(127);
    }
    struct pollfd p[] = { { .fd = sig, .events = POLLIN }, { .fd = fd, .events = POLLIN } };
    while (child > 0) {
        if (poll(p, 2, -1) < 0 && errno != EINTR)
            break;
        if (p[0].revents || (p[1].revents && !serve(fd, ifindex)))
            break;
    }
    unlink(EXTERNAL_AP); // first: the phone must not be sent to a hotspot that ended
    if (child > 0)
        kill(child, SIGTERM);
    while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
    return 1;
}

// hostapd keeps the list of connected phones in one fixed file, which the car's hotspot uses too.
static int copy(const char *from, const char *to)
{
    static const char theirs[] = "/data/misc/wifi/all_sta.list", ours[] = "/data/misc/wifi/usb_sta.list";
    const size_t len = sizeof(ours) - 1;
    struct stat st;
    char *data = NULL, *at;
    int in = open(from, O_RDONLY), out = -1, ok = 0;

    if (in >= 0 && !fstat(in, &st) && (data = malloc(st.st_size + 1)) && read(in, data, st.st_size) == st.st_size) {
        for (at = data; (at = memmem(at, data + st.st_size - at, theirs, len)); at += len)
            memcpy(at, ours, len);
        unlink(to);
        out = open(to, O_WRONLY | O_CREAT | O_EXCL, 0700);
        ok = out >= 0 && write(out, data, st.st_size) == st.st_size && !close(out);
    }
    if (!ok)
        perror(to);
    return !ok;
}

int main(int argc, char **argv)
{
    if (argc == 5 && !strcmp(argv[1], "run"))
        return run(argv[2], argv[3], argv[4]);
    if (argc == 4 && !strcmp(argv[1], "copy"))
        return copy(argv[2], argv[3]);
    return 2;
}
#endif
