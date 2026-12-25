# HTTP client and server for Dylan: complete plan

This expands `plan.md`, which remains the statement of intent. Everything `plan.md` asks for
is kept. Choices it leaves open are given a default here, marked **[default]** and collected
in section 2 so they are easy to overrule. D1 and D7 have been decided.

Written 2026-12-23 from a reading of `cgay/sockets`, `dylan-lang/http` (57df28b) and
`dylan-lang/opendylan` (c19cb9c). Revised 2026-12-24 to use the `dev` branch of `cgay/sockets`,
which was also built and tested (section 3), and the `time` library.

## 1. Goal and priorities

Three libraries and one application, written in Dylan:

| Piece         | Directory | Purpose                                                   |
|---------------|-----------|-----------------------------------------------------------|
| `http-shared` | `shared/` | Message parsing, headers, bodies, dates, errors           |
| `http-server` | `server/` | Listeners, connections, routing, responses, static files  |
| `http-client` | `client/` | Connections, pooling, requests, streaming responses       |
| `toml`        | `toml/`   | TOML parser; no dependency on HTTP, to be split out later |
| server app    | `app/`    | Command line program configured by a TOML file            |

Priorities, in order:

1. Throughput, in requests handled per second.
2. Simplicity of the API.

When these conflict, the fast path stays internal and the simple API is a layer over it. A
public API gets more complicated only when a benchmark shows that the simple form costs
something significant.

### Not in the first release

HTTP/3 (it needs QUIC over UDP), a caching proxy, WebSockets, server-side sessions, Windows
support, and XML configuration.

### Not part of this project

Dylan Server Pages. It will be a separate project, in a modified form.

## 2. Decisions to confirm

| #  | Question             | Default                                                         |
|----|----------------------|-----------------------------------------------------------------|
| D1 | HTTP versions        | **Decided:** HTTP/1.1 first, then HTTP/2. HTTP/3 deferred.      |
| D2 | Platforms            | Linux (aarch64, x86_64) and macOS. FreeBSD best effort.         |
| D3 | Concurrency          | Blocking handlers on a worker pool; idle connections in a poller |
| D4 | Request and response | Passed to handlers explicitly, not through thread variables     |
| D5 | TLS                  | In the sockets repository, using OpenSSL. As its own library **(proposal, section 3.5)**. |
| D6 | Old API              | Ideas reused, no source compatibility                           |
| D7 | Server app name      | **Decided, for now:** `headlong` (section 11)                   |
| D8 | Package              | One Dylan package holding all the libraries, until `toml` splits |

Why these defaults:

- **D1.** HTTP/2 shares only its semantics with HTTP/1.1, not its parsing or connection
  handling. The shared library is designed so HTTP/2 can be added, but it is not built first.
- **D4.** The old library binds `*request*` and `*response*` per thread. Explicit arguments
  avoid that lookup, are easier to test, and are needed once HTTP/2 puts several requests
  on one connection.
- **D6.** The old and new projects both define libraries named `http-client` and
  `http-server`, so they cannot be used in the same workspace. Comparative benchmarks
  need two workspaces.

## 3. The sockets library

The baseline is the `dev` branch of `cgay/sockets` (commit 8f9bfad, 2026-12-22), assumed to
be merged soon. It is ready to build on: HTTP work does not have to wait for it. The problems
I listed earlier came from the older `main` branch, and `dev` fixes all of them.

I built `dev` with Open Dylan 2026.2 on x86_64 Linux and ran its test suite: 116 tests, of
which 1 was skipped and 7 did not pass. All 7 need IPv6 or Internet name lookup, which that
machine did not have. Its GitHub workflow covers Linux, macOS and FreeBSD, but on Linux only
x86_64, so run the suite once on aarch64 Linux.

### 3.1 What it already provides

- Deadlines that cover a whole `accept`, `receive-bytes`, `receive-line` or `send-bytes` call.
- Non-blocking descriptors with waiting built in, `wait-for-socket`, and `shutdown`.
- Error classes for reset, refused, timeout and address in use, with the `errno` value.
- Connecting to a host that has several addresses.
- `<socket-stream>`, a Dylan stream over a client socket.
- IPv4, IPv6 and Unix domain sockets.

### 3.2 Additions, in the order they are needed

None is needed for the minimal server. Waking `accept` and the poller are needed for function. The
others should be justified by a benchmark.

