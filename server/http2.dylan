Module: http-server-internals
Synopsis: Serving requests on connections that use HTTP/2 (RFC 9113)

// The http2 library knows about frames and streams. This turns streams into requests.
//
// Whenever there is input on a connection, a thread from a separate pool reads it, and gives each
// request to a worker. That thread never waits for the client or for a worker, so even if all the
// workers are waiting for clients to accept data, or to send it, they find out when that happens.


// The threads that read are only ever busy, not waiting, so there's no use for many more of them
// than processors.
define constant $maximum-http2-readers :: <integer> = 16;

define constant $maximum-http2-streams :: <integer> = 100;

// One connection can use only this part of the workers at once. Its other requests wait.
define constant $http2-worker-fraction :: <integer> = 4;

// What a <connection> needs in addition for HTTP/2.
define sealed class <http2-connection> (<object>)
  constant slot %connection :: <connection>,
    required-init-keyword: connection:;
  slot %session :: <http2-session>;
  constant slot %maximum-running :: <integer>,
    required-init-keyword: maximum-running:;

  // The lock is for the slots below, and for the connection's %phase.
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %running-count :: <integer> = 0;
  // Exchanges that wait for others to finish.
  constant slot %pending :: <deque> = make(<deque>);
  // Exchanges to use again.
  slot %free :: <list> = #();
  // When the last response was finished, in milliseconds.
  slot %last-activity :: <integer> = monotonic-milliseconds();
  // Whether there will be no more input. The connection is closed after the last response.
  slot %input-ended? :: <boolean> = #f;
  slot %closed? :: <boolean> = #f;
end class;

// A request and response on one stream.
define sealed class <http2-exchange> (<exchange>)
  constant slot %connection :: <connection>,
    required-init-keyword: connection:;
  slot %stream :: <http2-stream>;
  // The head of the request in the form that HTTP/1.1 would have it.
  constant slot %head-text :: <byte-buffer> = make(<byte-buffer>);
  // If the request can't be given to a handler, the status code to respond with.
  slot %error-status :: false-or(<integer>) = #f;
  slot %received-count :: <integer> = 0;
end class;

define inline function http2? (response :: <response>) => (http2? :: <boolean>)
  instance?(response.%connection, <http2-exchange>)
end function;


// --------------------------------------------------------------------------------
// Connections

// Called by a worker after starting TLS.
define function start-http2 (conn :: <connection>) => ()
  let server = conn.%server;
  let maximum-running = max(1, floor/(server.%maximum-workers, $http2-worker-fraction));
  let http2 = make(<http2-connection>, connection: conn, maximum-running: maximum-running);
  let timeout = server.%response-timeout;
  http2.%session
    := make(<http2-session>,
            send: method (bytes, bpos, epos)
                    send-bytes(conn.%socket, bytes, start: bpos, end: epos, timeout: timeout);
                  end,
            receive-request: curry(receive-http2-request, http2),
            maximum-streams: $maximum-http2-streams,
            maximum-head-bytes: server.%limits.http-limits-head-bytes);
  start-session(http2.%session);
  conn.%http2 := http2;
end function;

// Have a thread read what has been received.
define function continue-http2 (conn :: <connection>) => ()
  continue-connection(conn.%server, conn);
end function;

