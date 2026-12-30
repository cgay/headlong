Module: http-client-test-suite


define test test-connection-reuse ()
  call-with-scripts
    (list(method (sock)
            // The second response says that the connection will be closed.
            receive-request(sock);
            send-bytes(sock, $hello-response);
            receive-request(sock);
            send-bytes(sock, response-text("200 OK", "Hello", "Content-Length: 5",
                                           "Connection: close"));
            wait-for-close(sock);
          end,
          // HTTP/1.0 responses without and with keep-alive
          respond("HTTP/1.0 200 OK\r\nContent-Length: 0\r\n\r\n"),
          method (sock)
            receive-request(sock);
            send-bytes(sock, "HTTP/1.0 200 OK\r\nContent-Length: 0\r\n"
                         "Connection: keep-alive\r\n\r\n");
            receive-request(sock);
            // Bytes after the response can't be trusted.
            send-bytes(sock, concatenate($hello-response, "x"));
            wait-for-close(sock);
          end),
     method (url, client)
       for (expected in list(#[1, 1], #[0, 0], #[0, 0], #[1, 1], #[0, 0]), i from 0)
         http-get(url, client: client);
         assert-equal(expected, connection-counts(client, url), "after request %d", i);
       end;
     end);
end test;

// The server closes the connection while it's idle.
define test test-stale-connection ()
  call-with-scripts
    (list(respond($hello-response), respond($hello-response)),
     method (url, client)
       http-get(url, client: client);
       sleep(0.05);
       assert-equal("Hello", http-post(url, "a", client: client).client-response-text);
     end);
end test;

// The server closes the connection after receiving another request.
define test test-retry ()
  local method respond-once (sock)
          receive-request(sock);
          send-bytes(sock, $hello-response);
          receive-request(sock);
        end;
  call-with-scripts
    (list(respond-once, respond-once, respond($hello-response)),
     method (url, client)
       for (i from 0 below 3)
         assert-equal("Hello", http-get(url, client: client).client-response-text);
       end;
     end);
  // It isn't safe to repeat this one.
  call-with-scripts
    (list(respond-once),
     method (url, client)
       http-get(url, client: client);
       assert-signals(<incomplete-response-error>, http-post(url, "", client: client),
                      "closing the connection after a POST request is an error");
     end);
  // The request is not repeated on a new connection, or if some of the response was received.
  call-with-scripts
    (list(respond(),
          method (sock)
            receive-request(sock);
            send-bytes(sock, $hello-response);
            receive-request(sock);
            send-bytes(sock, "HTTP/1.1 ");
          end),
     method (url, client)
       assert-signals(<incomplete-response-error>, http-get(url, client: client),
                      "closing a new connection is an error");
       http-get(url, client: client);
       assert-signals(<incomplete-response-error>, http-get(url, client: client),
                      "closing the connection during a response is an error");
     end);
end test;

define test test-idle-timeout ()
  call-with-scripts
    (list(method (sock)
            receive-request(sock);
            send-bytes(sock, $hello-response);
            wait-for-close(sock);
          end,
          respond($hello-response)),
     method (url, client)
       http-get(url, client: client);
       sleep(0.15);
       http-get(url, client: client);
     end,
     idle-timeout: 0.1);
end test;

// With HTTP/2 the requests share a connection.
define test test-maximum-connections (when: method () ~$http2? end)
  call-with-server
    (method (server)
       add-route(server, "/", hello);
     end,
     method (url, client)
       let r1 = open-http-response(url, client: client);
       let r2 = open-http-response(url, client: client);
       assert-equal(#[2, 0], connection-counts(client, url));
       assert-signals(<socket-timeout-error>,
                      open-http-response(url, client: client, connect-timeout: 0.05),
                      "waiting too long for a connection is an error");
       // Another thread can wait for one.
       let text = #f;
       let thread = make(<thread>,
                         function: method ()
                                     text := client-response-text(http-get(url, client: client));
                                   end);
       sleep(0.05);
       assert-false(text);
       close(r1);
       join-thread(thread);
       assert-equal("Hello, world!", text);
       close(r2);
       assert-equal(#[2, 2], connection-counts(client, url));
     end,
     maximum-connections: 2);
end test;

define test test-many-threads ()
  call-with-server
    (method (server)
       add-route(server, "/echo", echo, methods: #("POST"));
     end,
     method (url, client)
       let wrong-count = 0;
       let lock = make(<lock>);
       local method run (n)
               for (i from 0 below 50)
                 let body = format-to-string("%d-%d", n, i);
                 let text = block ()
                              client-response-text
                                (http-post(concatenate(url, "/echo"), body, client: client))
                            exception (err :: <error>)
                              #f
                            end;
                 if (text ~= body)
                   with-lock (lock)
                     wrong-count := wrong-count + 1;
                   end;
                 end;
               end;
             end;
       let threads = map(method (n) make(<thread>, function: curry(run, n)) end,
                         as(<vector>, range(below: 10)));
       do(join-thread, threads);
       assert-equal(0, wrong-count);
       let (open-count, idle-count) = client-connection-counts(client, url);
       assert-true(open-count <= 4 & open-count == idle-count);
     end,
     maximum-connections: 4);
end test;

define test test-closed-client ()
  call-with-server
    (method (server)
       add-route(server, "/", hello);
     end,
     method (url, client)
       http-get(url, client: client);
       let response = open-http-response(url, client: client);
       close(client);
       // A response that's already being read isn't affected.
       assert-equal("Hello, world!", response.client-response-text);
       wait-for-counts(client, url, #[0, 0]);
       assert-signals(<http-client-error>, http-get(url, client: client),
                      "using a closed client is an error");
       close(client);           // Does nothing.
     end);
end test;

define test test-connection-refused ()
  let port = with-socket (sock = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
               sock.socket-port
             end;
  let url = format-to-string("http://127.0.0.1:%d", port);
  let client = make(<http-client>, maximum-connections: 1);
  // If the place in the pool weren't released, the second would time out instead.
  for (i from 0 below 2)
    assert-signals(<connection-refused-error>,
                   http-get(url, client: client, connect-timeout: 1),
                   "refused connection is an error");
  end;
  assert-equal(#[0, 0], connection-counts(client, url));
end test;

define test test-timeouts ()
  call-with-scripts
    (list(wait-for-close,
          method (sock)
            receive-request(sock);
            block ()
              send-bytes(sock, "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n");
              // Always soon enough for the read timeout, but not for the total.
              for (i from 0 below 50)
                send-bytes(sock, "x");
                sleep(0.02);
              end;
            exception (<socket-error>)
              #f
            end;
          end),
     method (url, client)
       assert-signals(<socket-timeout-error>, http-get(url, client: client, read-timeout: 0.05),
                      "no response in time is an error");
       assert-signals(<socket-timeout-error>,
                      http-get(url, client: client, read-timeout: 1, total-timeout: 0.2),
                      "too long for a whole response is an error");
       assert-equal(#[0, 0], connection-counts(client, url));
     end);
end test;

define test test-invalid-client-options ()
  for (options in list(vector(connect-timeout: 0), vector(read-timeout: -1),
                       vector(total-timeout: 0), vector(idle-timeout: 0),
                       vector(maximum-connections: 0), vector(user-agent: "a\r\nb: c")))
    assert-signals(<http-client-error>, apply(make, <http-client>, options),
                   "invalid client options %= are an error", options);
  end;
end test;