| Addition                         | Why                                                      |
|----------------------------------|----------------------------------------------------------|
| A way to wake a blocked `accept` | Graceful stop. Closing a descriptor in one thread does not reliably wake another thread that is waiting on it. Until then, use `accept` with a short timeout. |
| Skip `poll` when it isn't needed | See 3.3.                                                 |
| An input buffer argument for `accept` | It allocates and zero-fills a new 4 KB buffer for every connection, so buffers cannot be reused. |
| Pause if `send` fails after `poll` says it's ready | Happens when Linux is short of socket memory, and is now a busy loop. See `benchmarks/results/2026-12-24-baseline.md`. |
| `epoll` and `kqueue`             | The poller for idle connections. `wait-for-socket` takes one socket; `c-poll` can take many, but its cost grows with their number. |
| `accept4`                        | Saves two `fcntl` calls per connection. Not on macOS.    |
| Peer address formatted on demand | `accept` builds the address string every time, even if nothing logs it. |
| `$so-reuseport`                  | Several acceptors sharing a port.                        |
| `writev` or `sendmsg`            | Headers and a large body in one call without copying.    |
| `sendfile`                       | Static files, later.                                     |

### 3.3 Cost of timeouts

An HTTP server needs a timeout on every read and write. When one is set, `call-when-ready`
calls `poll` before every system call, even though the sockets are already non-blocking. I
measured round trips of 100 bytes over loopback, 100,000 per run, counting both ends together:

|                               | No timeout | With timeout |
|-------------------------------|------------|--------------|
| `poll` calls per message      | 1          | 2            |
| CPU time, 3 runs              | 6.0-6.6 s  | 6.8-7.2 s    |
| Bytes allocated per round trip | 287       | 368          |

When data is already waiting, as on a busy server, a request should take one `recv` and one
`send`. With a timeout it takes two extra `poll` calls. Trying the system call first, and
polling only if it would block, removes them. `call-when-ready` polls first to protect
blocking descriptors, but the descriptors of `<socket>` objects never block. Without a
timeout, a call that has to wait also makes one avoidable `fcntl` call.

### 3.4 Points that affect the HTTP design

- `<socket-stream>` copies data from the socket's buffer into its own. The HTTP body streams
  should read from the socket's buffer directly.
- The input buffer grows to at most 64 KB and then signals a general `<socket-error>`. The
  HTTP head limit must be checked before that, so that the client gets a 431.
- `accept` does not pass on the server socket's timeout, and does not set `$tcp-nodelay`. The
  HTTP server must do both.
- The package is not in the Dylan package catalog, so for now it must be checked out in the
  workspace next to this project.

### 3.5 TLS

TLS belongs with sockets, not with HTTP: other protocols can use it, and the hard parts are about
descriptors, waiting and deadlines. A new wrapper is needed because Open Dylan's `ssl-network` is
built on its own `network` library and exports no certificate verification or ALPN functions.

HTTPS depends on this work, but plain HTTP does not.

| Sockets side                                      | HTTP side                                  |
|---------------------------------------------------|--------------------------------------------|
| Handshake, send, receive, close, deadlines        | When to use TLS (`https`, listener settings) |
| Certificate and host name verification            | Leaving verification on by default for `https` |
| Loading certificates and keys                     | Which files to load, from the configuration |
| ALPN and server name (SNI) support                | Which protocols to offer, and choosing HTTP/1.1 or HTTP/2 |

A TLS socket is a kind of `<client-socket>`, so HTTP code uses the same send and receive functions
for both and needs no transport layer of its own.

**Proposal, not yet confirmed:** make it a separate library in the sockets repository, for example
`tls-sockets`, so that programs that use only plain sockets do not link OpenSSL. This requires:

- Making `<client-socket>` an open class. The send, receive, wait and shutdown generics are
  already open. Opening the class may cost some compiler optimization, so measure it.
- Starting TLS on a connection that is already accepted or connected, not inside `accept`. The
  handshake then runs in a worker, and a slow client cannot hold up the acceptor.
- A `wait-for-socket` method that knows about data OpenSSL has already decrypted. The
  descriptor does not look ready then, so the server must check for such data before it
  hands an idle connection to the poller.

**Done when**, for the additions in 3.2: a server can be stopped cleanly, and a request on a busy connection with
timeouts set takes one `recv` and one `send`.

