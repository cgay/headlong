Module: http-server-test-suite


// Start a server that has a listener with TLS and one without, and call `fn` with the ports.
define function call-with-tls-server
    (add-routes :: <function>, fn :: <function>, #rest options) => ()
  let listener = make(<tls-listener>, address: "127.0.0.1:0", context: server-context());
  let server = apply(make, <http-server>, listeners: list(listener, "127.0.0.1:0"), options);
  add-routes(server);
  start-server(server);
  let (tls-port, port) = apply(values, server.http-server-ports);
  $tls-ports[tls-port] := client-context();
  block ()
    fn(tls-port, port);
  cleanup
    remove-key!($tls-ports, tls-port);
    stop-server(server, timeout: 5);
  end;
end function;

// Connect to a port without starting TLS.
define function connect-without-tls (port :: <integer>) => (sock :: <tcp-client-socket>)
  make(<tcp-client-socket>, address: "127.0.0.1", port: port, timeout: 10)
end function;

// Send something that isn't TLS, and return what the server sends before it closes the connection.
define function reply-without-tls (port :: <integer>, text :: <string>) => (reply :: <string>)
  with-socket (sock = connect-without-tls(port))
    send-bytes(sock, text);
    block ()
      receive-to-end(sock)
    exception (<connection-reset-error>)
      // The server didn't read all of it.
      ""
    end
  end
end function;

define test test-tls-listener ()
  call-with-tls-server
    (method (server)
       add-route(server, "/", method (request, response)
                                format(response, "%=", request.request-secure?);
                              end);
     end,
     method (tls-port, port)
       assert-equal("#t", reply-to(tls-port, request-text("GET /")).reply-body);
       assert-equal("#f", reply-to(port, request-text("GET /")).reply-body);
     end);
end test;

define test test-invalid-listener-object ()
  assert-signals(<http-server-error>, make(<http-server>, listeners: list(80)),
                 "a listener that is an integer is an error");
  assert-signals(<http-server-error>,
                 make(<http-server>,
                      listeners: list(make(<tls-listener>,
                                           address: "80", context: server-context()))),
                 "a TLS listener with an invalid address is an error");
end test;

// Larger than any of the buffers, in both directions.
define test test-large-bodies-with-tls ()
  call-with-tls-server
    (add-echo,
     method (tls-port, port)
       let body = make(<byte-string>, size: 3000000);
       for (i from 0 below body.size)
         body[i] := as(<character>, as(<integer>, 'a') + modulo(i, 23));
       end;
       with-socket (sock = connect-to(tls-port))
         for (i from 0 below 2)
           // The server responds while it's still receiving, so do both at once.
           let sender = make(<thread>,
                             function: method ()
                                         send-bytes(sock, request-text("POST /echo",
                                                                       "Content-Length: 3000000"));
                                         send-bytes(sock, body);
                                       end);
           assert-true(receive-reply(sock).reply-body = body, "the response is the same");
           join-thread(sender);
         end;
       end;
     end);
end test;

// Several requests in one record. The server's buffer isn't large enough for all of them.
define test test-pipelining-with-tls ()
  call-with-tls-server
    (add-hello,
     method (tls-port, port)
       with-socket (sock = connect-to(tls-port))
         let count = 300;
         let text = request-text("GET /hello", "A: aaaaaaaaaaaaaaaa");
         send-bytes(sock, apply(concatenate, "",
                                map(always(text), range(from: 0, below: count))));
         for (i from 0 below count)
           assert-equal("Hello, world!", receive-reply(sock).reply-body);
         end;
       end;
     end);
end test;

// Connections on which TLS hasn't been started don't use a worker, and are closed eventually.
define test test-clients-that-do-not-start-tls ()
  call-with-tls-server
    (add-hello,
     method (tls-port, port)
       let silent = map(method (i) connect-without-tls(tls-port) end, range(from: 0, below: 10));
       block ()
         let seconds = elapsed-seconds(method ()
                                         reply-to(tls-port, request-text("GET /hello"));
                                       end);
         assert-true(seconds < 0.4, "the only worker is free after %s seconds", seconds);
         for (sock in silent)
           assert-true(closed-by-server?(sock));
         end;
       cleanup
         do(close, silent);
       end;
     end,
     workers: 1, head-timeout: 0.5);
end test;

define test test-invalid-tls ()
  call-with-tls-server
    (add-hello,
     method (tls-port, port)
       // It isn't TLS at all.
       assert-false(starts-with?(reply-without-tls(tls-port, request-text("GET /hello")), "HTTP"));
       // The start of a record, but no more.
       with-socket (sock = connect-without-tls(tls-port))
         send-bytes(sock, "\<16>\<03>\<01>");
         assert-true(closed-by-server?(sock));
       end;
       // The client doesn't trust the certificate.
       assert-signals(<tls-certificate-error>,
                      start-tls(connect-without-tls(tls-port), client-context(name: "other"),
                                host-name: "127.0.0.1"),
                      "a certificate from an unknown authority is an error");
       assert-equal("Hello, world!",
                    reply-to(tls-port, request-text("GET /hello")).reply-body);
     end,
     head-timeout: 0.5);
end test;

// Connections that are closed in the middle of the handshake must still be counted correctly.
define test test-failed-handshakes-are-forgotten ()
  call-with-tls-server
    (add-hello,
     method (tls-port, port)
       for (i from 0 below 10)
         reply-without-tls(tls-port, "this isn't TLS");
       end;
       assert-equal("Hello, world!",
                    reply-to(tls-port, request-text("GET /hello")).reply-body);
     end,
     maximum-connections: 2);
end test;

define test test-stop-server-with-tls ()
  let seconds = 0;
  call-with-tls-server
    (add-hello,
     method (tls-port, port)
       let silent = connect-without-tls(tls-port);
       let idle = connect-to(tls-port);
       send-bytes(idle, request-text("GET /hello"));
       receive-reply(idle);
       sleep(0.05);
       seconds := monotonic-milliseconds();
     end);
  let elapsed = monotonic-milliseconds() - seconds;
  assert-true(elapsed < 1000, "stopping took %d milliseconds", elapsed);
end test;
