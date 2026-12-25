Module: http-server-internals
Synopsis: Serving the requests on one connection


define constant <connection-phase>
  = one-of(#"idle",             // Waiting for the first byte of a request
           #"head",             // Reading or parsing the head of a request
           #"handling");        // Everything from then until the end of the response

// Everything here is used by one thread at a time, except that stop-server looks at %phase.
define sealed class <connection> (<object>)
  constant slot %server :: <http-server>,
    required-init-keyword: server:;
  constant slot %socket :: <client-socket>,
    required-init-keyword: socket:;
  constant slot %client-address :: <byte-string>,
    required-init-keyword: client-address:;
  // Determines which buffer of the access log is used.
  constant slot %shard-number :: <integer>,
    required-init-keyword: shard-number:;
  slot %phase :: <connection-phase> = #"idle";
  // The request and response, and the buffers they use, are reused for each request.
  slot %request :: <request>;
  slot %response :: <response>;
  // Set to #f while receiving or sending, and left that way if there's an error. After an
  // error there is no way to know where the next message starts. These also distinguish errors
  // in the connection from any other errors that a handler signals.
  slot %input-ok? :: <boolean> = #t;
  slot %output-ok? :: <boolean> = #t;
  // Whether the client may still be sending when the connection is closed.
  slot %linger? :: <boolean> = #f;
end class;

define method initialize (conn :: <connection>, #key) => ()
  next-method();
  conn.%request := make(<request>,
                        connection: conn,
                        head: make(<request-head>, limits: conn.%server.%limits));
  conn.%response := make(<response>, connection: conn);
end method;

define inline function unconsumed-bytes
    (buffer :: <socket-buffer>) => (nbytes :: <integer>)
  buffer.buffer-epos - buffer.buffer-bpos
end function;

// Receive at least one byte into `buffer`. Returns 0 if the client has closed its end.
define function receive-into
    (conn :: <connection>, buffer :: <socket-buffer>, timeout :: <timeout>)
 => (nbytes :: <integer>)
  if (buffer.unconsumed-bytes == 0)
    // Make the whole buffer available.
    buffer.buffer-bpos := 0;
    buffer.buffer-epos := 0;
  end;
  conn.%input-ok? := #f;
  let nbytes = receive-bytes(conn.%socket.socket-descriptor, buffer: buffer, timeout: timeout);
  conn.%input-ok? := #t;
  nbytes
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
      let next = min(epos, bpos + $maximum-send-bytes);
      send-bytes(conn.%socket, bytes, start: bpos, end: next, timeout: timeout);
      loop(next);
    end;
  end;
  conn.%output-ok? := #t;
end function;


// --------------------------------------------------------------------------------
// The request loop

// Serve requests until the connection should be closed. The caller closes it.
define function serve-connection (conn :: <connection>) => ()
  let sock = conn.%socket;
  if (instance?(sock, <tcp-client-socket>))
    // The last part of a response would otherwise be delayed until the client acknowledges
    // the part before it.
    socket-option(sock, $tcp-nodelay) := 1;
  end;
  iterate loop ()
    // The handler for errors is outside the loop over requests, so that establishing it isn't
    // part of the cost of a request.
    let err = block ()
                serve-requests(conn);
                #f
              exception (err :: <error>)
                err
              end;
    if (err & recover-from-error(conn, err))
      loop();
    end;
  end;
  if (conn.%linger?)
    drain-before-close(conn);
  end;
end function;

define function serve-requests (conn :: <connection>) => ()
  iterate loop ()
    if (read-request-head(conn))
      conn.%phase := #"handling";
      call-handler(conn.%server, conn.%request, conn.%response);
      if (finish-request(conn))
        loop();
      end;
    end;
  end;
end function;

// Returns #f if there isn't another request.
define function read-request-head (conn :: <connection>) => (request? :: <boolean>)
  let server = conn.%server;
  let request = conn.%request;
  let head = request.%head;
  let buffer = conn.%socket.socket-input-buffer;
  local
    method parse () => (parsed? :: <boolean>)
      let next = parse-head(head, buffer.buffer-data, buffer.buffer-bpos, buffer.buffer-epos);
      if (next)
        buffer.buffer-bpos := next;
        reset-request(request);
        reset-response(conn.%response);
        #t
      end
    end,
    // The deadline is for the whole head, so a client can't hold a connection by sending it
    // one byte at a time.
    method read-rest (deadline :: false-or(<integer>)) => (request? :: <boolean>)
      let timeout = deadline & max(0, deadline - monotonic-milliseconds()) / 1000.0d0;
      receive-into(conn, buffer, timeout) > 0
        & (parse() | read-rest(deadline))
    end;
  // There may already be data here if the client doesn't wait for each response.
  let data?
    = buffer.unconsumed-bytes > 0
        | begin
            conn.%phase := #"idle";
            // stop-server sets %stopping? and then looks for idle connections, repeatedly.
            ~server.%stopping?
              & receive-into(conn, buffer, server.%idle-timeout) > 0
          end;
  if (data?)
    conn.%phase := #"head";
    parse()
      | begin
          let timeout = server.%head-timeout;
          read-rest(timeout & monotonic-milliseconds() + ceiling(timeout * 1000))
        end
  end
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
        let status-error? = instance?(err, <http-status-error>) & ~response.%started?;
        if (~status-error?)
          report-error(conn.%server, "error in the handler for %s %s: %s",
                       conn.%request.request-method, conn.%request.request-path,
                       error-message(err));
        end;
        // If some of the response has been sent, the only way to tell the client that it isn't
        // complete is to close the connection without ending it.
        if (response.%started?)
          log-request(conn);
          #f
        else
          if (status-error?)
            set-error-response(response, err.http-status-error-status,
                               message: error-message(err));
          else
            set-error-response(response, $status-internal-server-error);
          end;
          finish-request(conn)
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

define function respond-to-input-error (conn :: <connection>, err :: <error>) => ()
  let status = select (err by instance?)
                 <http-parse-error> => err.http-parse-error-status;
                 <socket-timeout-error> => $status-request-timeout;
                 // The client has gone away.
                 otherwise => #f;
               end;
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
