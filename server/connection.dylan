Module: http-server-internals
Synopsis: Serving the requests on one connection


define constant <connection-phase>
  = one-of(#"idle",             // Waiting for the first byte of a request
           #"head",             // Reading or parsing the head of a request
           #"handling");        // Everything from then until the end of the response

// One request at a time and the response to it. In HTTP/1.1 the connection itself is one of
// these. In HTTP/2 there are several for each connection, which are instances of
// <http2-exchange>.
define sealed abstract primary class <exchange> (<object>)
  constant slot %server :: <http-server>,
    required-init-keyword: server:;
  constant slot %client-address :: <byte-string>,
    required-init-keyword: client-address:;
  // Determines which buffer of the access log is used.
  constant slot %shard-number :: <integer>,
    required-init-keyword: shard-number:;
  // The request and response, and the buffers they use, are reused for each request.
  slot %request :: <request>;
  slot %response :: <response>;
  // Set to #f while receiving or sending, and left that way if there's an error. After an
  // error there is no way to know where the next message starts. These also distinguish errors
  // in the connection from any other errors that a handler signals.
  slot %input-ok? :: <boolean> = #t;
  slot %output-ok? :: <boolean> = #t;
end class;

define method initialize (exchange :: <exchange>, #key) => ()
  next-method();
  exchange.%request := make(<request>,
                            connection: exchange,
                            head: make(<request-head>, limits: exchange.%server.%limits));
  exchange.%response := make(<response>, connection: exchange);
end method;

// Everything here is used by one thread at a time, except that stop-server looks at %phase. That
// thread is a worker, unless the connection is waiting in the poller.
define sealed class <connection> (<exchange>)
  slot %socket :: <client-socket>,
    required-init-keyword: socket:;
  // If this isn't #f, TLS must be started before anything else, and then this is set to #f.
  slot %tls-context :: false-or(<tls-server-context>) = #f,
    init-keyword: tls-context:;
  // Set if the client chooses HTTP/2. Then the rest of this file doesn't apply.
  slot %http2 :: false-or(<http2-connection>) = #f;
  slot %phase :: <connection-phase> = #"idle";
  // While waiting for a request or the rest of its head, when to give up, in milliseconds, or #f
  // to wait forever.
  slot %deadline :: false-or(<integer>) = #f;
  // Whether the poller has just said that there is input, or that the deadline has passed.
  slot %polled? :: <boolean> = #f;
  // Whether the client may still be sending when the connection is closed.
  slot %linger? :: <boolean> = #f;
end class;

define inline function unconsumed-bytes
    (buffer :: <socket-buffer>) => (nbytes :: <integer>)
  buffer.buffer-epos - buffer.buffer-bpos
end function;

// Make the whole buffer available if there is nothing in it.
define inline function reset-if-empty (buffer :: <socket-buffer>) => ()
  if (buffer.unconsumed-bytes == 0)
    buffer.buffer-bpos := 0;
    buffer.buffer-epos := 0;
  end;
end function;

// OpenSSL has to do everything on a connection that uses TLS, so the functions that work directly
// with the descriptor can't be used.
define inline function tls? (conn :: <connection>) => (tls? :: <boolean>)
  instance?(conn.%socket, <tls-socket>)
end function;

// Receive at least one byte into `buffer`. Returns 0 if the client has closed its end.
define function receive-into
    (conn :: <connection>, buffer :: <socket-buffer>, timeout :: <timeout>)
 => (nbytes :: <integer>)
  reset-if-empty(buffer);
  conn.%input-ok? := #f;
  let nbytes = if (conn.tls?)
                 receive-tls(conn.%socket, buffer, timeout)
               else
                 try-receive(conn.%socket, buffer)
                   | receive-bytes(conn.%socket.socket-descriptor,
                                   buffer: buffer, timeout: timeout)
               end;
  conn.%input-ok? := #t;
  nbytes
end function;

// A <tls-socket> only receives into its own buffer.
define function receive-tls
    (sock :: <tls-socket>, buffer :: <socket-buffer>, timeout :: <timeout>)
 => (nbytes :: <integer>)
  let own = sock.socket-input-buffer;
  if (buffer == own)
    receive-bytes(sock, timeout: timeout)
  else
    exchange-buffers(own, buffer);
    block ()
      receive-bytes(sock, timeout: timeout)
    cleanup
      exchange-buffers(own, buffer);
    end
  end
end function;

// The timeout applies to each piece of this size, so that a large response can be sent to a
// slow client as long as it keeps up some minimum speed.
define constant $maximum-send-bytes :: <integer> = 256 * 1024;

define function send-all
    (conn :: <connection>, bytes :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  let timeout = conn.%server.%response-timeout;
  conn.%output-ok? := #f;
  iterate loop (bpos :: <integer> = bpos)
    if (bpos < epos)
      let limit = min(epos, bpos + $maximum-send-bytes);
      let next = if (conn.tls?) bpos else bpos + try-send(conn.%socket, bytes, bpos, limit) end;
      if (next < limit)
        send-bytes(conn.%socket, bytes, start: next, end: limit, timeout: timeout);
      end;
      loop(limit);
    end;
  end;
  conn.%output-ok? := #t;
end function;


// --------------------------------------------------------------------------------
// The request loop

// What to do next with a connection.
define constant <next-step>
  = one-of(#"request",          // Handle the request, whose head has been received
           #"wait",             // Give it to the poller until there is more input
           #"http2",            // Start reading frames
           #"close");

define function prepare-connection (conn :: <connection>) => ()
  let sock = conn.%socket;
  if (instance?(sock, <tcp-client-socket>))
    // The last part of a response would otherwise be delayed until the client acknowledges
    // the part before it.
    socket-option(sock, $tcp-nodelay) := 1;
  end;
  set-idle(conn);
  if (conn.%tls-context)
    // Unlike a request, this should start at once.
    conn.%deadline := timeout-deadline(conn.%server.%head-timeout);
  end;
end function;

define function set-idle (conn :: <connection>) => ()
  conn.%phase := #"idle";
  conn.%deadline := timeout-deadline(conn.%server.%idle-timeout);
end function;

define function timeout-deadline
    (timeout :: <timeout>) => (deadline :: false-or(<integer>))
  timeout & monotonic-milliseconds() + ceiling(timeout * 1000)
end function;

// Serve requests until the connection should be closed, or there is nothing to do until the client
// sends more. The caller closes it, or gives it to the poller.
define function serve-connection (conn :: <connection>) => (next :: <next-step>)
  let next = if (conn.%tls-context) start-connection-tls(conn) else #"request" end;
  if (next == #"request") serve-until-idle(conn) else next end
end function;

// Start using TLS, once the client has sent something. Until then this returns #"wait", so that
// connections that never do anything don't keep workers busy.
define function start-connection-tls (conn :: <connection>) => (next :: <next-step>)
  let server = conn.%server;
  let input? = wait-for-socket(conn.%socket, timeout: brief-timeout(conn));
  let remaining = conn.%deadline & conn.%deadline - monotonic-milliseconds();
  if (server.%stopping? | (remaining & remaining <= 0))
    #"close"
  elseif (~input?)
    #"wait"
  else
    block ()
      let sock = start-tls(conn.%socket, conn.%tls-context,
                           timeout: remaining & remaining / 1000.0d0);
      conn.%socket := sock;
      conn.%tls-context := #f;
      let protocol = sock.tls-protocol;
      set-idle(conn);
      if (~protocol | protocol = "http/1.1")
        #"request"
      elseif (protocol = "h2")
        start-http2(conn);
        #"http2"
      else
        report-error(server, "the TLS context of a listener has the protocol %=, but only \"h2\""
                       " and \"http/1.1\" are supported", protocol);
        #"close"
      end
    exception (err :: <socket-error>)
      // This is usually the client's fault, and there may be many of these.
      report-problem(server, $debug-level, "error starting TLS for %s: %s",
                     conn.%client-address, error-message(err));
      #"close"
    end
  end
end function;

define function serve-until-idle (conn :: <connection>) => (next :: <next-step>)
  let next = iterate loop ()
               // The handler for errors is outside the loop over requests, so that establishing it
               // isn't part of the cost of a request.
               let (next, err) = block ()
                                   serve-requests(conn)
                                 exception (err :: <error>)
                                   values(#"close", err)
                                 end;
               if (err & recover-from-error(conn, err))
                 set-idle(conn);
                 loop()
               else
                 next
               end
             end;
  if (next == #"close" & conn.%linger?)
    drain-before-close(conn);
  end;
  next
end function;

define function serve-requests (conn :: <connection>) => (next :: <next-step>)
  iterate loop ()
    let next = read-request-head(conn);
    if (next == #"request")
      conn.%phase := #"handling";
      call-handler(conn.%server, conn.%request, conn.%response);
      if (finish-request(conn))
        set-idle(conn);
        loop()
      else
        #"close"
      end
    else
      next
    end
  end
end function;

// How long a worker waits for input itself, in milliseconds. The next request from a busy client
// often arrives sooner than this, and then using the poller would only take more time.
define constant $brief-milliseconds :: <integer> = 10;

// Continue to receive and parse the head of a request. If all of it can't be received now, this
// returns #"wait", and should be called again when there is more.
define function read-request-head (conn :: <connection>) => (next :: <next-step>)
  let server = conn.%server;
  let request = conn.%request;
  let head = request.%head;
  let buffer = conn.%socket.socket-input-buffer;
  local
    method parse () => (next :: <next-step>)
      if (conn.%phase == #"idle")
        conn.%phase := #"head";
        // This is for the whole head, so a client can't hold a connection by sending it one byte
        // at a time.
        conn.%deadline := timeout-deadline(server.%head-timeout);
      end;
      let next = parse-head(head, buffer.buffer-data, buffer.buffer-bpos, buffer.buffer-epos);
      if (next)
        buffer.buffer-bpos := next;
        reset-request(request);
        reset-response(conn.%response);
        #"request"
      else
        receive()
      end
    end,
    method receive () => (next :: <next-step>)
      if (conn.%phase == #"idle" & server.%stopping?)
        // stop-server sets %stopping? and then looks for idle connections, repeatedly.
        #"close"
      else
        let nbytes = receive-briefly(conn, buffer);
        if (nbytes)
          if (nbytes > 0) parse() else #"close" end
        elseif (~conn.%deadline | monotonic-milliseconds() < conn.%deadline)
          #"wait"
        elseif (conn.%phase == #"idle")
          #"close"
        else
          error(make(<socket-timeout-error>,
                     format-string: "the head of a request took too long"));
        end
      end
    end;
  // There may already be data here if the client doesn't wait for each response.
  if (conn.%phase == #"idle" & buffer.unconsumed-bytes > 0)
    parse()
  else
    receive()
  end
end function;

// Like receive-into, but wait only briefly, and not at all if other connections need a worker.
// Returns #f if nothing has arrived.
define function receive-briefly
    (conn :: <connection>, buffer :: <socket-buffer>) => (nbytes :: false-or(<integer>))
  let polled? = conn.%polled?;
  reset-if-empty(buffer);
  if (conn.tls?)
    // There may be data that OpenSSL has already received, which the poller doesn't know about. So
    // this must look even if there's no time to wait. It can't use wait-for-socket, because that
    // also returns true if there is part of a head in the buffer.
    block ()
      receive-into(conn, buffer, brief-timeout(conn))
    exception (<socket-timeout-error>)
      conn.%input-ok? := #t;
      #f
    end
  else
    // On a busy connection this is the only system call needed to receive a request.
    try-receive(conn.%socket, buffer)
      | begin
          let timeout = brief-timeout(conn);
          // If the poller said there was input there may be an error, or no space in the buffer.
          // receive-into deals with both.
          (polled? | timeout > 0)
            & wait-for-socket(conn.%socket.socket-descriptor, timeout: timeout)
            & receive-into(conn, buffer, 0)
        end
  end
end function;

// Return how long a worker should wait for input itself, in seconds. It's 0 if the poller has just
// waited for it.
define function brief-timeout (conn :: <connection>) => (timeout :: <double-float>)
  let polled? = conn.%polled?;
  let deadline = conn.%deadline;
  conn.%polled? := #f;
  let milliseconds
    = if (polled? | work-waiting?(conn.connection-workers))
        0
      elseif (deadline)
        max(0, min($brief-milliseconds, deadline - monotonic-milliseconds()))
      else
        $brief-milliseconds
      end;
  milliseconds / 1000.0d0
end function;

// Send what remains of the response and skip what remains of the request. Returns true if the
// connection can be used for another request.
define function finish-request (conn :: <connection>) => (continue? :: <boolean>)
  let request = conn.%request;
  finish-response(conn.%response);
  // Do this before skip-body, because that overwrites the head of the request.
  log-request(conn);
  if (conn.%response.%keep-alive? & skip-body(request))
    #t
  else
    conn.%linger? := ~request.%body-finished?
                       | conn.%socket.socket-input-buffer.unconsumed-bytes > 0;
    #f
  end
end function;


// --------------------------------------------------------------------------------
// Errors

// Handle an error that ended serve-requests. Returns true if the connection can be used for
// another request. If this signals an error, it can't.
define function recover-from-error
    (conn :: <connection>, err :: <error>) => (continue? :: <boolean>)
  let response = conn.%response;
  select (conn.%phase)
    #"idle" =>
      // Normally a timeout or a reset, and there's no request to respond to.
      #f;
    #"head" =>
      reset-request-after-error(conn.%request);
      reset-response(response);
      respond-to-input-error(conn, err);
      #f;
    #"handling" =>
      if (conn.%input-ok? & conn.%output-ok?)
        // If some of the response has been sent, the only way to tell the client that it isn't
        // complete is to close the connection without ending it.
        if (replace-response(conn, err))
          finish-request(conn)
        else
          log-request(conn);
          #f
        end
      else
        respond-to-input-error(conn, err);
        if (response.%started?)
          log-request(conn);
        end;
        #f
      end;
  end select
end function;

// Respond to an error in a handler, and log it if it's a mistake there. Returns #f if it's too
// late for another response.
define function replace-response
    (exchange :: <exchange>, err :: <error>) => (replaced? :: <boolean>)
  let request = exchange.%request;
  let response = exchange.%response;
  let status-error? = instance?(err, <http-status-error>) & ~response.%started?;
  if (~status-error?)
    report-error(exchange.%server, "error in the handler for %s %s: %s",
                 request.request-method, request.request-path, error-message(err));
  end;
  if (~response.%started?)
    if (status-error?)
      set-error-response(response, err.http-status-error-status, message: error-message(err));
    else
      set-error-response(response, $status-internal-server-error);
    end;
    #t
  end
end function;

define function input-error-status (err :: <error>) => (status :: false-or(<integer>))
  select (err by instance?)
    <http-parse-error> => err.http-parse-error-status;
    <socket-timeout-error> => $status-request-timeout;
    otherwise => #f;            // The client has gone away.
  end
end function;

define function respond-to-input-error (conn :: <connection>, err :: <error>) => ()
  let status = input-error-status(err);
  let response = conn.%response;
  if (status & conn.%output-ok? & ~response.%started?)
    // The next request can't be found, so this must be the last.
    conn.%input-ok? := #f;
    set-error-response(response, status);
    finish-response(response);
    log-request(conn);
    conn.%linger? := #t;
  end;
end function;

// How long, and for how much data, to wait for a client to stop sending.
define constant $linger-milliseconds :: <integer> = 2000;
define constant $linger-bytes :: <integer> = 1024 * 1024;

// If a connection is closed when there is data that hasn't been received, the client is sent a
// reset, which can make it discard the response before reading it. So send end of input, and
// then discard whatever arrives until the client closes its end (RFC 9112, section 9.6).
define function drain-before-close (conn :: <connection>) => ()
  let deadline = monotonic-milliseconds() + $linger-milliseconds;
  let buffer = conn.%socket.socket-input-buffer;
  block ()
    // With TLS there is something to send, which the client might not have space for.
    conn.%socket.socket-timeout := $linger-milliseconds / 1000.0d0;
    shutdown(conn.%socket, #"output");
    iterate loop (total :: <integer> = 0)
      buffer.buffer-bpos := buffer.buffer-epos;
      let remaining = deadline - monotonic-milliseconds();
      if (remaining > 0 & total < $linger-bytes)
        let nbytes = receive-into(conn, buffer, remaining / 1000.0d0);
        if (nbytes > 0)
          loop(total + nbytes);
        end;
      end;
    end;
  exception (<socket-error>)
    #f
  end;
end function;
