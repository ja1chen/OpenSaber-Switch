#include "mbedtls/config.h"
/* Switch uses the explicitly initialized csrng service, not OS file entropy,
 * timing/HAVEGE, sockets, TLS or certificate fetching. */
#ifdef __SWITCH__
#undef MBEDTLS_HAVEGE_C
#undef MBEDTLS_TIMING_C
#endif
