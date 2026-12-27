Module: http-server-internals
Synopsis: Starting and stopping a server, and accepting connections


define constant <server-state> = one-of(#"new", #"running", #"stopping", #"stopped");

// An address on which connections use TLS.
define sealed class <tls-listener> (<object>)
  constant slot %address :: <string>,
    required-init-keyword: address:;
  constant slot %context :: <tls-server-context>,
    required-init-keyword: context:;
end class;

define sealed class <http-server> (<router>)
  // As given by the user: "host:port", or instances of <tls-listener>.
  constant slot %listeners :: <sequence>,
    required-init-keyword: listeners:;
  constant slot %limits :: <http-limits> = make(<http-limits>),
    init-keyword: limits:;
  constant slot %maximum-connections :: <integer> = 1000,
    init-keyword: maximum-connections:;
  constant slot %maximum-workers :: <integer> = 100,
    init-keyword: workers:;
  // Whether the threads that read HTTP/2 connections may call handlers.
  constant slot %http2-direct? :: <boolean> = #f,
    init-keyword: http2-direct?:;

  // Timeouts, in seconds. #f means wait forever.
  constant slot %idle-timeout :: <timeout> = 60,
    init-keyword: idle-timeout:;
  constant slot %head-timeout :: <timeout> = 30,
    init-keyword: head-timeout:;
  constant slot %body-timeout :: <timeout> = 30,
    init-keyword: body-timeout:;
  constant slot %response-timeout :: <timeout> = 30,
    init-keyword: response-timeout:;

  // Maps names, in lowercase, to virtual hosts.
  constant slot %virtual-hosts :: <string-table> = make(<string-table>);
  // Where to log errors. The value of *log* may be different in other threads.
  constant slot %log :: <log> = *log*,
    init-keyword: log:;
  constant slot %access-log :: false-or(<access-log>) = #f,
    init-keyword: access-log:;
  slot %workers :: <worker-pool>;
  slot %http2-readers :: <worker-pool>;
  slot %poller :: <poller>;

  // The lock is for the slots below. It's used when a connection is opened or closed, but
  // never for each request.
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  // Call release-all on this only after releasing the lock. In Open Dylan 2026.2 a wait-for whose
  // timeout expires can otherwise cause a deadlock, because it waits for the lock while it holds
  // something that release-all needs.
  slot %changed :: <notification>; // %state changed or a connection was closed
  slot %state :: <server-state> = #"new";
  slot %sockets :: <sequence> = #();
  slot %acceptors :: <sequence> = #(); // Threads
  // The open connections. Each is its own key.
  constant slot %connections :: <table> = make(<table>);
  // Set at the same time as %state, but may be read without the lock.
  slot %stopping? :: <boolean> = #f;
end class;

define method initialize (server :: <http-server>, #key) => ()
  next-method();
  server.%changed := make(<notification>, lock: server.%lock);
  if (server.%maximum-connections < 1)
    server-error("maximum-connections: must be at least 1");
  end;
  if (server.%maximum-workers < 1)
    server-error("workers: must be at least 1");
  end;
  server.%workers := make(<worker-pool>, maximum: server.%maximum-workers, serve: do-work);
  server.%http2-readers
    := make(<worker-pool>, maximum: $maximum-http2-readers, serve: run-http2-reader);
  server.%poller := make(<poller>,
                         ready: curry(continue-connection, server),
                         report: curry(report-error, server));
  for (timeout in list(server.%idle-timeout, server.%head-timeout, server.%body-timeout,
                       server.%response-timeout))
    if (timeout & timeout <= 0)
      server-error("invalid timeout %=; it must be #f or a positive number of seconds",
                   timeout);
    end;
  end;
  // Find mistakes now, rather than when the server is started.
  do(compose(parse-listener, listener-address), server.%listeners);
end method;

define function listener-address (listener :: <object>) => (address :: <string>)
  select (listener by instance?)
    <string> => listener;
    <tls-listener> => listener.%address;
    otherwise =>
      server-error("invalid listener %=; it must be a string or a <tls-listener>", listener);
  end
end function;

// Parse "host:port". An IPv6 address must be in brackets, as in a URI.
define function parse-listener
    (listener :: <string>) => (host :: <string>, port :: <integer>)
  local method invalid ()
          server-error("invalid listener %=; it must be a host and port, such as"
                         " \"127.0.0.1:8080\" or \"[::1]:8080\"", listener);
        end;
  let colon = find-last(listener, ':') | invalid();
  let port-string = copy-sequence(listener, start: colon + 1);
  if (empty?(port-string) | port-string.size > 5 | ~every?(decimal-digit?, port-string))
    invalid();
  end;
  let port = string-to-integer(port-string);
  let host = copy-sequence(listener, end: colon);
  let bracketed? = host.size > 2 & host[0] == '[' & host[host.size - 1] == ']';
  if (port > 65535 | empty?(host) | (~bracketed? & any?(rcurry(member?, ":[]"), host)))
    invalid();
  end;
  values(if (bracketed?) copy-sequence(host, start: 1, end: host.size - 1) else host end,
         port)
end function;

define function find-last
    (string :: <string>, char :: <character>) => (index :: false-or(<integer>))
  iterate loop (i :: <integer> = string.size - 1)
    if (i >= 0)
      if (string[i] == char) i else loop(i - 1) end
    end
  end
end function;

// Return the port of each listener, in order. This is how to find out which one was chosen for
// a listener whose port is 0.
define function http-server-ports (server :: <http-server>) => (ports :: <sequence>)
  map(socket-port, server.%sockets)
end function;


// --------------------------------------------------------------------------------
// Starting and stopping

// Start accepting connections, in other threads. When this returns all the listeners are
// ready. If any of them can't be used, signals an error and the server isn't started.
define function start-server (server :: <http-server>) => ()
  with-lock (server.%lock)
    if (server.%state ~== #"new")
      server-error("the server has already been started");
    end;
    server.%sockets := open-listeners(server);
    block ()
      start-poller(server.%poller);
      if (server.%access-log)
        start-access-log(server.%access-log, curry(report-error, server));
      end;
    exception (err :: <error>)
      stop-poller(server.%poller);
      do(close-quietly, server.%sockets);
      server.%sockets := #();
      error(err);
    end;
    server.%state := #"running";
    server.%acceptors
      := map-as(<list>,
                method (sock, listener)
                  let context = instance?(listener, <tls-listener>) & listener.%context;
                  make(<thread>,
                       name: "HTTP acceptor",
                       function: curry(accept-connections, server, context, sock))
                end,
                server.%sockets, server.%listeners);
  end;
end function;

define function open-listeners (server :: <http-server>) => (sockets :: <sequence>)
  let sockets = make(<stretchy-vector>);
  let done? = #f;
  block ()
    for (listener in server.%listeners)
      let (host, port) = parse-listener(listener.listener-address);
      add!(sockets, make(<tcp-server-socket>, address: host, port: port));
    end;
    done? := #t;
    sockets
  cleanup
    if (~done?)
      do(close-quietly, sockets);
    end;
  end
end function;

define function close-quietly (sock :: <socket>) => ()
  block ()
    close(sock);
  exception (<socket-error>)
    #f
  end;
end function;

// Stop accepting connections, and wait up to `timeout` seconds for requests that are being
// handled to finish. Then close any connections that are still open. A handler must not call
// this, because it would wait for itself. A stopped server can't be started again.
define function stop-server (server :: <http-server>, #key timeout :: <real> = 10) => ()
  let deadline = monotonic-milliseconds() + ceiling(timeout * 1000);
  let stop? = #f;
  with-lock (server.%lock)
    if (server.%state == #"running")
      stop? := #t;
      server.%state := #"stopping";
      server.%stopping? := #t;
    end;
  end;
  if (stop?)
    release-all(server.%changed);
    do(join-thread, server.%acceptors);
    do(close-quietly, server.%sockets);
    if (~close-connections(server, deadline, #f))
      // The threads will get errors, and need a moment to handle them.
      close-connections(server, monotonic-milliseconds() + 1000, #t);
    end;
    stop-workers(server.%workers);
    stop-workers(server.%http2-readers);
    stop-poller(server.%poller);
    if (server.%access-log)
      stop-access-log(server.%access-log);
    end;
    with-lock (server.%lock)
      server.%state := #"stopped";
      // The threads refer to the server, and the garbage collector can't finalize objects that
      // refer to each other.
      server.%acceptors := #();
    end;
    release-all(server.%changed);
  else
    wait-for-server(server);
  end;
end function;

// Wait until the server has been stopped. For use by a program that has nothing else to do.
define function wait-for-server (server :: <http-server>) => ()
  with-lock (server.%lock)
    while (server.%state == #"running" | server.%state == #"stopping")
      wait-for(server.%changed);
    end;
  end;
end function;

// Finish with idle connections, or all of them if `force?` is true, until there are none left or
// the deadline passes. Returns true if there are none left.
//
// This only makes the threads that are using the connections stop waiting. They close them.
define function close-connections
    (server :: <http-server>, deadline :: <integer>, force? :: <boolean>)
 => (closed? :: <boolean>)
  with-lock (server.%lock)
    iterate loop ()
      let remaining = deadline - monotonic-milliseconds();
      if (empty?(server.%connections))
        #t
      elseif (remaining > 0)
        if (force?)
          for (conn in server.%connections)
            block ()
              // Use the descriptor, because with TLS the socket would say goodbye first, and that
              // could take a while.
              shutdown(conn.%socket.socket-descriptor, #"both");
            exception (<socket-error>)
              // The client has already closed it, or a worker is starting TLS. That has a timeout.
              #f
            end;
          end;
        else
          // Threads close these when they find that the server is stopping. Don't shut down the
          // input to wake them, because if one is in OpenSSL that sends the client an alert, and
          // then it can't send anything else.
          return-idle-connections(server.%poller);
        end;
        // Look again soon, because a connection may have just become idle.
        wait-with-timeout(server.%changed, min(remaining, 100) / 1000.0d0);
        loop()
      end
    end iterate
  end
end function;


// --------------------------------------------------------------------------------
// Accepting connections

// How often to check whether the server is being stopped.
// TODO: Have stop-server wake the acceptors, when the sockets library has a way to do that.
define constant $accept-timeout :: <real> = 0.1d0;

// How long to wait after an error, which is probably that there are too many open files.
define constant $accept-retry-delay :: <real> = 0.1d0;

// The function of an acceptor thread.
define function accept-connections
    (server :: <http-server>, tls-context :: false-or(<tls-server-context>),
     listener :: <tcp-server-socket>)
 => ()
  while (~server.%stopping?)
    if (wait-for-capacity(server))
      block ()
        let (sock, address) = accept(listener, timeout: $accept-timeout);
        add-connection(server, sock, as(<byte-string>, address.address-string), tls-context);
      exception (<socket-timeout-error>)
        #f
      exception (err :: <error>)
        report-error(server, "error accepting a connection: %s", error-message(err));
        sleep($accept-retry-delay);
      end;
    end;
  end;
end function;

// Wait until there are fewer than the maximum number of connections. Until then new ones wait
// in the operating system's queue. Returns #f if that hasn't happened yet.
define function wait-for-capacity (server :: <http-server>) => (capacity? :: <boolean>)
  local method capacity? ()
          server.%connections.size < server.%maximum-connections
        end;
  with-lock (server.%lock)
    capacity?()
      | begin
          wait-with-timeout(server.%changed, $accept-timeout);
          capacity?()
        end
  end
end function;

define function add-connection
    (server :: <http-server>, sock :: <client-socket>, client-address :: <byte-string>,
     tls-context :: false-or(<tls-server-context>))
 => ()
  let conn = make(<connection>, server: server, socket: sock, client-address: client-address,
                  tls-context: tls-context, shard-number: sock.socket-descriptor);
  with-lock (server.%lock)
    server.%connections[conn] := conn;
  end;
  let done? = #f;
  block ()
    prepare-connection(conn);
    add-work(server.%workers, conn);
    done? := #t;
  cleanup
    if (~done?)
      close-connection(conn);
    end;
  end;
end function;

// Called by the poller when there is something to do for a connection.
define function continue-connection (server :: <http-server>, conn :: <connection>) => ()
  conn.%polled? := #t;
  block ()
    add-work(conn.connection-workers, conn);
  exception (err :: <error>)
    report-error(server, "error starting a thread: %s", error-message(err));
    if (conn.%http2) end-http2-input(conn) else close-connection(conn) end;
  end;
end function;

// Return the pool that should be used when there is input.
define inline function connection-workers (conn :: <connection>) => (pool :: <worker-pool>)
  if (conn.%http2) conn.%server.%http2-readers else conn.%server.%workers end
end function;

// The function that workers call.
define function do-work (work :: <object>) => ()
  select (work by instance?)
    <connection> => run-connection(work);
    <http2-exchange> => run-http2-exchange(work);
    <function> => work();
  end;
end function;

define function run-connection (conn :: <connection>) => ()
  let next = #"close";
  block ()
    next := serve-connection(conn);
  cleanup
    // After it has been added to the poller, another worker may be using it.
    select (next)
      #"http2" =>
        continue-http2(conn);
      #"wait" =>
        if (~add-to-poller(conn.%server.%poller, conn))
          close-connection(conn);
        end;
      otherwise =>
        close-connection(conn);
    end;
  exception (err :: <socket-error>)
    #f                          // The client has gone away.
  exception (err :: <error>)
    report-error(conn.%server, "error serving a connection: %s", error-message(err));
  end;
end function;

define function close-connection (conn :: <connection>) => ()
  let server = conn.%server;
  // stop-server uses the descriptor, so don't close it meanwhile.
  with-lock (server.%lock)
    remove-key!(server.%connections, conn);
    close-quietly(conn.%socket);
  end;
  release-all(server.%changed);
end function;