// The function that threads for reading call.
define function run-http2-reader (conn :: <connection>) => ()
  let http2 = conn.%http2;
  let session = http2.%session;
  // Handle errors only after leaving the block, because locks may be held until then.
  let (next, err) = block ()
                      values(read-http2(conn, http2), #f)
                    exception (err :: <error>)
                      values(#"close", err)
                    end;
  select (err by instance?)
    singleton(#f) =>
      if (next == #"wait" & add-to-poller(conn.%server.%poller, conn))
        // Another thread may already be using it.
        next := #f;
      else
        close-session(session, $http2-no-error);
      end;
    <socket-error> =>
      fail-session(session);    // The client has gone away.
    <http2-error> =>
      report-problem(conn.%server, $debug-level, "HTTP/2 error from %s: %s",
                     conn.%client-address, error-message(err));
      close-session(session, err.http2-error-code);
      conn.%linger? := #t;
    otherwise =>
      report-error(conn.%server, "error serving a connection: %s", error-message(err));
      close-session(session, $http2-internal-error);
      conn.%linger? := #t;
  end select;
  if (next)
    end-http2-input(conn);
  end;
end function;

// Read until there is no more input, or the connection should be closed.
define function read-http2
    (conn :: <connection>, http2 :: <http2-connection>) => (next :: <next-step>)
  let session = http2.%session;
  let buffer = conn.%socket.socket-input-buffer;
  iterate loop ()
    buffer.buffer-bpos
      := process-session-input(session, buffer.buffer-data, buffer.buffer-bpos,
                               buffer.buffer-epos);
    flush-from-reader(conn, session);
    let idle? = set-http2-deadline(conn, http2);
    if (idle? & (conn.%server.%stopping? | session.http2-session-closing?))
      #"close"
    else
      let nbytes = receive-briefly(conn, buffer);
      if (nbytes)
        if (nbytes > 0) loop() else #"close" end
      elseif (idle? & conn.%deadline & monotonic-milliseconds() >= conn.%deadline)
        #"close"
      else
        #"wait"
      end
    end
  end
end function;

// Set the time when the poller should return the connection even if there is no input. Returns
// whether there are no requests. Only they keep a connection open, so it doesn't help to send
// anything else.
define function set-http2-deadline
    (conn :: <connection>, http2 :: <http2-connection>) => (idle? :: <boolean>)
  let timeout = conn.%server.%idle-timeout;
  with-lock (http2.%lock)
    let idle? = conn.%phase == #"idle";
    let start = if (idle?) http2.%last-activity else monotonic-milliseconds() end;
    conn.%deadline := timeout & start + ceiling(timeout * 1000);
    idle?
  end
end function;

// Send replies, but let a worker do it if that might take time.
define function flush-from-reader (conn :: <connection>, session :: <http2-session>) => ()
  if (session-output-waiting?(session))
    let (_, ready?) = wait-for-socket(conn.%socket.socket-descriptor,
                                      input?: #f, output?: #t, timeout: 0);
    if (ready?)
      flush-session(session);
    else
      add-work(conn.%server.%workers, curry(flush-quietly, session));
    end;
  end;
end function;

define function flush-quietly (session :: <http2-session>) => ()
  block ()
    flush-session(session);
  exception (<socket-error>)
    #f                          // The reader finds out too.
  end;
end function;

// Finish with a connection after the last input, and close it when all the requests have been
// handled. This may have to wait to send, so a worker does it.
define function end-http2-input (conn :: <connection>) => ()
  let http2 = conn.%http2;
  let session = http2.%session;
  local method finish ()
          flush-quietly(session);
          if (conn.%linger?)
            fail-session(session);
            drain-before-close(conn);
          end;
          let close? = with-lock (http2.%lock)
                         http2.%input-ended? := #t;
                         close-now?(http2)
                       end;
          if (close?)
            close-connection(conn);
          end;
        end;
  end-session-input(session);
  block ()
    add-work(conn.%server.%workers, finish);
  exception (<error>)
    finish();                   // It couldn't start a thread.
  end;
end function;

// Whether the caller should close the connection. The lock must be held.
define function close-now? (http2 :: <http2-connection>) => (close? :: <boolean>)
  if (http2.%input-ended? & ~http2.%closed? & http2.%connection.%phase == #"idle")
    http2.%closed? := #t
  end
end function;


// --------------------------------------------------------------------------------
// Requests

// Called by the reader for each new stream.
define function receive-http2-request
    (http2 :: <http2-connection>, stream :: <http2-stream>, fields :: false-or(<sequence>)) => ()
  let conn = http2.%connection;
  let exchange = with-lock (http2.%lock)
                   conn.%phase := #"handling";
                   let free = http2.%free;
                   if (free ~== #())
                     http2.%free := free.tail;
                     free.head
                   end
                 end
                   | make(<http2-exchange>,
                          connection: conn, server: conn.%server,
                          client-address: conn.%client-address,
                          shard-number: conn.%shard-number);
  exchange.%stream := stream;
  if (prepare-http2-request(exchange, fields))
    let run? = with-lock (http2.%lock)
                 if (http2.%running-count < http2.%maximum-running)
                   http2.%running-count := http2.%running-count + 1;
                   #t
                 else
                   push-last(http2.%pending, exchange);
                   #f
                 end
               end;
    if (run?)
      start-http2-exchange(exchange);
    end;
  else
    // This is how to respond to a request that isn't valid HTTP/2 (section 8.1.1).
    reset-stream(stream, $http2-protocol-error);
    release-exchange(exchange, #f);
  end;
end function;

define function start-http2-exchange (exchange :: <http2-exchange>) => ()
  block ()
    add-work(exchange.%server.%workers, exchange);
  exception (err :: <error>)
    report-error(exchange.%server, "error starting a thread: %s", error-message(err));
    reset-stream(exchange.%stream, $http2-refused-stream);
    release-exchange(exchange, #t);
  end;
end function;

// Finish with an exchange. `running?` is whether it was counted as running. If so, start the next.
define function release-exchange (exchange :: <http2-exchange>, running? :: <boolean>) => ()
  let conn = exchange.%connection;
  let http2 :: <http2-connection> = conn.%http2;
  let next = #f;
  let close? = #f;
  with-lock (http2.%lock)
    if (release-stream(exchange.%stream) == 0)
      conn.%phase := #"idle";
      http2.%last-activity := monotonic-milliseconds();
      close? := close-now?(http2);
    end;
    if (running?)
      if (empty?(http2.%pending))
        http2.%running-count := http2.%running-count - 1;
      else
        next := pop(http2.%pending);
      end;
      // After an error the parser may still be in the middle of something.
      if (~exchange.%error-status)
        http2.%free := pair(exchange, http2.%free);
      end;
    end;
  end;
  if (next)
    start-http2-exchange(next);
  elseif (close?)
    close-connection(conn);
  end;
end function;

// The function that workers call.
define function run-http2-exchange (exchange :: <http2-exchange>) => ()
  block ()
    let request = exchange.%request;
    let response = exchange.%response;
    let err = block ()
                if (exchange.%error-status)
                  set-error-response(response, exchange.%error-status);
                else
                  call-handler(exchange.%server, request, response);
                end;
                finish-response(response);
                #f
              exception (err :: <error>)
                err
              end;
    if (err)
      recover-from-http2-error(exchange, err);
    end;
    log-request(exchange);
    // If the handler didn't read all of the body, the client needn't send the rest (section 8.1).
    reset-stream(exchange.%stream, $http2-no-error);
    flush-session(exchange.%connection.%http2.%session);
  exception (<socket-error>)
    #f                          // The client has gone away.
  exception (err :: <error>)
    report-error(exchange.%server, "error serving a request: %s", error-message(err));
  end;
  release-exchange(exchange, #t);
end function;

define function recover-from-http2-error
    (exchange :: <http2-exchange>, err :: <error>) => ()
  let response = exchange.%response;
  let respond? = if (exchange.%input-ok? & exchange.%output-ok?)
                   replace-response(exchange, err)
                 else
                   let status = input-error-status(err);
                   if (status & exchange.%output-ok? & ~response.%started?)
                     set-error-response(response, status);
                     #t
                   end
                 end;
  if (respond?)
    block ()
      finish-response(response);
    exception (<error>)
      respond? := #f;
    end;
  end;
  if (~respond?)
    reset-stream(exchange.%stream,
                 if (exchange.%output-ok?) $http2-internal-error else $http2-cancel end);
  end;
end function;

// These would say how the message is sent, which isn't allowed (section 8.2.2).
define constant $connection-fields :: <simple-object-vector>
  = vector("connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade");

// Set up the request, which includes parsing the same head as HTTP/1.1 would have, so that the
// same checks and limits apply. Returns #f if it isn't valid HTTP/2.
define function prepare-http2-request
    (exchange :: <http2-exchange>, fields :: false-or(<sequence>)) => (valid? :: <boolean>)
  let request = exchange.%request;
  let stream = exchange.%stream;
  let text = exchange.%head-text;
  exchange.%error-status := #f;
  exchange.%received-count := 0;
  exchange.%input-ok? := #t;
  exchange.%output-ok? := #t;
  reset-response(exchange.%response);
  reset-request-after-error(request);
  if (~fields)
    exchange.%error-status := $status-request-header-fields-too-large;
    #t
  else
    text.byte-buffer-count := 0;
    if (put-http1-head(text, fields))
      block ()
        parse-head(request.%head, text.byte-buffer-bytes, 0, text.byte-buffer-count);
        reset-request(request);
      exception (err :: <http-parse-error>)
        reset-request-after-error(request);
        exchange.%error-status := err.http-parse-error-status;
      end;
      let ended? = stream.http2-stream-ended?;
      if (exchange.%error-status)
        #t
      else
        let (framing, content-length) = request-body-framing(request.%head);
        request.%body-finished? := ended?;
        request.%continue-expected?
          := ~ended? & header-has-token?(request.%head.message-head-fields,
                                         "Expect", "100-continue");
        ~content-length | expect-stream-bytes(stream, content-length)
      end
    end
  end
end function;

// Write the head of a request as in HTTP/1.1. Returns #f if it isn't valid HTTP/2. The parser
// would accept some of what is checked here, such as a value that has another field after a line
// end.
define function put-http1-head
    (text :: <byte-buffer>, fields :: <sequence>) => (valid? :: <boolean>)
  let method-name = #f;
  let scheme = #f;
  let authority = #f;
  let path = #f;
  let host = #f;
  let cookies = #();
  let regular? = #f;            // Whether there has been a field that isn't a pseudo-header field.
  let regular = make(<stretchy-vector>);
  local
    method check-pseudo-field
        (name :: <byte-string>, value :: <byte-string>, invalid :: <function>)
      if (regular? | empty?(value) | member?(' ', value))
        invalid();
      end;
      local method check-new (old)
              if (old) invalid() end;
              value
            end;
      select (name by \=)
        ":method" => method-name := check-new(method-name);
        ":scheme" => scheme := check-new(scheme);
        ":authority" => authority := check-new(authority);
        ":path" => path := check-new(path);
        otherwise => invalid();
      end;
    end,
    method check-field (name :: <byte-string>, value :: <byte-string>, invalid :: <function>)
      regular? := #t;
      if (~valid-header-name?(name)
            | any?(method (char) char >= 'A' & char <= 'Z' end, name)
            | member?(name, $connection-fields, test: \=)
            | (name = "te" & ~string-equal-ic?(value, "trailers")))
        invalid();
      end;
      select (name by \=)
        "cookie" =>
          cookies := pair(value, cookies);
        "host" =>
          if (host) invalid() end;
          host := value;
        otherwise =>
          add!(regular, name);
          add!(regular, value);
      end;
    end;
  block (return)
    local method invalid () return(#f) end;
    for (i :: <integer> from 0 below fields.size by 2)
      let name :: <byte-string> = fields[i];
      let value :: <byte-string> = fields[i + 1];
      if (~valid-header-value?(value) | edge-blank?(value))
        invalid();
      end;
      if (~empty?(name) & name[0] == ':')
        check-pseudo-field(name, value, invalid);
      else
        check-field(name, value, invalid);
      end;
    end;
    if (~method-name | ~valid-header-name?(method-name)
          | (authority & host & ~string-equal-ic?(authority, host)))
      invalid();
    end;
    let target = if (method-name = "CONNECT")
                   if (scheme | path | ~authority) invalid() end;
                   authority
                 else
                   if (~scheme | ~path
                         | ~(path[0] == '/' | (path = "*" & method-name = "OPTIONS")))
                     invalid();
                   end;
                   path
                 end;
    local method put-field (name :: <byte-string>, value :: <byte-string>)
            put-string(text, name);
            put-string(text, ": ");
            put-string(text, value);
            put-string(text, "\r\n");
          end;
    put-string(text, method-name);
    put-string(text, " ");
    put-string(text, target);
    put-string(text, " HTTP/1.1\r\n");
    if (authority | host)
      put-field("host", authority | host);
    end;
    for (i :: <integer> from 0 below regular.size by 2)
      put-field(regular[i], regular[i + 1]);
    end;
    // They may be split to compress better (section 8.2.3).
    if (~empty?(cookies))
      put-field("cookie", join(reverse(cookies), "; "));
    end;
    put-string(text, "\r\n");
    #t
  end
end function;

define function edge-blank? (value :: <byte-string>) => (blank? :: <boolean>)
  local method blank? (char)
          char == ' ' | char == '\t'
        end;
  ~empty?(value) & (blank?(value.first) | blank?(value.last))
end function;

define constant $no-bytes :: <byte-vector> = make(<byte-vector>, size: 0);

// What read-body-bytes does for HTTP/2.
define function read-http2-body
    (request :: <request>, exchange :: <http2-exchange>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  let stream = exchange.%stream;
  let server = exchange.%server;
  if (request.%body-finished?)
    values($no-bytes, 0, 0)
  else
    if (~exchange.%input-ok?)
      error(make(<incomplete-body-error>,
                 format-string: "can't read the request body after an earlier error"));
    end;
    if (request.%continue-expected?)
      request.%continue-expected? := #f;
      if (~exchange.%response.%started?)
        send-http2(exchange, method (put) put(":status", "100") end, "", 0, 0, #f);
      end;
    end;
    exchange.%input-ok? := #f;
    let (data, bpos, epos)
      = block ()
          read-stream(stream, timeout: server.%body-timeout)
        exception (err :: <http2-stream-error>)
          error(make(<incomplete-body-error>,
                     format-string: "the client didn't send all of the request body: %s",
                     format-arguments: list(err)));
        end;
    exchange.%input-ok? := #t;
    if (bpos == epos)
      request.%body-finished? := #t;
    end;
    exchange.%received-count := exchange.%received-count + (epos - bpos);
    let limit = server.%limits.http-limits-body-bytes;
    if (limit & exchange.%received-count > limit)
      http-status-error($status-content-too-large, "message body is larger than %d bytes", limit);
    end;
    values(data, bpos, epos)
  end
end function;


// --------------------------------------------------------------------------------
// Responses

define function send-http2
    (exchange :: <http2-exchange>, put-fields :: false-or(<function>), data :: <bytes>,
     bpos :: <integer>, epos :: <integer>, end? :: <boolean>)
 => ()
  exchange.%output-ok? := #f;
  write-stream(exchange.%stream, put-fields, data, bpos, epos, end?,
               timeout: exchange.%server.%response-timeout);
  exchange.%output-ok? := #t;
end function;

// Send what is in the body buffer, after the head if that hasn't been sent.
define function send-http2-part (response :: <response>, last? :: <boolean>) => ()
  let mode = response.%mode;
  let count = response.%body-count;
  let head? = mode == #"buffered";
  let body? = body-allowed?(response);
  let content-length = response.%content-length | (last? & count);
  response.%mode := case
                      last? => #"complete";
                      ~body? => #"no-body";
                      otherwise => #"fixed";
                    end;
  response.%body-count := 0;
  if (head? | body?)
    response.%started? := #t;
    if (body?)
      response.%sent-count := response.%sent-count + count;
    end;
    send-http2(response.%connection,
               head? & curry(put-http2-head, response, content-length),
               response.%body, 0, if (body?) count else 0 end, last? | ~body?);
  end;
end function;

// Send a whole response.
define function send-http2-response
    (response :: <response>, body :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  let nbytes = epos - bpos;
  let body? = body-allowed?(response);
  response.%mode := #"complete";
  response.%started? := #t;
  send-http2(response.%connection, curry(put-http2-head, response, nbytes),
             body, bpos, if (body?) epos else bpos end, #t);
  if (body?)
    response.%sent-count := nbytes;
  end;
end function;

// Call `put` with the name and value of each field. As for put-head, `content-length` is #f if it
// isn't known.
define function put-http2-head
    (response :: <response>, content-length :: false-or(<integer>), put :: <function>) => ()
  let status = response.%status;
  let headers = response.%headers;
  put(":status", integer-to-string(status));
  if (~find-response-header(response, "Date"))
    put("date", current-http-date());
  end;
  for (i :: <integer> from 0 below headers.size by 2)
    put(as-lowercase(headers[i]), headers[i + 1]);
  end;
  // See put-head.
  if (status == $status-reset-content)
    put("content-length", "0");
  elseif (content-length & status ~== $status-no-content & status ~== $status-not-modified)
    put("content-length", integer-to-string(content-length));
  end;
end function;
