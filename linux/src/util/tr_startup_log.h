#ifndef TR_STARTUP_LOG_H
#define TR_STARTUP_LOG_H

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

/* Direct share URLs contain bearer credentials. Startup diagnostics must
 * never print them, including when a caller supplies a custom token. */
static inline void tr_print_startup(FILE *stream, const char *version,
                                    bool direct, uint16_t port,
                                    const char *viewer_url) {
    fprintf(stream, "TailRemote %s running\n", version);
    fprintf(stream, "  Local HTTP: http://%s:%u\n",
            direct ? "0.0.0.0" : "127.0.0.1", (unsigned)port);
    if (direct) {
        fprintf(stream, "  Direct authentication enabled; use the explicit direct token command when needed.\n");
    } else {
        fprintf(stream, "  Viewer URL: %s\n", viewer_url);
    }
    fprintf(stream, "Press Ctrl+C to stop.\n");
}

#endif
