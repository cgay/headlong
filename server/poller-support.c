/* System calls that the sockets library doesn't have: epoll and kqueue, and attempts to receive or
   send that don't wait. */

/* Open Dylan's compiler flags ask for POSIX only, and then macOS hides MSG_DONTWAIT. */
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#ifdef __linux__
#include <sys/epoll.h>
#else
#include <sys/event.h>
#include <sys/time.h>
#endif

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0          /* Open Dylan ignores SIGPIPE anyway. */
#endif

#define MAXIMUM_EVENTS 256

static int set_flags (int fd) {
  return fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 && fcntl(fd, F_SETFL, O_NONBLOCK) == 0;
}

/* Report `fd` once, when there is input or the peer has closed the connection. It may have been
   added before, if it has been reported since. Returns -1 if there is an error. */
int headlong_poller_add (int poller, int fd) {
#ifdef __linux__
  struct epoll_event event = { .events = EPOLLIN | EPOLLRDHUP | EPOLLONESHOT, .data.fd = fd };
  if (epoll_ctl(poller, EPOLL_CTL_MOD, fd, &event) == 0) {
    return 0;
  }
  return errno == ENOENT ? epoll_ctl(poller, EPOLL_CTL_ADD, fd, &event) : -1;
#else
  struct kevent event;
  EV_SET(&event, fd, EVFILT_READ, EV_ADD | EV_ONESHOT, 0, 0, NULL);
  return kevent(poller, &event, 1, NULL, 0, NULL);
#endif
}

/* Make a poller, and a pipe that wakes it. fds[0] is the poller, fds[1] the end of the pipe to
   read and fds[2] the end to write. Returns -1 if there is an error. */
int headlong_poller_create (int *fds) {
  fds[0] = fds[1] = fds[2] = -1;
#ifdef __linux__
  fds[0] = epoll_create1(EPOLL_CLOEXEC);
#else
  fds[0] = kqueue();
#endif
  if (fds[0] >= 0 && pipe(fds + 1) == 0) {
    if (set_flags(fds[1]) && set_flags(fds[2]) && headlong_poller_add(fds[0], fds[1]) == 0) {
      return 0;
    }
    close(fds[1]);
    close(fds[2]);
  }
  if (fds[0] >= 0) {
    close(fds[0]);
  }
  return -1;
}

void headlong_poller_close (int *fds) {
  close(fds[0]);
  close(fds[1]);
  close(fds[2]);
}

void headlong_poller_wake (int *fds) {
  /* If the pipe is full the poller is going to wake up anyway. */
  ssize_t ignored = write(fds[2], "", 1);
  (void) ignored;
}

/* Wait until there is something to report, headlong_poller_wake is called, or the timeout, in
   milliseconds, expires. It may be -1 to wait forever. Stores up to `count` descriptors in `ready`,
   and returns how many. Returns -1 if there is an error. */
int headlong_poller_wait (int *fds, int *ready, int count, int timeout) {
  int n, i, ready_count = 0;
  if (count > MAXIMUM_EVENTS) {
    count = MAXIMUM_EVENTS;
  }
#ifdef __linux__
  struct epoll_event events[MAXIMUM_EVENTS];
  n = epoll_wait(fds[0], events, count, timeout);
#else
  struct kevent events[MAXIMUM_EVENTS];
  struct timespec time = { timeout / 1000, (timeout % 1000) * 1000000L };
  n = kevent(fds[0], NULL, 0, events, count, timeout < 0 ? NULL : &time);
#endif
  if (n < 0) {
    return errno == EINTR ? 0 : -1;
  }
  for (i = 0; i < n; i++) {
#ifdef __linux__
    int fd = events[i].data.fd;
#else
    int fd = (int) events[i].ident;
#endif
    if (fd == fds[1]) {
      char bytes[64];
      while (read(fd, bytes, sizeof bytes) > 0) {
      }
      if (headlong_poller_add(fds[0], fd) != 0) {
        return -1;
      }
    } else {
      ready[ready_count++] = fd;
    }
  }
  return ready_count;
}

/* These return -1 if the call would have to wait, and also if there is an error. The caller then
   uses the sockets library, which either waits or finds the same error again. */

int headlong_try_receive (int fd, char *data, int start, int count) {
  return (int) recv(fd, data + start, (size_t) count, MSG_DONTWAIT);
}

int headlong_try_send (int fd, const char *data, int start, int count) {
  return (int) send(fd, data + start, (size_t) count, MSG_DONTWAIT | MSG_NOSIGNAL);
}
