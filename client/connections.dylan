Module: http-client-internals
Synopsis: Clients, and the connections that they keep open


define constant $default-user-agent :: <byte-string> = "dylan-http-client/0.1.0";

// May be used by several threads at once.
define sealed class <http-client> (<closable-object>)
  constant slot %limits :: <http-limits> = make(<http-limits>),
    init-keyword: limits:;
  constant slot %user-agent :: false-or(<byte-string>) = $default-user-agent,
    init-keyword: user-agent:;
  constant slot %maximum-redirects :: <integer> = 10,
    init-keyword: maximum-redirects:;
  // For each host, scheme and port, including connections that are idle.
  constant slot %maximum-connections :: <integer> = 100,
    init-keyword: maximum-connections:;

  // Timeouts, in seconds. #f means wait forever.
  constant slot %connect-timeout :: <timeout> = 30,
    init-keyword: connect-timeout:;
  constant slot %read-timeout :: <timeout> = 60,
    init-keyword: read-timeout:;
  constant slot %total-timeout :: <timeout> = #f,
    init-keyword: total-timeout:;
  // Servers often close connections that have been idle for a minute or so. If this is less, it's
  // less likely that a request will be sent just when that happens.
  constant slot %idle-timeout :: <real> = 30,
    init-keyword: idle-timeout:;

  // For https URLs. #f means to use the default, which isn't made until it's needed.
  constant slot %tls-context :: false-or(<tls-client-context>) = #f,
    init-keyword: tls-context:;

  // The lock is for the slots below. It isn't held while connecting or transferring data.
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  // Call release-all on this only after releasing the lock. In Open Dylan 2026.2 a wait-for whose
  // timeout expires can otherwise cause a deadlock, because it waits for the lock while it holds
  // something that release-all needs.
  slot %changed :: <notification>; // A connection became idle or was closed.
  slot %closed? :: <boolean> = #f;
  constant slot %pools :: <string-table> = make(<string-table>); // The keys are origins.
  // When to look for idle connections that have expired, in milliseconds on the monotonic clock.
  slot %next-sweep :: <integer> = 0;
end class;

// The connections to one origin.
define sealed class <connection-pool> (<object>)
  // The most recently used are at the front, and are used again first.
  constant slot %idle :: <deque> = make(<deque>);
  // Connections that use HTTP/2, except those that can't be used for more requests.
  slot %shared :: <list> = #();
  // Includes those that are in use, or being opened.
  slot %count :: <integer> = 0;
  slot %opening-count :: <integer> = 0;
  // Whether the server chose HTTP/2 last time. Then it's worth waiting for a connection that is
  // being opened, rather than opening another one.
  slot %http2? :: <boolean> = #f;
end class;

define sealed class <client-connection> (<object>)
  constant slot %socket :: <client-socket>, required-init-keyword: socket:;
  constant slot %pool :: <connection-pool>, required-init-keyword: pool:;
  constant slot %head :: <response-head>, required-init-keyword: head:;
  // Where request heads and chunks are assembled.
  constant slot %output :: <byte-buffer> = make(<byte-buffer>);
  // Whether an earlier request used this connection.
  slot %reused? :: <boolean> = #f;
  // Whether anything has been received since the current request started.
  slot %response-started? :: <boolean> = #f;
  // When it's idle, the time at which it's too old to use.
  slot %expiration :: <integer> = 0;
end class;

