Module: http-server-test-suite


// Whether the server keeps a connection open after a request. Also checks that the response
// says so.
define function kept-open? (port :: <integer>, text :: <string>) => (open? :: <boolean>)
  with-socket (sock = connect-to(port))
    send-bytes(sock, text);
    let reply = receive-reply(sock);
    let connection = reply-header(reply, "connection");
    let open? = ~wait-for-socket(sock, timeout: 0.1) | ~closed-by-server?(sock);
    assert-equal(open?, connection ~= "close", "Connection: %s", connection);
    open?
  end
end function;

define test test-keep-alive ()
  call-with-server
    (add-hello,
     method (port)
       assert-true(kept-open?(port, request-text("GET /hello")));
       assert-true(kept-open?(port, request-text("GET /hello", "Connection: keep-alive")));
       assert-false(kept-open?(port, request-text("GET /hello", "Connection: close")));
       assert-false(kept-open?(port, request-text("GET /hello", "Connection: x, CLOSE")));
       assert-false(kept-open?(port, request-text("GET /hello", "Connection: x",
                                                  "Connection: close")));
       assert-false(kept-open?(port, lines("GET /hello HTTP/1.0", "")));
       assert-true(kept-open?(port, lines("GET /hello HTTP/1.0", "Connection: Keep-Alive",
                                          "")));
       // Errors that don't affect where the next request starts.
       assert-true(kept-open?(port, request-text("GET /missing")));
       assert-true(kept-open?(port, request-text("POST /hello")));
     end);
end test;

define test test-many-requests ()
  call-with-server
    (add-hello,
     method (port)
       with-socket (sock = connect-to(port))
         let count = 0;
         for (i from 0 below 200)
           send-bytes(sock, request-text("GET /hello"));
           if (receive-reply(sock).reply-body = "Hello, world!")
             count := count + 1;
           end;
         end;
         assert-equal(200, count);
       end;
     end);
end test;

define test test-pipelining ()
  call-with-server
    (add-hello,
     method (port)
       with-socket (sock = connect-to(port))
         // More than fits in the socket's buffer.
         let text = request-text("GET /hello");
         send-bytes(sock, apply(concatenate, "", make(<list>, size: 500, fill: text)));
         let count = 0;
         for (i from 0 below 500)
           if (receive-reply(sock).reply-body = "Hello, world!")
             count := count + 1;
           end;
         end;
         assert-equal(500, count);
       end;
     end);
end test;

define test test-invalid-request ()
  call-with-server
    (add-hello,
     method (port)
       local method verify (status, text, description)
               with-socket (sock = connect-to(port))
                 send-bytes(sock, text);
                 let reply = receive-reply(sock);
                 assert-equal(status, reply.reply-status, description);
                 assert-equal("close", reply-header(reply, "connection"));
                 assert-true(closed-by-server?(sock));
               end;
             end;
       verify($status-bad-request, lines("GET  / HTTP/1.1", "Host: a", ""),
              "invalid request line gives 400 error");
       verify($status-bad-request, lines("GET / HTTP/1.1", ""),
              "missing host gives 400 error");
       verify($status-http-version-not-supported, lines("GET / HTTP/2.0", "Host: a", ""),
              "unsupported version gives 505 error");
       verify($status-uri-too-long,
              request-text(concatenate("GET /", make(<byte-string>, size: 9000, fill: 'a'))),
              "request target limit exceeded gives 414 error");
       // This is more than the socket's buffer can hold, and the client is still sending when
       // the server finds the error.
       verify($status-request-header-fields-too-large,
              apply(request-text, "GET /",
                    make(<list>, size: 90,
                         fill: concatenate("A: ", make(<byte-string>, size: 1000, fill: 'a')))),
              "message head limit exceeded gives 431 error");
     end);
end test;

define test test-request-in-pieces ()
  call-with-server
    (add-hello,
     method (port)
       with-socket (sock = connect-to(port))
         socket-option(sock, $tcp-nodelay) := 1;
         let text = request-text("GET /hello");
         for (i from 0 below text.size)
           send-bytes(sock, text, start: i, end: i + 1);
           sleep(0.001);
         end;
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
       end;
     end);
end test;

// Return how long `fn` takes, in seconds.
define function elapsed-seconds (fn :: <function>) => (seconds :: <real>)
  let start = monotonic-milliseconds();
  fn();
  (monotonic-milliseconds() - start) / 1000.0d0
