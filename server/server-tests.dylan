Module: http-server-test-suite


define test test-parse-listener ()
  for (item in #(#("127.0.0.1:80", "127.0.0.1", 80),
                 #("localhost:0", "localhost", 0),
                 #("[::1]:65535", "::1", 65535)))
    let (host, port) = parse-listener(item[0]);
    assert-equal(item[1], host);
    assert-equal(item[2], port);
  end;
  for (listener in #("", ":80", "80", "127.0.0.1", "127.0.0.1:", "127.0.0.1:x",
                     "127.0.0.1:-1", "127.0.0.1:65536", "127.0.0.1:123456", "::1:80", "[]:80"))
    assert-signals(<http-server-error>, make(<http-server>, listeners: list(listener)),
                   "invalid listener %= is an error", listener);
  end;
end test;

define test test-invalid-options ()
  assert-signals(<http-server-error>,
                 make(<http-server>, listeners: #(), idle-timeout: 0),
                 "timeout of 0 is an error");
  assert-signals(<http-server-error>,
                 make(<http-server>, listeners: #(), maximum-connections: 0),
                 "maximum of 0 connections is an error");
  assert-signals(<http-server-error>,
                 make(<http-server>, listeners: #(), workers: 0),
                 "0 workers is an error");
end test;

define test test-several-listeners ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0", "127.0.0.1:0"));
  add-hello(server);
  start-server(server);
  let ports = server.http-server-ports;
  assert-equal(2, ports.size);
  assert-not-equal(ports[0], ports[1]);
  for (port in ports)
    assert-equal("Hello, world!", reply-to(port, request-text("GET /hello")).reply-body);
  end;
  assert-signals(<http-server-error>, start-server(server),
                 "starting a server twice is an error");
  stop-server(server);
  assert-signals(<http-server-error>, start-server(server),
                 "starting a stopped server is an error");
end test;

define test test-address-in-use ()
  call-with-server
    (add-hello,
     method (port)
       let server = make(<http-server>,
                         listeners: list("127.0.0.1:0",
                                         format-to-string("127.0.0.1:%d", port)));
       assert-signals(<address-in-use-error>, start-server(server),
                      "port in use is an error");
       // Neither of these should wait.
       stop-server(server);
       wait-for-server(server);
     end);
end test;

define test test-concurrent-connections ()
  let nthreads = 20;
  let counts = make(<vector>, size: nthreads, fill: 0);
  call-with-server
    (add-hello,
     method (port)
       local method run (index :: <integer>)
               // Some of these are kept open and some not.
               for (i from 0 below 10)
                 with-socket (sock = connect-to(port))
                   for (j from 0 below 10)
                     send-bytes(sock, request-text("GET /hello"));
                     if (receive-reply(sock).reply-body = "Hello, world!")
                       counts[index] := counts[index] + 1;
                     end;
                   end;
                 end;
               end;
             end;
       let threads = map(method (i) make(<thread>, function: curry(run, i)) end,
                         range(from: 0, below: nthreads));
       do(join-thread, threads);
     end);
  assert-equal(nthreads * 100, reduce1(\+, counts));
end test;

// Connections that are waiting for the client don't use a worker, even in the middle of a head.
define test test-more-connections-than-workers ()
  call-with-server
    (add-hello,
     method (port)
       let text = request-text("GET /hello");
       let socks = map(method (i) connect-to(port) end, range(from: 0, below: 50));
       block ()
         for (i from 0 below 3)
           for (sock in socks)
             send-bytes(sock, text, end: 10);
           end;
           // Longer than a worker waits for input itself.
           sleep(0.05);
           for (sock in socks)
             send-bytes(sock, text, start: 10);
           end;
           assert-true(every?(method (sock)
                                receive-reply(sock).reply-body = "Hello, world!"
                              end,
                              socks));
         end;
       cleanup
         do(close, socks);
       end;
     end,
     workers: 2);
end test;

// A request waits if all the workers are busy.
define test test-one-worker ()
  let running = 0;
  let most = 0;
  call-with-server
    (method (server)
       add-route(server, "/slow",
                 method (request, response)
                   // With one worker there's no need for a lock.
                   running := running + 1;
                   most := max(most, running);
                   sleep(0.05);
                   running := running - 1;
                   write(response, "done");
                 end);
     end,
     method (port)
       // With TLS, connect-to would wait here for sock3.
       with-socket (sock1 = connect-to(port), sock2 = connect-to(port), sock3 = connect-to(port))
         let socks = list(sock1, sock2, sock3);
         for (sock in socks)
           send-bytes(sock, request-text("GET /slow"));
         end;
         for (sock in socks)
           assert-equal("done", receive-reply(sock).reply-body);
         end;
       end;
     end,
     workers: 1);
  assert-equal(1, most);
end test;

define test test-maximum-connections (when: method () ~$tls? end)
  call-with-server
    (add-hello,
     method (port)
       // With TLS, connect-to would wait here for sock3.
       with-socket (sock1 = connect-to(port), sock2 = connect-to(port), sock3 = connect-to(port))
         for (sock in list(sock1, sock2))
           send-bytes(sock, request-text("GET /hello"));
           receive-reply(sock);
         end;
         // The third connection has to wait until one of the others is closed.
         send-bytes(sock3, request-text("GET /hello"));
         assert-false(wait-for-socket(sock3, timeout: 0.5));
         close(sock1);
         assert-equal("Hello, world!", receive-reply(sock3).reply-body);
       end;
     end,
     maximum-connections: 2);
end test;

// A request that is being handled when the server is stopped is finished, and then the
// connection is closed. Idle connections are closed immediately.
define test test-stop-server ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0"));
  let started? = #f;
  add-hello(server);
  add-route(server, "/slow",
            method (request, response)
              started? := #t;
              sleep(1);
              write(response, "done");
            end);
  start-server(server);
  let port = server.http-server-ports[0];
  with-socket (idle = connect-to(port), active = connect-to(port))
    send-bytes(idle, request-text("GET /hello"));
    receive-reply(idle);
    send-bytes(active, request-text("GET /slow"));
    while (~started?)
      sleep(0.01);
    end;
    let stopper = make(<thread>, function: curry(stop-server, server));
    let seconds = elapsed-seconds(method () assert-true(closed-by-server?(idle)) end);
    assert-true(seconds < 0.8, "idle connection closed after %s seconds", seconds);
    let reply = receive-reply(active);
    assert-equal("done", reply.reply-body);
    assert-equal("close", reply-header(reply, "connection"));
    wait-for-server(server);
    join-thread(stopper);
  end;
  assert-signals(<connection-refused-error>, connect-to(port),
                 "connecting to a stopped server is an error");
end test;

define test test-stop-server-timeout ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0"), body-timeout: #f);
  add-echo(server);
  start-server(server);
  with-socket (sock = connect-to(server.http-server-ports[0]))
    // The handler waits for the rest of the body.
    send-bytes(sock, request-text("POST /echo", "Content-Length: 10"));
    sleep(0.1);
    let seconds = elapsed-seconds(method () stop-server(server, timeout: 0.5) end);
    assert-true(seconds >= 0.5 & seconds < 5, "stopped after %s seconds", seconds);
    assert-true(closed-by-server?(sock));
  end;
end test;
