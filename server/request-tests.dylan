Module: http-server-test-suite


define function describe-request (request :: <request>, response :: <response>) => ()
  format(response, "%s|%s|%s|%s|%s",
         request.request-method, request.request-target, request.request-path,
         request.request-query, request-header(request, "x-test"));
end function;

define test test-request-accessors ()
  call-with-server
    (method (server)
       add-route(server, "/", describe-request);
       add-route(server, "/a/b", describe-request, methods: #("GET", "PURGE"));
     end,
     method (port)
       for (item in #(#("GET /a/b", "GET|/a/b|/a/b|#f|#f"),
                      #("PURGE /a/b", "PURGE|/a/b|/a/b|#f|#f"),
                      #("GET /a/b?", "GET|/a/b?|/a/b||#f"),
                      #("GET /a/b?c=d?/e", "GET|/a/b?c=d?/e|/a/b|c=d?/e|#f"),
                      #("GET http://h:80/a/b?c", "GET|http://h:80/a/b?c|/a/b|c|#f"),
                      #("GET http://h", "GET|http://h|/|#f|#f"),
                      #("GET http://h/", "GET|http://h/|/|#f|#f"),
                      #("GET http://h?a/b", "GET|http://h?a/b|/|a/b|#f")))
         let (start, expected) = apply(values, item);
         assert-equal(expected, reply-to(port, request-text(start)).reply-body, "%s", start);
       end;
       assert-equal("GET|/|/|#f|one, two",
                    reply-to(port, request-text("GET /", "X-Test: one", "x-TEST:two"))
                      .reply-body);
     end);
end test;

define test test-body-with-content-length ()
  call-with-server
    (add-echo,
     method (port)
       // The larger sizes don't fit in the socket's buffer or the body buffer.
       for (size in #(0, 1, 100, 4000, 5000, 16384, 16385, 100000, 1000000))
         let body = make(<byte-string>, size: size);
         for (i from 0 below size)
           body[i] := as(<character>, as(<integer>, 'a') + modulo(i, 23));
         end;
         let text = concatenate(request-text("POST /echo",
                                             format-to-string("Content-Length: %d", size)),
                                body);
         with-socket (sock = connect-to(port))
           // The server starts to respond before it has the whole request.
           let sender = make(<thread>, function: curry(send-bytes, sock, text));
           let reply = receive-reply(sock);
           join-thread(sender);
           assert-equal($status-ok, reply.reply-status);
           assert-true(body = reply.reply-body, "body of %d bytes is echoed", size);
           // The end of the body was found correctly.
           send-bytes(sock, request-text("GET /hello"));
           assert-equal("Hello, world!", receive-reply(sock).reply-body);
         end;
       end;
     end);
end test;

define constant $chunked-echo :: <string>
  = concatenate(request-text("POST /echo", "Transfer-Encoding: chunked"),
                lines("5", "Hello", "8;ext=1", ", world!", "0", "Trailer: x", ""));

define test test-chunked-body ()
  call-with-server
    (add-echo,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, concatenate($chunked-echo, request-text("GET /hello")));
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
       end;
     end);
end test;

// Send two requests with a delay after every byte position in turn. The second must be found
// even if the start of it is received along with the end of the first one's body.
define test test-chunked-body-in-pieces ()
  call-with-server
    (add-echo,
     method (port)
       let text = concatenate($chunked-echo, request-text("GET /hello"));
       for (i from 1 below text.size)
         with-socket (sock = connect-to(port))
           socket-option(sock, $tcp-nodelay) := 1;
           send-bytes(sock, text, end: i);
           sleep(0.002);
           send-bytes(sock, text, start: i);
           let first = receive-reply(sock).reply-body;
           let second = receive-reply(sock).reply-body;
           if (first ~= "Hello, world!" | second ~= "Hello, world!")
             assert-true(#f, "split at %d gives %= and %=", i, first, second);
           end;
         end;
       end;
       assert-true(#t);
     end);
end test;

define test test-invalid-chunked-body ()
  call-with-server
    (add-echo,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, concatenate(request-text("POST /echo", "Transfer-Encoding: chunked"),
                                      lines("5", "Hello", "nonsense")));
         assert-equal($status-bad-request, receive-reply(sock).reply-status,
                      "invalid chunk size gives 400 error");
         assert-true(closed-by-server?(sock));
       end;
     end);
end test;

define test test-body-limit ()
  call-with-server
    (add-echo,
     method (port)
       assert-equal($status-content-too-large,
                    reply-to(port, request-text("POST /echo", "Content-Length: 11"))
                      .reply-status,
                    "content-length limit exceeded gives 413 error");
       assert-equal($status-content-too-large,
                    reply-to(port,
                             concatenate(request-text("POST /echo",
                                                      "Transfer-Encoding: chunked"),
                                         lines("8", "12345678", "8", "12345678", "0", "")))
                      .reply-status,
                    "chunked body limit exceeded gives 413 error");
     end,
     limits: make(<http-limits>, body-bytes: 10));
end test;

// A handler that doesn't read the body.
define test test-unread-body ()
  call-with-server
    (method (server)
       add-route(server, "/ignore", hello, methods: #("POST"));
     end,
     method (port)
       local method request (size)
               concatenate(request-text("POST /ignore",
                                        format-to-string("Content-Length: %d", size)),
                           make(<byte-string>, size: size, fill: 'x'))
             end;
       with-socket (sock = connect-to(port))
         for (size in #(10, 10000, 60000))
           send-bytes(sock, request(size));
           let reply = receive-reply(sock);
           assert-equal("Hello, world!", reply.reply-body);
           assert-false(reply-header(reply, "connection"), "unread body of %d is skipped", size);
         end;
         // There's too much to skip, but the client must still get the response.
         send-bytes(sock, request(200000));
         let reply = receive-reply(sock);
         assert-equal("Hello, world!", reply.reply-body);
         assert-equal("close", reply-header(reply, "connection"));
         assert-true(closed-by-server?(sock));
       end;
     end);
end test;

define test test-expect-continue ()
  call-with-server
    (method (server)
       add-echo(server);
       add-route(server, "/ignore", hello, methods: #("POST"));
     end,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, request-text("POST /echo", "Content-Length: 3",
                                       "Expect: 100-continue"));
         assert-equal($status-continue, receive-reply(sock).reply-status);
         send-bytes(sock, "abc");
         assert-equal("abc", receive-reply(sock).reply-body);

         // The body may be sent without waiting.
         send-bytes(sock, concatenate(request-text("POST /echo", "Content-Length: 3",
                                                   "Expect: 100-continue"),
                                      "abc"));
         assert-equal($status-ok, receive-reply(sock).reply-status);

         // If the handler doesn't read the body, the client isn't told to send it, and there's
         // no way to know whether it will.
         send-bytes(sock, request-text("POST /ignore", "Content-Length: 3",
                                       "Expect: 100-continue"));
         let reply = receive-reply(sock);
         assert-equal($status-ok, reply.reply-status);
         assert-equal("close", reply-header(reply, "connection"));
       end;
       // An HTTP/1.0 client doesn't understand a 100 response.
       with-socket (sock = connect-to(port))
         send-bytes(sock, lines("POST /echo HTTP/1.0", "Content-Length: 3",
                                "Expect: 100-continue", ""));
         sleep(0.05);
         send-bytes(sock, "abc");
         assert-equal($status-ok, receive-reply(sock).reply-status);
       end;
     end);
end test;

define test test-incomplete-body ()
  let error-class = #f;
  call-with-server
    (method (server)
       add-route(server, "/echo",
                 method (request, response)
                   block ()
                     echo(request, response);
                   exception (err :: <http-error>)
                     error-class := err.object-class;
                     // Trying again doesn't wait, or find a different message.
                     read-body-bytes(request);
                   end;
                 end,
                 methods: #("POST"));
     end,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, concatenate(request-text("POST /echo", "Content-Length: 10"), "abc"));
         shutdown(sock, #"output");
         assert-true(closed-by-server?(sock));
       end;
       assert-equal(<incomplete-body-error>, error-class);
     end);
end test;
