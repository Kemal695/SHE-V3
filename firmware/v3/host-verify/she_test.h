/* =============================================================================
 * SHE V3 firmware — tests/host/she_test.h
 * =============================================================================
 * Tiny host-assert harness for the firmware's pure-C modules. The same source
 * files compile into the ESP-IDF image; the host battery is the layer that
 * cannot lie about the data (§9.1).
 *
 * Usage:
 *   SHE_TEST_ASSERT(cond)          — fail with file:line
 *   SHE_TEST_ASSERT_STR_EQ(a, b)
 *   SHE_TEST_ASSERT_INT_EQ(a, b)
 *   return she_test_report();      — at the end of main()
 * ==========================================================================*/

#ifndef SHE_TEST_H
#define SHE_TEST_H

#include <stdio.h>
#include <string.h>

static int she_test_failures;
static int she_test_checks;

#define SHE_TEST_ASSERT(cond)                                                   \
    do {                                                                        \
        she_test_checks++;                                                      \
        if (!(cond)) {                                                          \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);              \
            she_test_failures++;                                                \
        }                                                                       \
    } while (0)

#define SHE_TEST_ASSERT_INT_EQ(a, b)                                            \
    do {                                                                        \
        long _a = (long)(a), _b = (long)(b);                                    \
        she_test_checks++;                                                      \
        if (_a != _b) {                                                         \
            printf("FAIL %s:%d: %s == %s (%ld != %ld)\n",                       \
                   __FILE__, __LINE__, #a, #b, _a, _b);                         \
            she_test_failures++;                                                \
        }                                                                       \
    } while (0)

#define SHE_TEST_ASSERT_STR_EQ(a, b)                                            \
    do {                                                                        \
        she_test_checks++;                                                      \
        if (strcmp((a), (b)) != 0) {                                            \
            printf("FAIL %s:%d: \"%s\" != \"%s\"\n",                            \
                   __FILE__, __LINE__, (a), (b));                               \
            she_test_failures++;                                                \
        }                                                                       \
    } while (0)

static inline int she_test_report(void)
{
    printf("%s: %d checks, %d failure(s)\n",
           she_test_failures ? "FAILED" : "PASSED",
           she_test_checks, she_test_failures);
    return she_test_failures ? 1 : 0;
}

#endif /* SHE_TEST_H */
