/* A small HTTP load generator, for run.py.

   Usage: load PORT PATH CONNECTIONS KEEP-ALIVE POST-BYTES WARMUP-SECONDS SECONDS

   Keeps CONNECTIONS connections to 127.0.0.1 busy from one thread. Each sends a request, waits
   for the whole response, and starts again, on a new connection if KEEP-ALIVE is 0. Prints one
   line: requests, errors, elapsed seconds, and the 50th and 99th percentile latency in
   microseconds. Latency includes connecting, if there's a new connection for each request.

   Responses must have a Content-Length. */

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define BUCKETS 1000000         /* One microsecond each; the last is for everything longer. */

struct connection {
  int fd;
  long start;                   /* When the current request started, in microseconds */
  size_t sent;
  char head[2048];
  size_t head_size;
  long body_left;               /* -1 until the head has been received */
};

static struct sockaddr_in address;
static char *request;
static size_t request_size;
static unsigned histogram[BUCKETS];
static long requests, errors;
static int measuring;

static long now (void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1000000L + ts.tv_nsec / 1000;
}

static void begin_request (struct connection *c) {
  c->start = now();
  c->sent = 0;
  c->head_size = 0;
  c->body_left = -1;
}

static void open_connection (struct connection *c) {
  int one = 1;
  begin_request(c);
  c->fd = socket(AF_INET, SOCK_STREAM, 0);
  if (c->fd < 0) {
    perror("socket");
    exit(1);
  }
  fcntl(c->fd, F_SETFL, fcntl(c->fd, F_GETFL) | O_NONBLOCK);
  setsockopt(c->fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
  if (connect(c->fd, (struct sockaddr *)&address, sizeof address) < 0
      && errno != EINPROGRESS) {
    perror("connect");
    exit(1);
  }
}

static void fail (struct connection *c) {
  if (measuring)
    errors++;
  close(c->fd);
  open_connection(c);
}

static void finish_request (struct connection *c, int keep_alive) {
  if (measuring) {
    long elapsed = now() - c->start;
    histogram[elapsed < BUCKETS ? elapsed : BUCKETS - 1]++;
    requests++;
  }
  if (keep_alive)
    begin_request(c);
  else {
    close(c->fd);
    open_connection(c);
  }
}

/* Returns the number of bytes of body in the head buffer, or -1 if the head isn't complete, or
   -2 if it's not a good response. */
static long parse_head (struct connection *c) {
  char *end, *field;
  c->head[c->head_size] = 0;
  end = strstr(c->head, "\r\n\r\n");
  if (!end)
    return c->head_size == sizeof c->head - 1 ? -2 : -1;
  field = strcasestr(c->head, "\r\nContent-Length:");
  if (strncmp(c->head, "HTTP/1.1 200", 12) != 0 || !field || field > end)
    return -2;
  c->body_left = atol(field + 17);
  return c->head_size - (end + 4 - c->head);
}

static void handle (struct connection *c, short events, int keep_alive) {
  static char discard[256 * 1024];
  if (c->sent < request_size) {
    ssize_t n = send(c->fd, request + c->sent, request_size - c->sent, MSG_NOSIGNAL);
    if (n >= 0)
      c->sent += n;
    else if (errno != EAGAIN)
      fail(c);
    return;
  }
  if (!(events & (POLLIN | POLLERR | POLLHUP)))
    return;
  for (;;) {
    ssize_t n;
    if (c->body_left < 0) {
      long extra;
      n = recv(c->fd, c->head + c->head_size, sizeof c->head - 1 - c->head_size, 0);
      if (n > 0) {
        c->head_size += n;
        extra = parse_head(c);
        if (extra == -1)
          continue;
        if (extra == -2 || extra > c->body_left) {
          fail(c);
          return;
        }
        c->body_left -= extra;
      }
    } else {
      n = recv(c->fd, discard, sizeof discard, 0);
      if (n > c->body_left) {
        fail(c);
        return;
      }
      if (n > 0)
        c->body_left -= n;
    }
    if (n == 0 || (n < 0 && errno != EAGAIN)) {
      fail(c);
      return;
    }
    if (n < 0)
      return;
    if (c->body_left == 0) {
      finish_request(c, keep_alive);
      return;
    }
  }
}

static long percentile (double fraction) {
  long wanted = (long)(requests * fraction), seen = 0;
  for (long i = 0; i < BUCKETS; i++) {
    seen += histogram[i];
    if (seen > wanted)
      return i;
  }
  return 0;
}

int main (int argc, char **argv) {
  if (argc != 8) {
    fprintf(stderr, "usage: load PORT PATH CONNECTIONS KEEP-ALIVE POST-BYTES WARMUP SECONDS\n");
    return 2;
  }
  int count = atoi(argv[3]), keep_alive = atoi(argv[4]);
  long post = atol(argv[5]);
  long begin, end;
  struct connection *connections = calloc(count, sizeof *connections);
  struct pollfd *fds = calloc(count, sizeof *fds);

  address.sin_family = AF_INET;
  address.sin_port = htons(atoi(argv[1]));
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

  /* About the size of the head that a program such as curl sends, or a little larger. */
  request = malloc(1024 + post);
  request_size = sprintf(request,
                         "%s %s HTTP/1.1\r\nHost: localhost\r\nUser-Agent: load\r\n"
                         "Accept: text/html,application/json;q=0.9,*/*;q=0.8\r\n",
                         post ? "POST" : "GET", argv[2]);
  if (!keep_alive)
    request_size += sprintf(request + request_size, "Connection: close\r\n");
  if (post)
    request_size += sprintf(request + request_size, "Content-Length: %ld\r\n", post);
  request_size += sprintf(request + request_size, "\r\n");
  memset(request + request_size, 'x', post);
  request_size += post;

  for (int i = 0; i < count; i++)
    open_connection(&connections[i]);
  begin = now() + (long)(atof(argv[6]) * 1e6);
  end = begin + (long)(atof(argv[7]) * 1e6);
  for (;;) {
    long t = now();
    if (t >= end) {
      printf("%ld %ld %.3f %ld %ld\n", requests, errors, (t - begin) / 1e6,
             percentile(0.5), percentile(0.99));
      return 0;
    }
    if (t >= begin)
      measuring = 1;
    for (int i = 0; i < count; i++) {
      fds[i].fd = connections[i].fd;
      fds[i].events = connections[i].sent < request_size ? POLLOUT : POLLIN;
      fds[i].revents = 0;
    }
    if (poll(fds, count, 100) < 0 && errno != EINTR) {
      perror("poll");
      return 1;
    }
    for (int i = 0; i < count; i++)
      if (fds[i].revents)
        handle(&connections[i], fds[i].revents, keep_alive);
  }
}
