/* FW-07 dual-stack peer-key regression test.
 *
 * The function under test is EXTRACTED VERBATIM from local_ctrl.c by
 * host-verify/run.sh. This is not a reimplementation: if the production
 * helper changes, this test compiles the changed code.
 *
 * Bug it guards: lwIP is built dual-stack, so an IPv4 LAN client may be
 * reported by getpeername() as ::ffff:a.b.c.d. The old helper only handled
 * AF_INET and returned 0 for AF_INET6; auth_backoff.c treats 0 as unknown and
 * never tracks it, so no rate limit ever armed. The bench on the real board
 * caught this even though the pure-C auth_backoff battery passed.
 */
#include <arpa/inet.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>

#include "peer_key_extracted.inc"

static int failures = 0;

static void check(const char *name, uint32_t got, uint32_t want) {
    if (got == want) {
        printf("ok   %s  (0x%08x)\n", name, got);
    } else {
        failures++;
        printf("FAIL %s  got 0x%08x want 0x%08x\n", name, got, want);
    }
}

int main(void) {
    struct sockaddr_storage s;

    /* 1. Plain AF_INET keeps the network-order key unchanged. */
    memset(&s, 0, sizeof(s));
    s.ss_family = AF_INET;
    ((struct sockaddr_in *)&s)->sin_addr.s_addr = 0x12345678u;
    check("AF_INET key preserved", sockaddr_key(&s), 0x12345678u);

    /* 2. ::ffff:192.168.1.8 must equal AF_INET 192.168.1.8. */
    memset(&s, 0, sizeof(s));
    s.ss_family = AF_INET6;
    {
        uint8_t *a = (uint8_t *)&((struct sockaddr_in6 *)&s)->sin6_addr;
        a[10] = 0xff;
        a[11] = 0xff;
        a[12] = 192;
        a[13] = 168;
        a[14] = 1;
        a[15] = 8;
    }
    check("IPv4-mapped IPv6 decoded", sockaddr_key(&s), 0x0801a8c0u);

    memset(&s, 0, sizeof(s));
    s.ss_family = AF_INET;
    ((struct sockaddr_in *)&s)->sin_addr.s_addr = 0x0801a8c0u;
    check("mapped and AF_INET agree", sockaddr_key(&s), 0x0801a8c0u);

    /* 3. A genuine global IPv6 address stays in the untracked bucket. */
    memset(&s, 0, sizeof(s));
    s.ss_family = AF_INET6;
    inet_pton(AF_INET6, "2001:db8::1",
              &((struct sockaddr_in6 *)&s)->sin6_addr);
    check("global IPv6 untracked", sockaddr_key(&s), 0u);

    if (failures != 0) {
        printf("PEER-KEY TEST: %d failure(s)\n", failures);
        return 1;
    }
    printf("PEER-KEY TEST: all 4 checks passed\n");
    return 0;
}