## 4. Specifications

| Document                    | Subject                      | When                              |
|-----------------------------|------------------------------|-----------------------------------|
| RFC 9110                    | HTTP semantics               | First release                     |
| RFC 9112                    | HTTP/1.1                     | First release                     |
| RFC 3986                    | URIs                         | First release                     |
| RFC 6585                    | Status codes 428, 429, 431, 511 | First release                  |
| RFC 6265                    | Cookies                      | First release                     |
| RFC 7578                    | Multipart form data          | First release                     |
| RFC 10008                   | `QUERY` method (June 2026)   | First release; small              |
| RFC 9111                    | Caching                      | Validators and `Cache-Control` only |
| RFC 9651                    | Structured field values      | When a field needs it             |
| RFC 9113, RFC 7541          | HTTP/2, HPACK                | Second release                    |
| RFC 9114, RFC 9000, RFC 9204 | HTTP/3, QUIC, QPACK         | Deferred                          |

The replacement for RFC 6265 (`draft-ietf-httpbis-rfc6265bis`) was in final review at the RFC
Editor on the date above. Follow the draft where it differs, and cite the RFC once published.

Keep `doc/conformance.rst`: a table of each MUST that applies, the test that covers it, and
any deliberate exception. The rules most often missed:

- HTTP/1.1 connections persist unless a side sends `Connection: close`. (The old server
  persists only when the client sends `keep-alive`.)
- A missing, repeated or invalid `Host` is a 400.
- `Transfer-Encoding` together with `Content-Length`, or conflicting `Content-Length` values,
  is rejected and the connection closed, to prevent request smuggling.
- Whitespace between a field name and its colon is a 400.
- 405 responses carry `Allow`. HEAD responses have no body but keep their fields.
- `Expect: 100-continue` is answered only when the handler starts to read the body.
- Header values given by applications are rejected if they contain CR, LF or NUL.

## 5. Shared library

### Files

| File                | Contents                                                          |
|---------------------|-------------------------------------------------------------------|
| `library.dylan`     | Library and modules: `http-shared`, `http-shared-internals`       |
| `parser.dylan`      | Request line, status line, field lines                            |
| `headers.dylan`     | Header storage and lookup                                         |
| `header-values.dylan` | Media types, quality lists, dates, ranges, ETags                |
| `body.dylan`        | Fixed length, chunked, and until-close body reading and writing   |
| `cookies.dylan`, `forms.dylan` | Cookies; urlencoded and multipart forms                |
| `status.dylan`, `methods.dylan` | Status codes and methods                              |
| `errors.dylan`      | Condition classes                                                 |

### Design

- **The parser does no I/O.** It takes a byte vector and a range, and returns a parsed head,
  "need more bytes", or an error. It can then be tested without sockets, and used by both
  sides.
- **Do not build the parser on `receive-line`.** Each line would move `buffer-bpos`, and
  the next refill may slide or replace the buffer, which invalidates earlier positions.
  Read until the whole head is present, then parse and consume it at once.
- **Header fields are stored as positions** in the connection's buffer, in a flat reusable
  vector. Strings are created only when asked for. Common names map to small integers,
  found without allocating.
- **Body data never overwrites the head** while the request is live. Large bodies use a
  second buffer.
- **Bodies are lazy streams.** Nothing is read until the application asks. Unread data is
  drained up to a limit, after which the connection is closed.
- **Limits are explicit and configurable:** request target, field size, field count, total
  head size, body size, chunk extension size.

### Dates and times

