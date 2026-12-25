#include <time.h>

/* Milliseconds from an arbitrary fixed point, unaffected by changes to the system clock. */
long http_server_monotonic_milliseconds (void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}
