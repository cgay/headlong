Module: http-server-test-suite

// The rules about frames are tested in http2-test-suite. Here the client uses functions from the
// http2 library for header blocks, but otherwise knows nothing about flow control or the state of
// streams.


define class <http2-client> (<object>)
  constant slot client-socket :: <client-socket>, required-init-keyword: socket:;
  constant slot client-encoder :: <hpack-encoder> = make(<hpack-encoder>);
  constant slot client-decoder :: <hpack-decoder> = make(<hpack-decoder>);
  slot client-next-id :: <integer> = 1;
  // Frames that were received while waiting for others.
  constant slot client-frames :: <deque> = make(<deque>);
end class;

define class <frame> (<object>)
  constant slot frame-type :: <integer>, required-init-keyword: type:;
  constant slot frame-flags :: <integer>, required-init-keyword: flags:;
  constant slot frame-id :: <integer>, required-init-keyword: id:;
  constant slot frame-payload :: <string>, required-init-keyword: payload:;
end class;

define constant $data = 0;
define constant $headers = 1;
define constant $rst-stream = 3;
define constant $settings = 4;
define constant $ping = 6;
define constant $goaway = 7;
define constant $window-update = 8;

define constant $end-stream = 1;
define constant $end-headers = 4;

define function integer-bytes (n :: <integer>, count :: <integer>) => (bytes :: <string>)
  let string = make(<byte-string>, size: count, fill: ' ');
  for (i from count - 1 to 0 by -1)
    string[i] := as(<character>, logand(n, 255));
    n := ash(n, -8);
  end;
  string
end function;

define function bytes-integer (bytes :: <string>) => (n :: <integer>)
  reduce(method (n, char) n * 256 + as(<integer>, char) end, 0, bytes)
end function;

define function send-frame
    (client :: <http2-client>, type :: <integer>, flags :: <integer>, id :: <integer>,
     payload :: <string>)
 => ()
  send-bytes(client.client-socket,
             concatenate(integer-bytes(payload.size, 3), integer-bytes(type, 1),
                         integer-bytes(flags, 1), integer-bytes(id, 4), payload));
end function;

define function receive-new-frame (client :: <http2-client>) => (frame :: <frame>)
  let head = receive-exactly(client.client-socket, 9);
  local method field (bpos, epos)
          bytes-integer(copy-sequence(head, start: bpos, end: epos))
        end;
  make(<frame>, type: field(3, 4), flags: field(4, 5), id: field(5, 9),
       payload: receive-exactly(client.client-socket, field(0, 3)))
end function;

// Return the next frame for which `test` returns true, and leave the others for later.
define function receive-frame
    (client :: <http2-client>, test :: <function>) => (frame :: <frame>)
  let frame = find-element(client.client-frames, test);
  if (frame)
    remove!(client.client-frames, frame);
    frame
  else
    iterate loop ()
      let frame = receive-new-frame(client);
      if (test(frame))
        frame
      else
        push-last(client.client-frames, frame);
        loop()
      end
    end
  end
end function;

define function receive-frame-of-type
    (client :: <http2-client>, type :: <integer>) => (frame :: <frame>)
  receive-frame(client, method (frame) frame.frame-type == type end)
end function;

