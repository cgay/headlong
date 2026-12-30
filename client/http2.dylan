Module: http-client-internals
Synopsis: Connections that use HTTP/2 (RFC 9113), and requests on them


// Many requests can use the connection at once. Each has a stream, and the thread that makes the
// request sends it. A thread that belongs to the connection receives everything, and closes the
// connection when it has been idle for too long.
define sealed class <http2-client-connection> (<object>)
  constant slot %client :: <http-client>, required-init-keyword: client:;
  constant slot %pool :: <connection-pool>, required-init-keyword: pool:;
  constant slot %socket :: <tls-socket>, required-init-keyword: socket:;
  slot %session :: <http2-session>;
  // Whether an earlier request used this connection.
  slot %reused? :: <boolean> = #f;
  // When something was last received, in milliseconds on the monotonic clock.
  slot %last-input :: <integer> = 0;

  // The rest are used with the client's lock.
  // When the last request ended, or the connection was opened.
  slot %last-activity :: <integer> = 0;
  // Whether new requests may use it. If so it's in the pool's list.
  slot %available? :: <boolean> = #f;
  // Whether the thread has finished. The socket is closed when the last request has too.
  slot %input-ended? :: <boolean> = #f;
end class;

// One request, and its response.
define sealed class <http2-exchange> (<object>)
  constant slot %connection :: <http2-client-connection>, required-init-keyword: connection:;
  constant slot %stream :: <http2-stream>, required-init-keyword: stream:;
  constant slot %reused? :: <boolean>, required-init-keyword: reused?:;
  // When the request started, in milliseconds on the monotonic clock.
  constant slot %start :: <integer>, required-init-keyword: start:;
end class;


// --------------------------------------------------------------------------------
// Connections

// While output has to wait for space, look again this often, in seconds.
define constant $output-retry-interval :: <real> = 0.02d0;

// Start using HTTP/2 on a new connection, and return an exchange for the first request.
define function start-http2
    (client :: <http-client>, pool :: <connection-pool>, sock :: <tls-socket>)
 => (exchange :: <http2-exchange>)
  let conn = make(<http2-client-connection>, client: client, pool: pool, socket: sock);
  let now = monotonic-milliseconds();
  conn.%last-activity := now;
  conn.%last-input := now;
  // This timeout is for the connection, so it can't be from the request.
  let timeout = client.%read-timeout;
  conn.%session
    := make(<http2-session>,
            send: method (bytes, bpos, epos)
                    send-bytes(sock, bytes, start: bpos, end: epos, timeout: timeout);
                  end,
            maximum-head-bytes: client.%limits.http-limits-head-bytes);
  let started? = #f;
  block ()
    start-session(conn.%session);
    // Nothing else can use the connection yet, so there's always a stream.
    let exchange = start-exchange(conn, now);
    make(<thread>, name: "HTTP/2 client", function: curry(run-http2-reader, conn));
    started? := #t;
    with-lock (client.%lock)
      if (~client.%closed? & ~conn.%input-ended?)
        conn.%available? := #t;
        pool.%shared := pair(conn, pool.%shared);
      end;
    end;
    exchange
  cleanup
    if (~started?)
      close-socket(conn);
    end;
  end
end function;

// Return an exchange for a new request, or #f if the connection can't have any more. The client's
// lock must be held, unless the connection is new.
define function start-exchange
    (conn :: <http2-client-connection>, now :: <integer>)
 => (exchange :: false-or(<http2-exchange>))
  let session = conn.%session;
  let stream = open-stream(session);
  if (stream)
    let reused? = conn.%reused?;
    conn.%reused? := #t;
    make(<http2-exchange>, connection: conn, stream: stream, reused?: reused?, start: now)
  end
end function;