end function;

define test test-idle-timeout ()
  call-with-server
    (add-hello,
     method (port)
       with-socket (sock = connect-to(port))
         let seconds = elapsed-seconds(method ()
                                         assert-true(closed-by-server?(sock));
                                       end);
         assert-true(seconds > 0.25 & seconds < 5, "closed after %s seconds", seconds);
       end;
       with-socket (sock = connect-to(port))
         send-bytes(sock, request-text("GET /hello"));
         receive-reply(sock);
         assert-true(closed-by-server?(sock), "closed without a response when idle");
       end;
     end,
     idle-timeout: 0.3);
end test;

// The deadline is for the whole head, even though data keeps arriving.
define test test-head-timeout ()
  call-with-server
    (add-hello,
     method (port)
       with-socket (sock = connect-to(port))
         let seconds
           = elapsed-seconds(method ()
                               send-bytes(sock, "GET /hello HTTP/1.1\r\nA: ");
                               while (~wait-for-socket(sock, timeout: 0.05))
                                 send-bytes(sock, "a");
                               end;
                             end);
         assert-equal($status-request-timeout, receive-reply(sock).reply-status,
                      "slow request head gives 408 error");
         assert-true(seconds > 0.35 & seconds < 5, "timed out after %s seconds", seconds);
       end;
     end,
     head-timeout: 0.4);
end test;

// This one is for each piece, so a slow body is allowed as long as it keeps arriving.
define test test-body-timeout ()
  call-with-server
    (add-echo,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, request-text("POST /echo", "Content-Length: 10"));
         for (i from 0 below 10)
           sleep(0.1);
           send-bytes(sock, "a");
         end;
         assert-equal("aaaaaaaaaa", receive-reply(sock).reply-body);

         send-bytes(sock, request-text("POST /echo", "Content-Length: 10"));
         send-bytes(sock, "a");
         assert-equal($status-request-timeout, receive-reply(sock).reply-status,
                      "missing request body gives 408 error");
       end;
     end,
     body-timeout: 0.5);
end test;

define test test-response-timeout ()
  let err = #f;
  let done = make(<simple-lock>);
  call-with-server
    (method (server)
       add-route(server, "/",
                 method (request, response)
                   block ()
                     let data = make(<byte-string>, size: 1000000, fill: 'x');
                     // Enough to fill the operating system's buffers.
                     for (i from 0 below 100)
                       write(response, data);
                     end;
                   exception (e :: <error>)
                     err := e;
                     signal(e);
                   end;
                 end);
     end,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, request-text("GET /"));
         let seconds = elapsed-seconds(method ()
                                         while (~err & monotonic-milliseconds() > 0)
                                           sleep(0.02);
                                         end;
                                       end);
         assert-instance?(<socket-timeout-error>, err);
         assert-true(seconds < 8);
       end;
     end,
     response-timeout: 0.3);
end test;

define test test-handler-error ()
  call-with-server
    (method (server)
       add-hello(server);
       add-route(server, "/early",
                 method (request, response)
                   response-header(response, "X-A") := "b";
                   write(response, "This must not be sent.");
                   error("this error is expected in test-handler-error");
                 end);
       add-route(server, "/late",
                 method (request, response)
                   write(response, "abc");
                   force-output(response);
                   error("this error is expected in test-handler-error");
                 end);
       // An error from some other socket isn't a problem with the connection.
       add-route(server, "/socket",
                 method (request, response)
                   error(make(<socket-timeout-error>,
                              format-string: "this error is expected in test-handler-error"));
                 end);
     end,
     method (port)
       with-socket (sock = connect-to(port))
         for (path in #("/early", "/socket"))
           send-bytes(sock, request-text(concatenate("GET ", path)));
           let reply = receive-reply(sock);
           assert-equal($status-internal-server-error, reply.reply-status,
                        "handler error gives 500 error");
           assert-false(reply-header(reply, "x-a"));
           assert-equal("500 Internal Server Error\n", reply.reply-body);
         end;
         send-bytes(sock, request-text("GET /hello"));
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
         // Part of the response has been sent, so the end must be missing.
         send-bytes(sock, request-text("GET /late"));
         assert-true(ends-with?(receive-to-end(sock), "\r\n\r\n3\r\nabc\r\n"));
       end;
     end);
end test;