// Start a stream and return its id. `fields` are in addition to the usual ones.
define function send-request
    (client :: <http2-client>, method-name :: <string>, path :: <string>, fields :: <sequence>,
     #key end? = #t)
 => (id :: <integer>)
  send-fields(client,
              concatenate(vector(":method", method-name, ":scheme", "https", ":authority", "a",
                                 ":path", path),
                          fields),
              end?: end?)
end function;

define function send-fields
    (client :: <http2-client>, fields :: <sequence>, #key end? = #t) => (id :: <integer>)
  let id = client.client-next-id;
  client.client-next-id := id + 2;
  let buffer = make(<byte-buffer>);
  start-header-block(client.client-encoder, buffer);
  for (i from 0 below fields.size by 2)
    put-header-field(client.client-encoder, buffer, fields[i], fields[i + 1]);
  end;
  send-frame(client, $headers, logior($end-headers, if (end?) $end-stream else 0 end), id,
             byte-buffer-string(buffer));
  id
end function;

define function receive-fields
    (client :: <http2-client>, id :: <integer>) => (headers :: <string-table>, end? :: <boolean>)
  let frame = receive-frame(client, method (frame)
                                      frame.frame-id == id & frame.frame-type ~== $window-update
                                    end);
  if (frame.frame-type ~== $headers | logand(frame.frame-flags, $end-headers) == 0)
    error("expected HEADERS, not a frame of type %d", frame.frame-type);
  end;
  let headers = make(<string-table>);
  let payload = map-as(<byte-vector>, curry(as, <integer>), frame.frame-payload);
  decode-header-block(client.client-decoder, payload, 0, payload.size,
                      method (name, value, sensitive?)
                        headers[name] := value;
                      end);
  values(headers, logand(frame.frame-flags, $end-stream) ~== 0)
end function;

// Receive the response on one stream. Responses must be received in the order they are sent,
// because of compression. `chunk-count` is the number of DATA frames that aren't empty.
define function receive-http2-reply
    (client :: <http2-client>, id :: <integer>) => (reply :: <reply>)
  let (headers, end?) = receive-fields(client, id);
  let parts = make(<stretchy-vector>);
  iterate loop (end? = end?)
    if (~end?)
      let frame = receive-frame(client, method (frame)
                                          frame.frame-id == id
                                            & frame.frame-type ~== $window-update
                                        end);
      if (frame.frame-type ~== $data)
        error("expected DATA, not a frame of type %d", frame.frame-type);
      end;
      let nbytes = frame.frame-payload.size;
      if (nbytes > 0)
        add!(parts, frame.frame-payload);
        block ()
          send-frame(client, $window-update, 0, 0, integer-bytes(nbytes, 4));
          send-frame(client, $window-update, 0, id, integer-bytes(nbytes, 4));
        exception (<socket-error>)
          #f                    // The server may have closed the connection after the response.
        end;
      end;
      loop(logand(frame.frame-flags, $end-stream) ~== 0);
    end;
  end;
  make(<reply>, status: string-to-integer(headers[":status"]), headers: headers,
       body: apply(concatenate, "", parts), chunk-count: parts.size)
end function;

define function http2-reply-to
    (client :: <http2-client>, path :: <string>, #rest fields) => (reply :: <reply>)
  receive-http2-reply(client, send-request(client, "GET", path, fields))
end function;

// Return the error code of the RST_STREAM frame for a stream, whatever comes before it.
define function receive-reset-code
    (client :: <http2-client>, id :: <integer>) => (code :: <integer>)
  bytes-integer(receive-frame(client, method (frame)
                                        frame.frame-type == $rst-stream & frame.frame-id == id
                                      end).frame-payload)
end function;

define function connect-with-http2
    (port :: <integer>, #key settings :: <string> = "") => (client :: <http2-client>)
  let sock = make(<tcp-client-socket>, address: "127.0.0.1", port: port, timeout: 10);
  let context = make(<tls-client-context>, verify?: #f, protocols: #("h2"));
  let client = make(<http2-client>, socket: start-tls(sock, context));
  assert-equal("h2", client.client-socket.tls-protocol);
  send-bytes(client.client-socket, "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n");
  send-frame(client, $settings, 0, 0, settings);
  client
end function;

// Start a server that uses HTTP/2, and call `fn` with its port.
define function call-with-http2-port
    (add-routes :: <function>, fn :: <function>, #rest options) => ()
  let context = server-context(protocols: #("h2", "http/1.1"));
  let listener = make(<tls-listener>, address: "127.0.0.1:0", context: context);
  // The tests are also run with TLS for everything, so that covers both values of http2-direct?:.
  let server = apply(make, <http-server>, listeners: list(listener),
                     concatenate(options, vector(http2-direct?: $tls?)));
  add-routes(server);
  start-server(server);
  block ()
    fn(server.http-server-ports[0]);
  cleanup
    stop-server(server, timeout: 5);
  end;
end function;

// The same, but call `fn` with a client.
define function call-with-http2
    (add-routes :: <function>, fn :: <function>, #rest options) => ()
  apply(call-with-http2-port, add-routes,
        method (port)
          let client = connect-with-http2(port);
          block ()
            fn(client);
          cleanup
            close(client.client-socket);
          end;
        end,
        options);
end function;

define test test-http2-request ()
  call-with-http2
    (method (server)
       add-hello(server);
       add-route(server, "/a/{b}",
                 method (request, response, #key b)
                   response-header(response, "X-Test") := "Value";
                   format(response, "%s %s %s %s %s %= %=", request.request-method,
                          request.request-path, b, request.request-host,
                          request-header(request, "User-Agent"), request.request-secure?,
                          parameter-value(request.request-cookies, "d"));
                 end);
     end,
     method (client)
       let reply = http2-reply-to(client, "/hello");
       assert-equal($status-ok, reply.reply-status);
       assert-equal("Hello, world!", reply.reply-body);
       assert-equal("text/plain", reply-header(reply, "content-type"));
       assert-equal("13", reply-header(reply, "content-length"));
       assert-true(reply-header(reply, "date"));
       assert-false(reply-header(reply, "connection"));
       let reply = http2-reply-to(client, "/a/c?q", "user-agent", "test", "cookie", "x=y",
                                  "cookie", "d=e");
       assert-equal("GET /a/c c a test #t \"e\"", reply.reply-body);
       assert-equal("Value", reply-header(reply, "x-test"));
     end);
end test;

// A client that doesn't know about HTTP/2 can still use the same port.
define test test-http2-is-optional ()
  call-with-http2-port
    (add-hello,
     method (port)
       let sock = make(<tcp-client-socket>, address: "127.0.0.1", port: port, timeout: 10);
       with-socket (sock = start-tls(sock, client-context(), host-name: "127.0.0.1"))
         send-bytes(sock, request-text("GET /hello"));
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
       end;
     end);
end test;

define test test-http2-bodies ()
  call-with-http2
    (method (server)
       add-echo(server);
       add-route(server, "/large",
                 method (request, response)
                   for (i from 0 below 50000)
                     format(response, "%d,", i);
                   end;
                 end);
       add-route(server, "/send",
                 method (request, response)
                   send-response(response, make(<byte-string>, size: 200000, fill: 's'));
                 end);
       add-route(server, "/empty", method (request, response) end);
       add-route(server, "/none", method (request, response)
                                    response-status(response) := $status-no-content;
                                  end);
       add-route(server, "/flush", method (request, response)
                                     write(response, "a");
                                     force-output(response);
                                     write(response, "b");
                                   end);
     end,
     method (client)
       let reply = http2-reply-to(client, "/large");
       assert-equal(288890, reply.reply-body.size);
       assert-false(reply-header(reply, "content-length"));
       assert-true(ends-with?(reply.reply-body, ",49998,49999,"));
       let reply = http2-reply-to(client, "/send");
       assert-equal(200000, reply.reply-body.size);
       assert-equal("200000", reply-header(reply, "content-length"));
       let reply = http2-reply-to(client, "/empty");
       assert-equal("", reply.reply-body);
       assert-equal("0", reply-header(reply, "content-length"));
       let reply = http2-reply-to(client, "/none");
       assert-equal($status-no-content, reply.reply-status);
       assert-false(reply-header(reply, "content-length"));
       let reply = http2-reply-to(client, "/flush");
       assert-equal("ab", reply.reply-body);
       assert-equal(2, reply.reply-chunk-count);
       // HEAD has the same fields but no body.
       for (path in #("/hello", "/send"), length in #("13", "200000"))
         let reply = receive-http2-reply(client, send-request(client, "HEAD", path, #[]));
         assert-equal("", reply.reply-body);
         assert-equal(length, reply-header(reply, "content-length"));
       end;
       // The server reads as fast as this sends, so there's no need to look at the windows.
       let id = send-request(client, "POST", "/echo", #["content-length", "6"], end?: #f);
       send-frame(client, $data, 0, id, "abc");
       send-frame(client, $data, $end-stream, id, "def");
       assert-equal("abcdef", receive-http2-reply(client, id).reply-body);
       let id = send-request(client, "POST", "/echo", #[], end?: #f);
       send-frame(client, $data, $end-stream, id, make(<byte-string>, size: 16384, fill: 'e'));
       assert-equal(16384, receive-http2-reply(client, id).reply-body.size);
     end);
end test;

// Large bodies in both directions, on several streams at once.
define test test-http2-large-upload ()
  call-with-http2
    (method (server)
       add-route(server, "/count",
                 method (request, response)
                   iterate loop (count = 0)
                     let (data, bpos, epos) = read-body-bytes(request);
                     if (bpos < epos)
                       loop(count + epos - bpos)
                     else
                       format(response, "%d", count)
                     end
                   end
                 end,
                 methods: #("POST"));
     end,
     method (client)
       let ids = map(method (i) send-request(client, "POST", "/count", #[], end?: #f) end,
                     range(from: 0, below: 3));
       let part = make(<byte-string>, size: 16384, fill: 'a');
       let window = 65535;
       let stream-windows = make(<table>);
       for (id in ids) stream-windows[id] := 65535 end;
       local method use-window (id)
               while (window < part.size | stream-windows[id] < part.size)
                 let frame = receive-frame-of-type(client, $window-update);
                 let count = bytes-integer(frame.frame-payload);
                 if (frame.frame-id == 0)
                   window := window + count;
                 else
                   stream-windows[frame.frame-id] := stream-windows[frame.frame-id] + count;
                 end;
               end;
               window := window - part.size;
               stream-windows[id] := stream-windows[id] - part.size;
             end;
       // The settings increase the windows of streams.
       receive-frame-of-type(client, $settings);
       for (id in ids) stream-windows[id] := 128 * 1024 end;
       for (i from 1 to 100)
         for (id in ids)
           use-window(id);
           send-frame(client, $data, if (i == 100) $end-stream else 0 end, id, part);
         end;
       end;
       // Any order is possible.
       let bodies = make(<stretchy-vector>);
       for (_ in ids)
         let next = receive-frame-of-type(client, $headers);
         push(client.client-frames, next);
         add!(bodies, receive-http2-reply(client, next.frame-id).reply-body);
       end;
       assert-equal(#["1638400", "1638400", "1638400"], as(<vector>, bodies));
     end);
end test;

define test test-http2-concurrent-requests ()
  let running = 0;
  let most = 0;
  let lock = make(<simple-lock>);
  call-with-http2
    (method (server)
       add-route(server, "/slow",
                 method (request, response)
                   with-lock (lock)
                     running := running + 1;
                     most := max(most, running);
                   end;
                   sleep(0.1);
                   with-lock (lock) running := running - 1 end;
                   write(response, "done");
                 end);
     end,
     method (client)
       let ids = map(method (i) send-request(client, "GET", "/slow", #[]) end,
                     range(from: 0, below: 12));
       for (_ in ids)
         let next = receive-frame-of-type(client, $headers);
         push(client.client-frames, next);
         assert-equal("done", receive-http2-reply(client, next.frame-id).reply-body);
       end;
       // A quarter of the workers.
       assert-equal(4, most);
     end,
     workers: 16,
     http2-direct?: #f);         // This would run one at a time.
end test;

define test test-http2-invalid-requests ()
  call-with-http2
    (add-hello,
     method (client)
       local method check-reset (description, #rest fields)
               let id = send-fields(client, fields);
               assert-equal($http2-protocol-error, receive-reset-code(client, id), description);
             end;
       let start = #[":method", "GET", ":scheme", "https", ":path", "/hello", ":authority", "a"];
       apply(check-reset, "no method", copy-sequence(start, start: 2));
       check-reset("no scheme", ":method", "GET", ":path", "/hello", ":authority", "a");
       check-reset("no path", ":method", "GET", ":scheme", "https", ":authority", "a");
       check-reset("empty path", ":method", "GET", ":scheme", "https", ":path", "");
       check-reset("relative path", ":method", "GET", ":scheme", "https", ":path", "hello");
       check-reset("space in path",
                   ":method", "GET", ":scheme", "https", ":path", "/hello HTTP/1.1");
       check-reset("line end in path",
                   ":method", "GET", ":scheme", "https", ":path", "/hello\r\nX: y");
       check-reset("invalid method",
                   ":method", "A:", ":scheme", "https", ":path", "/hello", ":authority", "a");
       check-reset("CONNECT with a path",
                   ":method", "CONNECT", ":path", "/hello", ":authority", "a");
       check-reset("pseudo-header field after another",
                   ":method", "GET", ":scheme", "https", "x", "y", ":path", "/hello");
       for (item in list(list("repeated method", ":method", "GET"),
                         list("unknown pseudo-header field", ":other", "a"),
                         list("field for a response", ":status", "200"),
                         list("uppercase name", "Name", "a"),
                         list("empty name", "", "a"),
                         list("space in name", "a b", "a"),
                         list("line end in value", "a", "b\r\nc: d"),
                         list("zero byte in value", "a", "b\0"),
                         list("value that ends with a space", "a", "b "),
                         list("Connection", "connection", "close"),
                         list("Transfer-Encoding", "transfer-encoding", "chunked"),
                         list("TE", "te", "gzip"),
                         list("different hosts", "host", "b"),
                         list("body that is missing", "content-length", "5")))
         apply(check-reset, item[0], concatenate(start, copy-sequence(item, start: 1)));
       end;
       // The connection is still usable, and this is all allowed.
       let reply = http2-reply-to(client, "/hello", "te", "trailers", "host", "a", "x", "",
                                  "content-length", "0");
       assert-equal("Hello, world!", reply.reply-body);
       // These are valid HTTP/2, so they get a response.
       let get = vector(":method", "GET", ":scheme", "https", ":path", "/hello");
       assert-equal($status-bad-request,
                    receive-http2-reply(client, send-fields(client, get)).reply-status,
                    "no host");
       assert-equal($status-not-found, http2-reply-to(client, "/other").reply-status);
       let long = make(<byte-string>, size: 9000, fill: 'a');
       assert-equal($status-uri-too-long,
                    http2-reply-to(client, concatenate("/", long)).reply-status);
       // This is small when it's compressed.
       let field = vector("a", make(<byte-string>, size: 3000, fill: 'a'));
       let reply = apply(http2-reply-to, client, "/hello",
                         apply(concatenate, map(always(field), range(from: 0, below: 25))));
       assert-equal($status-request-header-fields-too-large, reply.reply-status);
       assert-equal("Hello, world!", http2-reply-to(client, "/hello").reply-body);
     end);
end test;

define test test-http2-connection-error ()
  let frames = list(list($ping, 0, "short", $http2-frame-size-error),
                    list($window-update, 0, "\<7f>\<ff>\<ff>\<ff>", $http2-flow-control-error),
                    list($settings, 0, "\<00>\<02>\<00>\<00>\<00>\<02>",
                         $http2-protocol-error),
                    list($data, 9, "a", $http2-protocol-error));
  call-with-http2-port
    (add-hello,
     method (port)
       for (item in frames)
         let (type, id, payload, code) = apply(values, item);
         let client = connect-with-http2(port);
         http2-reply-to(client, "/hello");
         send-frame(client, type, 0, id, payload);
         let frame = receive-frame-of-type(client, $goaway);
         assert-equal(concatenate(integer-bytes(1, 4), integer-bytes(code, 4)),
                      frame.frame-payload);
         assert-true(closed-by-server?(client.client-socket));
         close(client.client-socket);
       end;
     end);
end test;

define test test-http2-handler-errors ()
  let log-target = make(<string-log-target>, stream: make(<string-stream>, direction: #"output"));
  call-with-http2
    (method (server)
       add-route(server, "/error", method (request, response)
                                     error("expected");
                                   end);
       add-route(server, "/late", method (request, response)
                                    write(response, "a");
                                    force-output(response);
                                    error("expected");
                                  end);
       add-route(server, "/status", method (request, response)
                                      http-status-error($status-conflict, "why");
                                    end);
       add-hello(server);
     end,
     method (client)
       assert-equal($status-internal-server-error,
                    http2-reply-to(client, "/error").reply-status);
       let id = send-request(client, "GET", "/late", #[]);
       assert-equal("200", receive-fields(client, id)[":status"]);
       assert-equal($http2-internal-error, receive-reset-code(client, id));
       let reply = http2-reply-to(client, "/status");
       assert-equal($status-conflict, reply.reply-status);
       assert-equal("409 Conflict\nwhy\n", reply.reply-body);
       assert-equal("Hello, world!", http2-reply-to(client, "/hello").reply-body);
     end,
     log: make(<log>, name: "test-http2-handler-errors", targets: list(log-target)));
  assert-true(find-substring(logged-text(log-target), "GET /late: expected"));
end test;

define test test-http2-body-errors ()
  let class = #f;
  call-with-http2
    (method (server)
       add-route(server, "/echo",
                 method (request, response)
                   block ()
                     echo(request, response);
                   exception (err :: <error>)
                     class := err.object-class;
                     error(err);
                   end;
                 end,
                 methods: #("POST"));
       add-route(server, "/ignore", hello, methods: #("POST"));
     end,
     method (client)
       let id = send-request(client, "POST", "/echo", #[], end?: #f);
       assert-equal($status-request-timeout, receive-http2-reply(client, id).reply-status,
                    "a body that doesn't arrive gives 408 error");
       let id = send-request(client, "POST", "/echo", #["content-length", "101"], end?: #f);
       assert-equal($status-content-too-large, receive-http2-reply(client, id).reply-status,
                    "content-length limit exceeded gives 413 error");
       let id = send-request(client, "POST", "/echo", #[], end?: #f);
       send-frame(client, $data, 0, id, make(<byte-string>, size: 101, fill: 'a'));
       assert-equal($status-content-too-large, receive-http2-reply(client, id).reply-status,
                    "body limit exceeded gives 413 error");
       // The server doesn't want the rest.
       let id = send-request(client, "POST", "/ignore", #[], end?: #f);
       assert-equal("Hello, world!", receive-http2-reply(client, id).reply-body);
       assert-equal($http2-no-error, receive-reset-code(client, id));
       // The client gives up.
       class := #f;
       let id = send-request(client, "POST", "/echo", #[], end?: #f);
       send-frame(client, $rst-stream, 0, id, integer-bytes($http2-cancel, 4));
       http2-reply-to(client, "/ignore");
       let count = 0;
       while (~class & count < 100)
         sleep(0.01);
         count := count + 1;
       end;
       assert-equal(<incomplete-body-error>, class);
     end,
     body-timeout: 0.2, limits: make(<http-limits>, body-bytes: 100));
end test;

define test test-http2-continue ()
  call-with-http2
    (add-echo,
     method (client)
       let id = send-request(client, "POST", "/echo", #["expect", "100-continue"], end?: #f);
       let (headers, end?) = receive-fields(client, id);
       assert-equal("100", headers[":status"]);
       assert-false(end?);
       send-frame(client, $data, $end-stream, id, "body");
       assert-equal("body", receive-http2-reply(client, id).reply-body);
     end);
end test;

// Return how long it takes to receive the reply to a PING during a request that takes half a
// second.
define function seconds-behind-slow-request (direct? :: <boolean>) => (seconds :: <real>)
  let seconds = #f;
  call-with-http2
    (method (server)
       add-hello(server);
       add-route(server, "/slow", method (request, response)
                                    sleep(0.5);
                                    write(response, "done");
                                  end);
     end,
     method (client)
       http2-reply-to(client, "/hello");
       let slow = send-request(client, "GET", "/slow", #[]);
       sleep(0.1);
       seconds := elapsed-seconds(method ()
                                    send-frame(client, $ping, 0, 0, "12345678");
                                    receive-frame-of-type(client, $ping);
                                  end);
       assert-equal("done", receive-http2-reply(client, slow).reply-body);
       assert-equal("Hello, world!", http2-reply-to(client, "/hello").reply-body);
     end,
     http2-direct?: direct?);
  seconds
end function;

// If the thread that reads also handles requests, nothing is read during a slow one.
define test test-http2-direct-slow-handler ()
  let seconds = seconds-behind-slow-request(#f);
  assert-true(seconds < 0.3, "without http2-direct?: a ping took %s seconds", seconds);
  let seconds = seconds-behind-slow-request(#t);
  assert-true(seconds > 0.3, "with http2-direct?: a ping took %s seconds", seconds);
end test;

// A thread that reads and also has to wait for a larger window lets another thread read.
// Otherwise the server would never find out about the window. There are more connections than
// threads that read.
define test test-http2-direct-windows ()
  call-with-http2-port
    (method (server)
       add-hello(server);
       add-route(server, "/large",
                 method (request, response)
                   send-response(response, make(<byte-string>, size: 100000, fill: 'a'));
                 end);
     end,
     method (port)
       // An initial window of 5 bytes
       let settings = concatenate(integer-bytes(4, 2), integer-bytes(5, 4));
       let clients = map(method (i) connect-with-http2(port, settings: settings) end,
                         range(from: 0, below: 20));
       for (path in #("/hello", "/large"), nbytes in #(13, 100000))
         let ids = map(method (client) send-request(client, "GET", path, #[]) end, clients);
         sleep(0.1);
         for (client in clients, id in ids)
           // Increase the window first, because with 5 bytes at a time this would be slow.
           send-frame(client, $window-update, 0, id, integer-bytes(100000, 4));
           assert-equal(nbytes, receive-http2-reply(client, id).reply-body.size);
         end;
       end;
       do(compose(close, client-socket), clients);
     end,
     http2-direct?: #t);
end test;

// Handlers that wait for clients, on every worker, don't stop the server from finding out when
// they can continue.
define test test-http2-busy-workers ()
  call-with-http2-port
    (method (server)
       add-route(server, "/large",
                 method (request, response)
                   send-response(response, make(<byte-string>, size: 100000, fill: 'a'));
                 end);
       add-echo(server);
     end,
     method (port)
       let clients = map(method (i) connect-with-http2(port) end, range(from: 0, below: 4));
       // The window is smaller than the response.
       let ids = map(method (client) send-request(client, "GET", "/large", #[]) end, clients);
       sleep(0.2);
       // Any two of them may have the workers.
       let sizes = make(<stretchy-vector>);
       let lock = make(<simple-lock>);
       local method receive-large (client, id)
               let nbytes = receive-http2-reply(client, id).reply-body.size;
               with-lock (lock) add!(sizes, nbytes) end;
             end;
       let threads = map(method (client, id)
                           make(<thread>, function: curry(receive-large, client, id))
                         end,
                         clients, ids);
       do(join-thread, threads);
       assert-equal(#[100000, 100000, 100000, 100000], as(<vector>, sizes));
       let ids = map(method (client)
                       send-request(client, "POST", "/echo", #[], end?: #f)
                     end,
                     clients);
       sleep(0.2);
       for (client in clients, id in ids)
         send-frame(client, $data, $end-stream, id, "body");
       end;
       for (client in clients, id in ids)
         assert-equal("body", receive-http2-reply(client, id).reply-body);
       end;
       do(compose(close, client-socket), clients);
     end,
     workers: 2);
end test;

define test test-http2-response-timeout ()
  call-with-http2
    (method (server)
       add-route(server, "/large",
                 method (request, response)
                   send-response(response, make(<byte-string>, size: 100000, fill: 'a'));
                 end);
       add-hello(server);
     end,
     method (client)
       let id = send-request(client, "GET", "/large", #[]);
       assert-equal($http2-cancel, receive-reset-code(client, id));
       send-frame(client, $window-update, 0, 0, integer-bytes(1000, 4));
       assert-equal("Hello, world!", http2-reply-to(client, "/hello").reply-body);
     end,
     response-timeout: 0.2);
end test;

define test test-http2-idle-timeout ()
  call-with-http2
    (method (server)
       add-route(server, "/slow", method (request, response)
                                    sleep(0.5);
                                    write(response, "done");
                                  end);
     end,
     method (client)
       // A request that takes longer than the timeout isn't affected.
       assert-equal("done", http2-reply-to(client, "/slow").reply-body);
       let seconds = elapsed-seconds(method ()
                                       let frame = receive-frame-of-type(client, $goaway);
                                       assert-equal(concatenate(integer-bytes(1, 4),
                                                                integer-bytes(0, 4)),
                                                    frame.frame-payload);
                                       assert-true(closed-by-server?(client.client-socket));
                                     end);
       assert-true(seconds > 0.1 & seconds < 2, "closed after %s seconds", seconds);
     end,
     idle-timeout: 0.2);
end test;

// Requests that have started are finished, and then the connection is closed.
define test test-http2-stop-server ()
  let started? = #f;
  let context = server-context(protocols: #("h2"));
  let server = make(<http-server>,
                    listeners: list(make(<tls-listener>,
                                         address: "127.0.0.1:0", context: context)));
  add-hello(server);
  add-route(server, "/slow", method (request, response)
                               started? := #t;
                               sleep(0.5);
                               write(response, "done");
                             end);
  start-server(server);
  let port = server.http-server-ports[0];
  let idle = connect-with-http2(port);
  let active = connect-with-http2(port);
  http2-reply-to(idle, "/hello");
  let id = send-request(active, "GET", "/slow", #[]);
  while (~started?)
    sleep(0.01);
  end;
  let stopper = make(<thread>, function: curry(stop-server, server));
  receive-frame-of-type(idle, $goaway);
  assert-equal("done", receive-http2-reply(active, id).reply-body);
  receive-frame-of-type(active, $goaway);
  assert-true(closed-by-server?(active.client-socket));
  let seconds = elapsed-seconds(curry(join-thread, stopper));
  assert-true(seconds < 2, "stopped after %s seconds", seconds);
  close(idle.client-socket);
  close(active.client-socket);
end test;

// While the server is stopping, a client gets a proper goodbye after its last response, even if a
// thread is waiting for more input just then.
define test test-http2-stop-after-responses ()
  let count = 12;
  let started? = make(<vector>, size: count, fill: #f);
  let finish? = make(<vector>, size: count, fill: #f);
  let context = server-context(protocols: #("h2"));
  let server = make(<http-server>,
                    listeners: list(make(<tls-listener>,
                                         address: "127.0.0.1:0", context: context)));
  for (i from 0 below count)
    add-route(server, format-to-string("/%d", i),
              method (request, response)
                started?[i] := #t;
                while (~finish?[i])
                  sleep(0.001);
                end;
                write(response, "done");
              end);
  end;
  start-server(server);
  let port = server.http-server-ports[0];
  let clients = make(<vector>, size: count);
  for (i from 0 below count)
    clients[i] := connect-with-http2(port);
    send-request(clients[i], "GET", format-to-string("/%d", i), #[]);
  end;
  while (~every?(identity, started?))
    sleep(0.001);
  end;
  let stopper = make(<thread>, function: curry(stop-server, server));
  sleep(0.15);
  // The server looks for idle connections every 100 ms, so finish them at different times.
  for (client in clients, i from 0)
    send-frame(client, $ping, 0, 0, "12345678");
    sleep(0.002);
    finish?[i] := #t;
    sleep(0.008);
  end;
  join-thread(stopper);
  for (client in clients)
    let types = make(<stretchy-vector>);
    while (~member?($goaway, types))
      add!(types, frame-type(receive-new-frame(client)));
    end;
    assert-true(member?($data, types));
    assert-true(closed-by-server?(client.client-socket));
    close(client.client-socket);
  end;
end test;

define test test-http2-access-log ()
  let stream = make(<string-stream>, direction: #"output");
  call-with-http2
    (add-hello,
     method (client)
       http2-reply-to(client, "/hello", "user-agent", "test");
     end,
     access-log: make(<access-log>, stream: stream));
  assert-true(find-substring(stream-contents(stream),
                             "\"GET /hello HTTP/2.0\" 200 13 \"-\" \"test\""));
end test;

// Clients that close connections at any time, or reset streams, don't break anything.
define test test-http2-abrupt-clients ()
  call-with-http2-port
    (method (server)
       add-echo(server);
       add-route(server, "/large",
                 method (request, response)
                   send-response(response, make(<byte-string>, size: 1000000, fill: 'a'));
                 end);
     end,
     method (port)
       local method run (index :: <integer>)
               for (i from 0 below 20)
                 let client = connect-with-http2(port);
                 for (j from 0 below 20)
                   let id = send-request(client, "GET", "/large", #[]);
                   if (even?(j + index))
                     send-frame(client, $rst-stream, 0, id, integer-bytes($http2-cancel, 4));
                   end;
                   send-request(client, "POST", "/echo", #[], end?: #f);
                 end;
                 close(client.client-socket, abort?: even?(i));
               end;
             end;
       let threads = map(method (i) make(<thread>, function: curry(run, i)) end,
                         range(from: 0, below: 5));
       do(join-thread, threads);
       let client = connect-with-http2(port);
       assert-equal("Hello, world!", http2-reply-to(client, "/hello").reply-body);
       close(client.client-socket);
     end);
end test;
