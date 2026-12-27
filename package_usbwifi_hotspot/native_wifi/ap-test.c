// Run under qemu-arm in the build container. No changes to host networking.
#define AP_TEST
#include "tether-ap.c"
#include <assert.h>

static struct packet out;
static size_t length;

static uint8_t *request(uint8_t type, uint8_t phone, uint32_t want, uint32_t server, uint32_t ciaddr)
{
    static struct packet in;
    uint8_t *o = in.opt;
    memset(&in, 0, sizeof(in));
    in.vihl = 0x45;
    in.proto = IPPROTO_UDP;
    in.dport = htons(67);
    in.op = in.htype = 1;
    in.hlen = 6;
    in.ciaddr = htonl(ciaddr);
    in.chaddr[0] = 2;
    in.chaddr[5] = phone;
    in.magic = htonl(0x63825363);
    *o++ = 53;
    *o++ = 1;
    *o++ = type;
    if (want)
        o = option(o, 50, want);
    if (server)
        o = option(o, 54, server);
    *o++ = 255;
    length = o - (uint8_t *)&in;
    return (uint8_t *)&in;
}

static uint8_t reply(uint8_t type, uint8_t phone, uint32_t want, uint32_t server, uint32_t ciaddr)
{
    uint8_t *in = request(type, phone, want, server, ciaddr);
    if (!answer(in, length, &out))
        return 0;
    assert(fold(sum(&out, 20, 0)) == 0);
    assert(fold(sum(&out.src, sizeof(out) - 12, IPPROTO_UDP + sizeof(out) - 20)) == 0);
    return out.opt[2];
}

int main(void)
{
    assert(sizeof(struct packet) == 328 && sizeof("/data/misc/wifi/all_sta.list") == sizeof("/data/misc/wifi/usb_sta.list"));
    // A phone joins
    assert(reply(DISCOVER, 1, 0, 0, 0) == OFFER && ntohl(out.yiaddr) == NET + 10 && out.dst == INADDR_BROADCAST);
    assert(reply(REQUEST, 1, NET + 10, SERVER, 0) == ACK && ntohl(out.yiaddr) == NET + 10);
    // renews, and comes back
    assert(reply(REQUEST, 1, 0, 0, NET + 10) == ACK && ntohl(out.dst) == NET + 10);
    assert(reply(DISCOVER, 1, 0, 0, 0) == OFFER && ntohl(out.yiaddr) == NET + 10);
    // A second one, also when it wants the first one's address
    assert(reply(DISCOVER, 2, NET + 10, 0, 0) == OFFER && ntohl(out.yiaddr) == NET + 11);
    assert(reply(REQUEST, 2, NET + 10, 0, 0) == NAK && !out.yiaddr && out.dst == INADDR_BROADCAST);
    // An address from before the head unit started, and one from another network
    assert(reply(REQUEST, 3, NET + 40, 0, 0) == ACK && ntohl(out.yiaddr) == NET + 40);
    assert(reply(REQUEST, 4, 0xC0A80010, 0, 0) == NAK);
    // For another server, and nothing to answer
    assert(!reply(REQUEST, 1, NET + 10, 0xC0A80001, 0));
    assert(!reply(DECLINE, 1, 0, 0, 0) && !reply(8, 1, 0, 0, 0) && !reply(0, 1, 0, 0, 0));
    // More phones than addresses
    for (int i = 5; i < 255; i++)
        assert(reply(DISCOVER, i, 0, 0, 0) == OFFER && ntohl(out.yiaddr) >= NET + 10 && ntohl(out.yiaddr) < NET + 60);
    // Every length of a cut-off packet, and options that run past the end
    uint8_t *in = request(DISCOVER, 1, NET + 10, 0, 0);
    size_t whole = length;
    for (size_t n = 0; n < whole; n++) {
        uint8_t *cut = malloc(n + !n);
        memcpy(cut, in, n);
        answer(cut, n, &out);
        if (n) {
            cut[0] = 0x4f;
            answer(cut, n, &out);
        }
        free(cut);
    }
    in[269] = 200;
    assert(!answer(in, whole, &out));
    puts("DHCP tests passed");
}
