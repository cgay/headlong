/* Waiting for SIGINT and SIGTERM. Open Dylan has no interface for signals. */

#include <signal.h>
#include <stddef.h>

static void get_signals (sigset_t *signals) {
  sigemptyset(signals);
  sigaddset(signals, SIGINT);
  sigaddset(signals, SIGTERM);
}

/* Block the signals in this thread and those that it starts later, so that they are kept for
   headlong_wait_for_signal. */
void headlong_block_signals (void) {
  sigset_t signals;
  get_signals(&signals);
  pthread_sigmask(SIG_BLOCK, &signals, NULL);
}

/* Wait for one of the signals, and return its number. After that another one has its usual effect,
   which is to end the process at once. */
int headlong_wait_for_signal (void) {
  sigset_t signals;
  int number = 0;
  get_signals(&signals);
  while (sigwait(&signals, &number) != 0) {
    /* It was interrupted. */
  }
  pthread_sigmask(SIG_UNBLOCK, &signals, NULL);
  return number;
}