define method initialize (client :: <http-client>, #key) => ()
  next-method();
  client.%changed := make(<notification>, lock: client.%lock);
  do(check-timeout,
     list(client.%connect-timeout, client.%read-timeout, client.%total-timeout,
          client.%idle-timeout));
  if (client.%maximum-connections < 1)
    client-error("maximum-connections: must be at least 1");
  end;
  if (client.%user-agent & ~valid-header-value?(client.%user-agent))
    client-error("invalid user-agent: %=", client.%user-agent);
  end;
end method;

// Close the idle connections. Any others are closed when their responses are finished. No more
// requests can be made.
define method close (client :: <http-client>, #key) => ()
  let idle = make(<stretchy-vector>);
  with-lock (client.%lock)
    client.%closed? := #t;
    for (pool in client.%pools)
      while (~empty?(pool.%idle))
        add!(idle, pop(pool.%idle));
        pool.%count := pool.%count - 1;
      end;
      do(retire-connection, pool.%shared);
    end;
  end;
  release-all(client.%changed);
  do(close-socket, idle);
end method;

define constant $default-client :: <http-client> = make(<http-client>);

// The protocols that can be used inside TLS.
define constant $http-1-1 :: <byte-string> = "http/1.1";
define constant $h2 :: <byte-string> = "h2";

// Shared by all clients that don't have their own. Making one takes a while, because it loads the
// certificates of all the authorities that the system trusts.
define variable *default-tls-context* :: false-or(<tls-client-context>) = #f;
define constant $default-tls-context-lock :: <simple-lock> = make(<simple-lock>);

define function tls-context (client :: <http-client>) => (context :: <tls-client-context>)
  client.%tls-context
    | with-lock ($default-tls-context-lock)
        *default-tls-context*
          | (*default-tls-context*
               := make(<tls-client-context>, protocols: vector($h2, $http-1-1)))
      end
end function;

// Return the number of connections to a host that are open, and how many of those are idle.
define function client-connection-counts
    (client :: <http-client>, origin :: <byte-string>)
 => (open-count :: <integer>, idle-count :: <integer>)
  with-lock (client.%lock)
    let pool = element(client.%pools, origin, default: #f);
    if (pool)
      let idle = choose(method (conn) conn.%session.http2-session-active-count == 0 end,
                        pool.%shared);
      values(pool.%count, pool.%idle.size + idle.size)
    else
      values(0, 0)
    end
  end
end function;

define function close-socket
    (conn :: type-union(<client-connection>, <http2-client-connection>)) => ()
  block ()
    close(conn.%socket);
  exception (<socket-error>)
    #f
  end;
end function;


// --------------------------------------------------------------------------------
// Getting and returning connections

// Return a connection on which to send a request, or an exchange if it uses HTTP/2. If `new?` is
// true it's a connection that hasn't been used before, or uses HTTP/2.
define function get-connection
    (client :: <http-client>, url :: <url>, timeouts :: <timeouts>, new? :: <boolean>)
 => (conn :: type-union(<client-connection>, <http2-exchange>))
  iterate loop ()
    let (pool, idle) = reserve-connection(client, url.url-origin, timeouts, new?);
    if (~idle)
      open-connection(client, pool, url, timeouts)
    elseif (instance?(idle, <http2-exchange>))
      idle
    elseif (~new? & usable?(idle))
      idle.%reused? := #t;
      idle.%response-started? := #f;
      idle
    else
      discard-connection(client, idle);
      loop()
    end
  end
end function;

// Either remove an idle connection from the pool or, if there isn't one, reserve a place in it for
// a new connection. If there are already too many, wait for one of them. A connection that uses
// HTTP/2 can be shared, so for that return an exchange.
define function reserve-connection
    (client :: <http-client>, origin :: <byte-string>, timeouts :: <timeouts>,
     new? :: <boolean>)
 => (pool :: <connection-pool>,
     idle :: type-union(singleton(#f), <client-connection>, <http2-exchange>))
  let timeout = limit-timeout(timeouts, timeouts.%connect);
  let deadline = timeout & monotonic-milliseconds() + ceiling(timeout * 1000);
  with-lock (client.%lock)
    iterate loop ()
      if (client.%closed?)
        client-error("the client has been closed");
      end;
      // Look it up each time, because release-connection removes pools that are empty.
      let pool = element(client.%pools, origin, default: #f)
                   | (client.%pools[origin] := make(<connection-pool>));
      let full? = pool.%count >= client.%maximum-connections;
      let exchange = share-connection(client, pool);
      if (exchange)
        values(pool, exchange)
      elseif (~empty?(pool.%idle) & (full? | ~new?))
        values(pool, pop(pool.%idle))
      elseif (~full? & ~(pool.%http2? & pool.%opening-count > 0))
        pool.%count := pool.%count + 1;
        pool.%opening-count := pool.%opening-count + 1;
        values(pool, #f)
      else
        let remaining = deadline & deadline - monotonic-milliseconds();
        if (remaining & remaining <= 0)
          error(make(<socket-timeout-error>,
                     format-string: "all %d connections to %s are in use",
                     format-arguments: list(client.%maximum-connections, origin)));
        end;
        if (remaining)
          wait-with-timeout(client.%changed, remaining / 1000.0d0);
        else
          wait-for(client.%changed);
        end;
        loop()
      end
    end iterate
  end
end function;

// Large enough that a big response doesn't need too many system calls.
define constant $input-buffer-bytes :: <integer> = 32768;

define function open-connection
    (client :: <http-client>, pool :: <connection-pool>, url :: <url>, timeouts :: <timeouts>)
 => (conn :: type-union(<client-connection>, <http2-exchange>))
  let conn = #f;
  let http2? = #f;
  block ()
    let https? = url.%scheme = "https";
    let context = https? & tls-context(client);
    let timeout = limit-timeout(timeouts, timeouts.%connect);
    let deadline = timeout & monotonic-milliseconds() + ceiling(timeout * 1000);
    let data = make(<byte-vector>, size: $input-buffer-bytes, fill: 0);
    let sock = make(<tcp-client-socket>,
                    address: url.%host,
                    port: url.%port,
                    input-buffer: make(<socket-buffer>, data: data),
                    timeout: timeout);
    // The last part of a request would otherwise be delayed until the server acknowledges the
    // part before it.
    socket-option(sock, $tcp-nodelay) := 1;
    if (https?)
      let remaining = deadline & max(0, deadline - monotonic-milliseconds()) / 1000.0d0;
      sock := start-tls(sock, context, host-name: url.%host, timeout: remaining);
      http2? := uses-http2?(sock);
    end;
    conn := if (http2?)
              start-http2(client, pool, sock)
            else
              make(<client-connection>,
                   socket: sock,
                   pool: pool,
                   head: make(<response-head>, limits: client.%limits))
            end
  cleanup
    with-lock (client.%lock)
      pool.%opening-count := pool.%opening-count - 1;
      pool.%http2? := http2?;
    end;
    if (conn)
      release-all(client.%changed); // Others may have been waiting to share it.
    else
      forget-connection(client, pool);
    end;
  end
end function;

// A context from the application might offer other protocols.
define function uses-http2? (sock :: <tls-socket>) => (http2? :: <boolean>)
  let protocol = sock.tls-protocol;
  if (protocol & protocol ~= $http-1-1 & protocol ~= $h2)
    close(sock, abort?: #t);
    client-error("the server chose to use the protocol %=, which isn't supported", protocol);
  end;
  protocol = $h2
end function;

// Whether an idle connection hasn't expired, and the server hasn't closed it. If it has sent
// something when there was no request, that can't be the response to the next one.
define function usable? (conn :: <client-connection>) => (usable? :: <boolean>)
  monotonic-milliseconds() < conn.%expiration
    & block ()
        ~wait-for-socket(conn.%socket, timeout: 0)
      exception (<socket-error>)
        #f
      end
end function;

// Make a connection available to other requests.
define function release-connection
    (client :: <http-client>, conn :: <client-connection>) => ()
  let now = monotonic-milliseconds();
  let lifetime = ceiling(client.%idle-timeout * 1000);
  let expired = #();
  let released? = #f;
  conn.%expiration := now + lifetime;
  with-lock (client.%lock)
    if (~client.%closed?)
      push(conn.%pool.%idle, conn);
      released? := #t;
      if (now >= client.%next-sweep)
        client.%next-sweep := now + lifetime;
        expired := remove-expired(client, now);
      end;
    end;
  end;
  if (released?)
    release-all(client.%changed);
  else
    discard-connection(client, conn);
  end;
  do(close-socket, expired);
end function;

// Remove the connections that have been idle for too long, and return them. The lock must be held.
define function remove-expired
    (client :: <http-client>, now :: <integer>) => (expired :: <list>)
  let expired = #();
  let empty-pools = #();
  for (pool keyed-by origin in client.%pools)
    let idle = pool.%idle;
    while (~empty?(idle) & idle.last.%expiration <= now)
      expired := pair(pop-last(idle), expired);
      pool.%count := pool.%count - 1;
    end;
    if (pool.%count == 0)
      empty-pools := pair(origin, empty-pools);
    end;
  end;
  do(curry(remove-key!, client.%pools), empty-pools);
  expired
end function;

// Close a connection that was in use.
define function discard-connection
    (client :: <http-client>, conn :: <client-connection>) => ()
  close-socket(conn);
  forget-connection(client, conn.%pool);
end function;

define function forget-connection (client :: <http-client>, pool :: <connection-pool>) => ()
  with-lock (client.%lock)
    pool.%count := pool.%count - 1;
  end;
  release-all(client.%changed);
end function;