// Find a connection that a new request can share. The client's lock must be held.
define function share-connection
    (client :: <http-client>, pool :: <connection-pool>)
 => (exchange :: false-or(<http2-exchange>))
  let now = monotonic-milliseconds();
  iterate loop (conns :: <list> = pool.%shared)
    if (conns ~== #())
      let conn :: <http2-client-connection> = conns.head;
      if (conn.%session.http2-session-closing? | expired?(conn, now))
        retire-connection(conn);
        loop(conns.tail)
      else
        start-exchange(conn, now) | loop(conns.tail)
      end
    end
  end
end function;

// Whether a connection has been idle for too long. The client's lock must be held.
define function expired?
    (conn :: <http2-client-connection>, now :: <integer>) => (expired? :: <boolean>)
  conn.%session.http2-session-active-count == 0
    & now >= conn.%last-activity + ceiling(conn.%client.%idle-timeout * 1000)
end function;

// Don't use the connection for any more requests, and close it when there are none. The client's
// lock must be held.
define function retire-connection (conn :: <http2-client-connection>) => ()
  if (conn.%available?)
    conn.%available? := #f;
    conn.%pool.%shared := remove(conn.%pool.%shared, conn);
  end;
  if (conn.%session.http2-session-active-count == 0 & ~conn.%input-ended?)
    // This wakes the thread, which does the rest. It waits for the descriptor when it isn't using
    // OpenSSL, which would send the server an alert.
    block ()
      shutdown(conn.%socket.socket-descriptor, #"input");
    exception (<socket-error>)
      #f
    end;
  end;
end function;

define function stop-sharing (conn :: <http2-client-connection>) => ()
  with-lock (conn.%client.%lock)
    retire-connection(conn);
  end;
end function;

// The function that the connection's thread calls.
define function run-http2-reader (conn :: <http2-client-connection>) => ()
  let client = conn.%client;
  let session = conn.%session;
  let err = block ()
              read-http2(conn);
              #f
            exception (err :: <error>)
              err
            end;
  if (instance?(err, <http2-error>))
    close-session(session, err.http2-error-code);
  else
    close-session(session, $http2-no-error);
  end;
  flush-quietly(conn);
  // Responses that are complete can still be read.
  fail-session(session);
  let close? = with-lock (client.%lock)
                 conn.%input-ended? := #t;
                 retire-connection(conn);
                 session.http2-session-active-count == 0
               end;
  if (close?)
    close-http2-connection(conn);
  end;
end function;

define function flush-quietly (conn :: <http2-client-connection>) => ()
  block ()
    flush-session(conn.%session);
  exception (<socket-error>)
    #f                          // The thread that receives finds out too.
  end;
end function;

// Receive until the connection ends or isn't needed.
define function read-http2 (conn :: <http2-client-connection>) => ()
  let client = conn.%client;
  let sock = conn.%socket;
  let session = conn.%session;
  let buffer = sock.socket-input-buffer;
  let idle-milliseconds = ceiling(client.%idle-timeout * 1000);
  iterate loop ()
    // This thread must not wait to send, because the server may be waiting for it to receive.
    let blocked? = session-output-waiting?(session)
                     & begin
                         let (_, ready?) = wait-for-socket(sock.socket-descriptor,
                                                           input?: #f, output?: #t, timeout: 0);
                         if (ready?)
                           flush-session(session);
                         end;
                         ~ready?
                       end;
    // Do this before using OpenSSL, because the connection may just have been retired.
    let (continue?, remaining)
      = if (session.http2-session-active-count > 0)
          // It can't be retired yet. This is the usual case, so avoid the lock.
          values(#t, idle-milliseconds)
        else
          with-lock (client.%lock)
            let idle? = session.http2-session-active-count == 0;
            let now = monotonic-milliseconds();
            if (idle? & (~conn.%available? | session.http2-session-closing? | expired?(conn, now)))
              // Nothing can start a request after this.
              retire-connection(conn);
              values(#f, 0)
            else
              values(#t,
                     if (idle?)
                       conn.%last-activity + idle-milliseconds - now
                     else
                       idle-milliseconds
                     end)
            end
          end
        end;
    if (continue?)
      let timeout = max(remaining, 1) / 1000.0d0;
      let timeout = if (blocked?) min(timeout, $output-retry-interval) else timeout end;
      if (~input-waiting?(sock))
        // After this, look at the state of the connection again before receiving.
        wait-for-socket(sock.socket-descriptor, timeout: timeout);
        loop();
      elseif (receive-bytes(sock, timeout: client.%read-timeout) > 0)
        conn.%last-input := monotonic-milliseconds();
        buffer.buffer-bpos
          := process-session-input(session, buffer.buffer-data, buffer.buffer-bpos,
                                   buffer.buffer-epos);
        loop();
      end;
    end;
  end iterate;
end function;

// Whether receiving would return at once, because there is input or it has ended.
define function input-waiting? (sock :: <tls-socket>) => (waiting? :: <boolean>)
  let buffer = sock.socket-input-buffer;
  if (buffer.buffer-bpos == buffer.buffer-epos)
    buffer.buffer-bpos := 0;
    buffer.buffer-epos := 0;
    wait-for-socket(sock, timeout: 0)
  else
    // For a socket, part of a frame that is already in the buffer counts too. Look past it.
    let bpos = buffer.buffer-bpos;
    buffer.buffer-bpos := buffer.buffer-epos;
    block ()
      wait-for-socket(sock, timeout: 0)
    cleanup
      buffer.buffer-bpos := bpos;
    end
  end
end function;

define function close-http2-connection (conn :: <http2-client-connection>) => ()
  close-socket(conn);
  forget-connection(conn.%client, conn.%pool);
end function;

// Finish with a request. If it isn't complete, tell the server not to continue.
define function finish-exchange (exchange :: <http2-exchange>) => ()
  let conn = exchange.%connection;
  let client = conn.%client;
  let session = conn.%session;
  let close? = with-lock (client.%lock)
                 let idle? = release-stream(exchange.%stream, $http2-cancel) == 0;
                 conn.%last-activity := monotonic-milliseconds();
                 if (idle? & (~conn.%available? | session.http2-session-closing?))
                   retire-connection(conn);
                 end;
                 idle? & conn.%input-ended?
               end;
  flush-quietly(conn);
  if (close?)
    close-http2-connection(conn);
  else
    release-all(client.%changed);
  end;
end function;


// --------------------------------------------------------------------------------
// Requests

// Signal the same errors as with HTTP/1.1.
define function stream-failed
    (exchange :: <http2-exchange>, err :: <error>) => (will-never-return :: <bottom>)
  if (instance?(err, <http2-stream-error>))
    error(make(<incomplete-response-error>,
               format-string: "can't receive the response: %s", format-arguments: list(err)));
  else
    let conn = exchange.%connection;
    if (instance?(err, <socket-timeout-error>) & conn.%last-input < exchange.%start)
      // Maybe the server isn't there any more, so don't let other requests try too.
      stop-sharing(conn);
    end;
    error(err);
  end;
end function;

// Call `fn`, and handle errors after it has returned.
define macro with-http2-errors
  { with-http2-errors (?exchange:expression) ?:body end }
    => { let (value, err) = block ()
                              values(begin ?body end, #f)
                            exception (e :: <error>)
                              values(#f, e)
                            end;
         if (err)
           stream-failed(?exchange, err);
         end;
         value }
end macro;

// Send a request and receive the head of the response. Returns #f if the request can be sent
// again.
define function http2-response
    (client :: <http-client>, exchange :: <http2-exchange>, request :: <client-request>,
     timeouts :: <timeouts>, idempotent? :: <boolean>)
 => (response :: false-or(<client-response>))
  let stream = exchange.%stream;
  let repeatable? = ~instance?(request.%body, <stream>);
  let response = #f;
  block ()
    let (fields, err)
      = block ()
          send-http2-request(client, exchange, request, timeouts);
          values(read-stream-fields(stream, timeout: limit-timeout(timeouts, timeouts.%read)), #f)
        exception (err :: type-union(<http2-stream-error>, <socket-error>))
          values(#f, err)
        end;
    if (~err)
      if (~fields)
        error(make(<http-parse-error>,
                   status: $status-request-header-fields-too-large,
                   format-string: "the header fields of the response are too large"));
      end;
      response := make-http2-response(client, exchange, timeouts, request, fields);
    elseif (repeatable?
              & ~http2-stream-fields-received?(stream)
              & ~instance?(err, <socket-timeout-error>)
              & (http2-refusal?(err)
                   // The server may have closed an idle connection.
                   | (idempotent? & exchange.%reused?
                        & exchange.%connection.%last-input <= exchange.%start)))
      if (~http2-refusal?(err))
        // The thread that receives may not have noticed yet.
        stop-sharing(exchange.%connection);
      end;
      #f                        // Try again.
    else
      stream-failed(exchange, err);
    end;
  cleanup
    if (~response)
      finish-exchange(exchange);
    end;
  end;
  response
end function;

define function http2-refusal? (err :: <error>) => (refusal? :: <boolean>)
  instance?(err, <http2-stream-error>) & err.http2-stream-refused?
end function;

// These are about the connection, so they aren't allowed in HTTP/2 (section 8.2.2), or are sent in
// another way.
define constant $omitted-headers :: <simple-object-vector>
  = vector("Host", "Keep-Alive", "Proxy-Connection", "Upgrade", "TE", "HTTP2-Settings");

define function put-http2-fields
    (put :: <function>, client :: <http-client>, request :: <client-request>) => ()
  let headers = request.%headers;
  let body = request.%body;
  let url = request.%url;
  put(":method", request.%method);
  put(":scheme", url.%scheme);
  put(":authority", find-header(headers, "Host") | url.url-authority);
  put(":path", url.%target);
  if (client.%user-agent & ~has-header?(headers, "User-Agent"))
    put("user-agent", client.%user-agent);
  end;
  for (i :: <integer> from 0 below headers.size by 2)
    let name = headers[i];
    if (~any?(curry(string-equal-ic?, name), $omitted-headers))
      put(as-lowercase(name), strip(headers[i + 1]));
    end;
  end;
  if (needs-content-length?(request))
    put("content-length", integer-to-string(body.size));
  end;
end function;

// Send a request, or as much of it as the server wants. If there is a problem but a response has
// arrived, that is what matters.
define function send-http2-request
    (client :: <http-client>, exchange :: <http2-exchange>, request :: <client-request>,
     timeouts :: <timeouts>)
 => ()
  let stream = exchange.%stream;
  let body = request.%body;
  let small? = instance?(body, <bytes>) & body.size <= $small-body-bytes;
  local
    method send (put-fields, bytes :: <bytes>, bpos :: <integer>, epos :: <integer>, end?) => ()
      write-stream(stream, put-fields, bytes, bpos, epos, end?,
                   timeout: limit-timeout(timeouts, timeouts.%read));
    end,
    // The server may respond with an error before the end of the body.
    method continue? () => (continue? :: <boolean>)
      ~http2-stream-fields-received?(stream)
        | begin
            let fields = read-stream-fields(stream);
            fields & fields.size > 1 & fields[1] < "400"
          end
    end,
    method send-body () => ()
      if (instance?(body, <stream>))
        iterate loop ()
          let piece = read-piece(body);
          let last? = empty?(piece);
          send(#f, piece, 0, piece.size, last?);
          if (~last? & continue?())
            loop();
          end;
        end;
      else
        iterate loop (bpos :: <integer> = 0)
          let epos = min(bpos + $piece-bytes, body.size);
          send(#f, body, bpos, epos, epos == body.size);
          if (epos < body.size & continue?())
            loop(epos);
          end;
        end;
      end;
    end;
  let put-fields = rcurry(put-http2-fields, client, request);
  if (small?)
    send(put-fields, body, 0, body.size, #t);
  else
    send(put-fields, "", 0, 0, #f);
    let err = block ()
                send-body();
                #f
              exception (err :: type-union(<http2-stream-error>, <socket-error>))
                err
              end;
    if (err & ~http2-stream-fields-received?(stream))
      error(err);
    end;
  end;
end function;


// --------------------------------------------------------------------------------
// Responses

define function invalid-response () => (will-never-return :: <bottom>)
  error(make(<http-parse-error>,
             status: $status-bad-gateway,
             format-string: "the response isn't valid HTTP/2"))
end function;

// Parse fields as they would be in HTTP/1.1, so that the same checks and limits apply. `start` is
// the index of the first that isn't a pseudo-header field.
define function parse-http2-fields
    (client :: <http-client>, status :: <byte-string>, fields :: <sequence>, start :: <integer>)
 => (head :: <response-head>)
  // Each field needs four more bytes, and the rest is for the first line and the last.
  let nbytes :: <integer> = 24;
  for (i :: <integer> from start below fields.size)
    let string :: <byte-string> = fields[i];
    nbytes := nbytes + string.size + 2;
  end;
  let text = make(<byte-buffer>, size: nbytes);
  put-string(text, "HTTP/1.1 ");
  put-string(text, status);
  put-string(text, " \r\n");
  for (i :: <integer> from start below fields.size by 2)
    if (~valid-http2-field?(fields[i], fields[i + 1]))
      invalid-response();
    end;
    put-string(text, fields[i]);
    put-string(text, ": ");
    put-string(text, fields[i + 1]);
    put-string(text, "\r\n");
  end;
  put-string(text, "\r\n");
  let head = make(<response-head>, limits: client.%limits);
  if (~parse-head(head, text.byte-buffer-bytes, 0, text.byte-buffer-count))
    invalid-response();
  end;
  head
end function;

define function make-http2-response
    (client :: <http-client>, exchange :: <http2-exchange>, timeouts :: <timeouts>,
     request :: <client-request>, fields :: <sequence>)
 => (response :: <client-response>)
  if (fields.size < 2 | fields[0] ~= ":status" | fields[1].size ~== 3
        | ~every?(method (char) char >= '0' & char <= '9' end, fields[1]))
    invalid-response();
  end;
  let head = parse-http2-fields(client, fields[1], fields, 2);
  let (framing, content-length) = response-body-framing(head, request.%method);
  if (content-length & ~expect-stream-bytes(exchange.%stream, content-length))
    invalid-response();
  end;
  let none? = framing == #"none" | content-length == 0;
  let response = make(<client-response>,
                      client: client,
                      timeouts: timeouts,
                      url: request.%url,
                      status: head.response-head-status,
                      reason: "",
                      fields: head.message-head-fields, // Nothing else uses this head.
                      connection: exchange,
                      reusable?: #t,
                      framing: if (none?) #"none" else #"http2" end);
  if (none?)
    response.%body-finished? := #t;
    finish-with-connection(response);
  end;
  response
end function;

// What find-piece does for HTTP/2.
define function find-http2-piece
    (response :: <client-response>, exchange :: <http2-exchange>) => ()
  let stream = exchange.%stream;
  let data = with-http2-errors (exchange)
               let timeouts = response.%timeouts;
               let (data, bpos, epos, last?)
                 = read-stream(stream, timeout: limit-timeout(timeouts, timeouts.%read));
               response.%bpos := bpos;
               response.%epos := epos;
               response.%body-finished? := last?;
               data
             end;
  response.%data := data;
  count-body-bytes(response, response.%epos - response.%bpos);
  if (response.%body-finished?)
    let trailers = stream.http2-stream-trailers;
    if (~empty?(trailers))
      let head = parse-http2-fields(response.%client, "200", trailers, 0);
      response.%trailers := head.message-head-fields;
    end;
  end;
end function;