Use the `time` library (<https://github.com/cgay/time>, version 0.2 in the package catalog) for
all dates and times, not the `date` module in Open Dylan's `system` library.

- **Writing HTTP dates** needs only a format string, made once as a constant:
  `"{day}, {dd} {mon} {yyyy} {HH}:{MM}:{SS} GMT"`. I checked that it writes and reads the
  example date in RFC 9110 correctly.
- **Reading HTTP dates** also requires two obsolete forms (RFC 9110, section 5.6.7), one with a
  two-digit year and one with a space-padded day. Those need a small parser of our own that
  calls `compose-time`.
- **File modification times** come from `file-property` as a `<date>`. Convert them to `<time>`
  in one function in the static file code; nothing else should see a `<date>`.
- **The `logging` library** uses `date` internally. That does not affect our code, but the
  access log formats its own timestamps with `time`.
- **Elapsed time and deadlines** need a monotonic clock, for deadlines that cover several calls,
  such as reading a whole request. **Decided:** it will be added to `time`. Until then the server
  has a small private one, in `server/clock.dylan`.
- **TOML dates and times** with an offset become `<time>`. TOML also has local dates and times
  with no offset, which `time` has no classes for; the `toml` library defines small ones.

## 6. Server library

### Concurrency (D3)

1. One or more acceptor threads. With `SO_REUSEPORT`, several can share a port.
2. A fixed pool of worker threads. A worker takes a ready connection, reads a request, calls
   the handler with ordinary blocking calls, and writes the response.
3. After a response, the worker tries one non-blocking read. If another request is waiting
   it continues, which also handles pipelining.
4. Otherwise the connection moves to the poller (`epoll` or `kqueue`) and the worker is free.

Handlers stay simple, and idle keep-alive connections do not hold threads. The old server's
fixed pool of 10 does hold them: ten idle connections block all others.

Build steps 1 and 2 first with one worker per connection, behind an internal interface.
Add the poller once there is a benchmark to judge it by.

Long-lived responses, such as server-sent events, occupy a worker. They need their own pool or
a non-blocking send path; decide which when that feature is added.

### Lifecycle

- `start-server` returns only when all listeners are bound, and signals an error if one fails.
- `stop-server` stops accepting, lets active requests finish until a deadline, then closes.
- Deadlines: whole request head, body progress, idle keep-alive, response write.
- Limits on total connections and queued work. When descriptors run out, the acceptor pauses
  and does not spin.
- A handler error produces a 500 if no bytes were sent; otherwise the connection is closed.
- No lock shared by all workers is taken per request.

### API sketch

```dylan
define class <greeting> (<resource>) end;

define method respond-to-get
    (resource :: <greeting>, request :: <request>, response :: <response>,
     #key name :: <string>)
  response-header(response, "Content-Type") := "text/plain";
  format(response, "Hello, %s!\n", name);
end method;

let server = make(<http-server>, listeners: #("127.0.0.1:8080"));
add-route(server, "/hello/{name}", make(<greeting>));
start-server(server);
```

- Plain functions can also be routed: `add-route(server, "/ping", ping)`.
- Kept from the old library: resources with one method per HTTP method, path variables
  (`{v}`, `{v?}`, `{v*}`, `{v+}`), named routes for URL generation, and virtual hosts.
- Changed: a path that matches a route with a different method gives 405, and HEAD is
  answered using the GET handler.
- `<response>` is a stream. Small responses are buffered and sent with `Content-Length`;
  larger ones switch to chunked. Headers and first body bytes go out in one system call.
- `send-response(response, bytes)` is the direct path for a complete body.

### Routing

Routes are compiled at startup into a tree keyed by path segment, and matched against the raw
bytes. Literal segments win over variables. Conflicting routes are an error at startup.
Percent-decoding happens after splitting on `/`.

### Static files

Content type by extension, `Last-Modified`, `ETag`, conditional requests, single byte ranges,
index files, and optional directory listings. Decoded paths are checked against the root after
symbolic links are resolved. `..`, NUL and hidden files are refused by default.

### Logging

An access log in Common or Combined format, written by its own thread from a queue. It can be
turned off. The `Date` value is formatted once per second, not per response.

## 7. Client library

### API sketch

```dylan
// Simple: read the whole body.
let response = http-get("https://example.com/");
response.client-response-status;            // 200
response.client-response-text;

// Streaming: the response body is a Dylan stream.
with-http-response (response = "https://example.com/big")
  let line = read-line(response);
  ...
end;

// Lower level: no stream; look directly at the buffer.
with-http-response (response = "https://example.com/big")
  iterate loop ()
    let (data, bpos, epos) = read-body-bytes(response);
    if (bpos < epos)
      consume(data, bpos, epos);
      loop()
    end
  end
end;
```

`read-body-bytes` matches the style of `receive-line-bounds` in the sockets library. The range
is valid only until the next read, and an empty range means the end of the body.

### Behavior

- `<http-client>` owns a connection pool keyed by scheme, host and port, with limits and idle
  expiry. `http-get` and similar functions use a default client.
- Request bodies may be strings, byte vectors, streams or form tables.
- Separate connect, read and total timeouts.
- Redirects follow RFC 9110: 303 changes to GET, 307 and 308 keep the method, and
  `Authorization` is dropped when the origin changes. The number is limited.
- Statuses of 400 and above are returned as responses **[default]**; `check-status:` makes
  them signal. The old client always signals, which hides the response body.
- A request is retried automatically only if it is idempotent and a reused connection closed
  before any response byte arrived.
- The client passes the host and connect timeout to the sockets library, and does not depend on
  how the host's addresses are tried.
- Later: cookie jar, proxies, content decoding.

## 8. TOML and the server application

### TOML

- Target TOML 1.1.0 (18 December 2025). Reader first; a writer is optional.
- API: `parse-toml(string-or-stream)` returns a `<string-table>`. Errors carry line and
  column.
- TOML integers are 64-bit, but Dylan's `<integer>` is slightly narrower on 64-bit
  platforms. Signal an error for values that do not fit; never truncate.
- Validate input as UTF-8 and keep strings as UTF-8 bytes in `<byte-string>`.
- Our own tests are in the `toml-test-suite` library, like those of the other libraries.
- Also run the TOML project's external conformance tests
  (<https://github.com/toml-lang/toml-test>). They need a small decoder program from us that
  prints tagged JSON.

### Application

`headlong --config server.toml`, plus `--check` to validate the file, `--listen` and
`--root` to serve a directory without a file, and `--version`.

```toml
[server]
workers = 32
log-level = "info"
access-log = "logs/access.log"

[limits]
max-connections = 10000
request-head-bytes = 65536
request-body-bytes = 10485760
idle-timeout-seconds = 60

[[listener]]
address = "0.0.0.0"
port = 8080

[[host]]
names = ["example.com", "www.example.com"]

  [[host.directory]]
  url = "/"
  path = "/var/www/example"
  index = ["index.html"]
  listing = false
```

Unknown keys are errors, reported with their line number. SIGTERM and SIGINT stop the server
gracefully. Reloading on SIGHUP is a later feature.

## 9. Conventions

From `plan.md`:

- Slots have short names prefixed with `%`. An exported accessor drops the `%` and adds the
  class name: `%socket` in `<http-server>` is exported as `http-server-socket`.
- Every exported name is documented with Sphinx, except names exported only for tests, which
  are marked with a comment.
- Tests for `x.dylan` are in `x-tests.dylan` in the same directory.

Additions needed to apply them:

- **Class names.** The rule makes accessor names as long as the class name, so frequently used
  classes get short ones: `<request>` and `<response>` in the server (`request-method`), and
  `<client-response>` in the client. A program can then use both libraries without renaming.
- **Subclasses.** The prefix is the class that defines the slot, not the subclass.
- **Internals.** Test-only names go in a separate module, such as `http-server-internals`, so
  the public module stays clean.
- **Test libraries.** Each library's tests are in a library named after it with `-test-suite`
  added: `http-shared-test-suite`, `http-server-test-suite`, `http-client-test-suite` and
  `toml-test-suite`. Its LID file is in the same directory and lists the `*-tests.dylan` files.
- **Sealing.** Classes and generics on the request path are sealed and slots are typed. A
  class is open only if users are meant to subclass it, such as `<resource>`.
- **Documentation check.** A script compares exported names with the Sphinx sources and fails
  on any that are missing.

## 10. Testing and performance

### Tests

| Level        | Contents                                                             |
|--------------|----------------------------------------------------------------------|
| Unit         | Testworks, per file. Parser tests also split each input at every byte position. |
| Conformance  | Raw bytes sent to a live server, covering the table in section 4     |
| Interop      | curl against our server; our client against nginx                    |
| Robustness   | Random and mutated input, slow senders, early closes, resets         |
| External     | The TOML project's conformance tests; `h2spec` when HTTP/2 is added  |

Tests use port 0 and loopback only, so they can run in parallel and offline.

### Benchmarks

- Workloads: 13-byte plaintext, small JSON, 10 KB file, 1 MB file, 100 KB POST. Each with and
  without keep-alive, at 1, 64 and 1,000 connections.
- Record requests per second, 50th and 99th percentile latency, CPU use, and **bytes allocated
  per request**. Open Dylan's `profiling` macro reports allocation.
- Compare with the old Dylan server, and with nginx as an upper reference.
- Run on the same idle machine each time, with the load generator on other cores or another
  machine. Virtual machine results are for comparing commits, not for publishing.
- Keep results in `benchmarks/results/` with commit, compiler version and hardware.

**Target:** set a number after the first baseline in milestone 3. Until then, the server must
beat the old one on every workload, and plaintext keep-alive requests must need no allocation
that grows with the number of headers.

### Expected costs, in the order to look at them

1. Allocation. 64-bit Open Dylan uses the Boehm collector, which stops all threads to
   collect, so garbage limits how well throughput scales with threads.
2. System calls: one `recv` and one `send` per small request.
3. Generic dispatch in the parser and in `write`. Check with the dispatch profiler.
4. Lock contention: connection tracking, logging, the work queue.
5. Copying between buffers.

## 11. Name for the server application

The server application is called **`headlong`**, for now: it suggests speed, with some humor. The
runner-up was `fernhill`.

Use the name only for the application, its executable and its documentation. The libraries keep
their plain names, so renaming the application later stays easy.

## 12. Milestones

Each milestone ends with passing tests, documentation for its exported names, and something
that runs.

| #  | Milestone          | Depends on | Size   | Finished when                              |
|----|--------------------|------------|--------|--------------------------------------------|
| 0  | Project skeleton   | -          | Small  | All libraries and empty test suites build; docs build; CI runs on Linux and macOS |
| 1  | Sockets additions  | -          | Medium | The conditions in section 3 are met; the poller calls are ready for milestone 8 |
| 2  | Shared parser      | 0          | Medium | Head and chunked parsing pass, including split input and smuggling cases |
| 3  | Minimal server     | 2          | Medium | Fixed routes, keep-alive and deadlines work; first baseline recorded |
| 4  | Full server        | 3          | Large  | Routing, forms, static files, logging and graceful stop work; conformance table filled in |
| 5  | Client             | 2          | Large  | Simple, streaming and low-level reads work; pooling and redirects pass |
| 6  | TOML               | 0          | Medium | `toml-test-suite` and the TOML project's conformance tests pass |
| 7  | Server application | 4, 6       | Small  | A configured site is served from a TOML file |
| 8  | Throughput         | 1, 4       | Large  | Poller in place; targets set at milestone 3 met |
| 9  | HTTPS              | 4, 5, TLS in sockets | Medium | HTTPS works both ways; bad certificates are rejected |
|    | **First release**  | 0-9        |        |                                            |
| 10 | HTTP/2             | 9          | Large  | `h2spec` passes; client and server negotiate it |

Milestones 1 and 6 can proceed alongside 2 and 3, and 5 alongside 4. From milestone 1,
milestone 3 needs nothing, and 4 only the clean stop.

### First tasks

1. Create the package, library and test suite skeletons, using the sockets `dev` branch.
2. Run the sockets test suite on aarch64 Linux.
3. Write the request-head parser and its tests.
4. Serve a fixed response and record the first benchmark.
5. Remove the extra `poll` calls (3.3), and measure the difference with that benchmark.

## 13. Risks

| Risk                                     | Response                                         |
|------------------------------------------|--------------------------------------------------|
| The sockets `dev` branch changes before it is merged | Use only its documented API; rerun its tests when it is merged |
| Garbage collection limits scaling        | Measure allocation from milestone 3; consider several processes sharing a port |
| Performance work complicates the API     | Keep the fast path internal; review the examples in this plan at each milestone |
| TLS in sockets is late or larger than expected | Start it alongside milestones 4 and 5; everything before milestone 9 works without it |
| Parser security errors                   | Strict parsing by default, smuggling tests, and fuzzing from milestone 2 |
| Old habits copied from the old library   | Reuse its API ideas, not its request path        |

## Sources

- HTTP specifications: <https://datatracker.ietf.org/wg/httpbis/documents/>
- `QUERY` method: <https://datatracker.ietf.org/doc/html/rfc10008>
- Cookie draft: <https://datatracker.ietf.org/doc/draft-ietf-httpbis-rfc6265bis/>
- TOML 1.1.0: <https://toml.io/en/v1.1.0>
- Code: <https://github.com/cgay/sockets>, <https://github.com/cgay/time>,
  <https://github.com/dylan-lang/http>, <https://github.com/dylan-lang/opendylan>
