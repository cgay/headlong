Module: http-client-test-suite
Synopsis: Tests of what is different with HTTP/2


define constant $h2-protocols :: <sequence> = #("h2", "http/1.1");

// Start a server that accepts HTTP/2, and call `fn` with the start of a URL for it, and a client.
define function call-with-http2-server
    (add-routes :: <function>, fn :: <function>, #rest client-options) => ()
  let context = server-context(protocols: $h2-protocols);
  let server = make(<http-server>,
                    listeners: list(make(<tls-listener>,
                                         address: "127.0.0.1:0", context: context)));
  add-routes(server);
  start-server(server);
  let client = apply(make, <http-client>, tls-context: client-context(), client-options);
  block ()
    fn(format-to-string("https://127.0.0.1:%d", server.http-server-ports[0]), client);
  cleanup
    close(client);
    stop-server(server, timeout: 5);
  end;
end function;

// Wait for up to two seconds.
define function wait-until (fn :: <function>) => (value)
  iterate loop (count :: <integer> = 0)
    fn() | (count < 200 & (sleep(0.01) | loop(count + 1)))
  end
end function;

define function wait-for-counts
    (client :: <http-client>, url :: <string>, counts :: <sequence>) => ()
  wait-until(method () connection-counts(client, url) = counts end);
  assert-equal(counts, connection-counts(client, url));
end function;

define function run-threads (count :: <integer>, fn :: <function>) => ()
  do(join-thread,
     map-as(<vector>, method (i) make(<thread>, function: curry(fn, i)) end,
            range(from: 0, below: count)));
end function;

// Serve connections one after another, each with an HTTP/2 session that calls `respond` with the
// session, the stream, the fields of the request and the index of the request. It's called by the
// thread that receives, so it can't wait. If it returns #f the connection is closed. Then call
// `fn` with the start of a URL and a client.
define function call-with-http2-script
    (respond :: <function>, fn :: <function>, #rest client-options) => ()
  let index = 0;
  let stop? = #f;
  with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
    let context = server-context(protocols: $h2-protocols);
    local
      method serve (sock :: <socket>)
        let session = #f;
        let continue? = #t;
        session := make(<http2-session>,
                        send: method (bytes, bpos, epos)
                                send-bytes(sock, bytes, start: bpos, end: epos, timeout: 5);
                              end,
                        receive-request: method (stream, fields)
                                           index := index + 1;
                                           continue? := continue?
                                             & respond(session, stream, fields, index - 1);
                                         end);
        start-session(session);
        let buffer = sock.socket-input-buffer;
        iterate loop ()
          let nbytes = receive-bytes(sock, timeout: 5);
          if (nbytes > 0)
            buffer.buffer-bpos := process-session-input(session, buffer.buffer-data,
                                                        buffer.buffer-bpos, buffer.buffer-epos);
            if (buffer.buffer-bpos == buffer.buffer-epos)
              buffer.buffer-bpos := 0;
              buffer.buffer-epos := 0;
            end;
            flush-session(session);
            if (continue?)
              loop();
            end;
          end;
        end;
      end method,
      method run ()
        while (~stop?)
          block ()
            with-socket (sock = accept-client(listener, context))
              serve(sock);
            end;
          exception (<error>)
            #f                  // The client's error is what matters.
          end;
        end;
      end method;
    let thread = make(<thread>, function: run);
    let client = apply(make, <http-client>, tls-context: client-context(), client-options);
    block ()
      fn(format-to-string("https://127.0.0.1:%d", listener.socket-port), client);
    cleanup
      stop? := #t;
      close(client);
      // Wake the thread if it's waiting for a connection.
      with-socket (sock = make(<tcp-client-socket>, address: "127.0.0.1",
                               port: listener.socket-port))
        #f
      end;
      join-thread(thread);
    end;
  end;
end function;

// Send a response with the given fields.
define function respond-with
    (stream :: <http2-stream>, body :: <string>, end? :: <boolean>, #rest fields) => ()
  write-stream(stream,
               method (put)
                 for (i from 0 below fields.size by 2)
                   put(fields[i], fields[i + 1]);
                 end;
               end,
               body, 0, body.size, end?, timeout: 5);
end function;

define function respond-hello (stream :: <http2-stream>) => (true :: <boolean>)
  respond-with(stream, "Hello", #t, ":status", "200");
  #t
end function;


define test test-http2 ()
  call-with-http2-server
    (method (server)
       add-route(server, "/", hello);
       add-route(server, "/describe", describe, methods: $all-methods);
       add-route(server, "/fields",
                 method (request, response)
                   format(response, "%s|%s|%s|%s", request-header(request, "Host"),
                          request-header(request, "X-Mixed"),
                          request-header(request, "Upgrade"),
                          request-header(request, "User-Agent"));
                 end);
     end,
     method (url, client)
       for (i from 0 below 3)
         let response = http-get(url, client: client);
         assert-equal("Hello, world!", response.client-response-text);
         assert-equal(200, response.client-response-status);
         assert-equal("", response.client-response-reason);
         assert-equal("text/plain", client-response-header(response, "Content-Type"));
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
       let describe-url = concatenate(url, "/describe");
       assert-equal("POST|text/a|3|abc",
                    client-response-text(http-post(describe-url, "abc", client: client,
                                                   content-type: "text/a")));
       assert-equal("POST|#f|0|",
                    client-response-text(http-post(describe-url, #f, client: client)));
       // The length of a stream isn't known.
       assert-equal("PUT|text/a|#f|abc",
                    client-response-text(http-put(describe-url,
                                                  make(<string-stream>, contents: "abc"),
                                                  client: client, content-type: "text/a")));
       let response = http-head(url, client: client);
       assert-equal("13", client-response-header(response, "Content-Length"));
       assert-equal(0, response.client-response-body.size);
       assert-equal("example.com|a b|#f|test",
                    client-response-text(http-get(concatenate(url, "/fields"),
                                                  client: client,
                                                  headers: #("Host", "example.com",
                                                             "X-Mixed", " a b ",
                                                             "Upgrade", "x",
                                                             "User-Agent", "test"))));
       assert-equal(404, client-response-status(http-get(concatenate(url, "/none"),
                                                         client: client)));
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

// Clients use whichever protocol the server chooses.
define test test-http2-is-optional ()
  let server = make(<http-server>,
                    listeners: list(make(<tls-listener>, address: "127.0.0.1:0",
                                         context: server-context())));
  add-route(server, "/", hello);
  start-server(server);
  let client = make(<http-client>, tls-context: client-context());
  block ()
    let url = format-to-string("https://127.0.0.1:%d", server.http-server-ports[0]);
    let response = http-get(url, client: client);
    assert-equal("OK", response.client-response-reason);
  cleanup
    close(client);
    stop-server(server, timeout: 5);
  end;
end test;

// Requests that are all being handled at the same time use one connection.
define test test-http2-concurrent-requests ()
  let lock = make(<lock>);
  let arrived = make(<notification>, lock: lock);
  let count = 0;
  call-with-http2-server
    (method (server)
       add-route(server, "/", hello);
       add-route(server, "/wait",
                 method (request, response)
                   with-lock (lock)
                     count := count + 1;
                     release-all(arrived);
                     while (count < 10)
                       wait-for(arrived);
                     end;
                   end;
                   write(response, "done");
                 end);
     end,
     method (url, client)
       http-get(url, client: client);
       let texts = make(<vector>, size: 10, fill: #f);
       run-threads(10,
                   method (i)
                     texts[i] := client-response-text(http-get(concatenate(url, "/wait"),
                                                               client: client, read-timeout: 5));
                   end);
       assert-true(every?(curry(\=, "done"), texts));
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

define test test-http2-large-bodies ()
  let text = make-text(1500000);
  call-with-http2-server
    (method (server)
       add-route(server, "/echo", echo, methods: #("POST"));
     end,
     method (url, client)
       let wrong-count = 0;
       run-threads(4,
                   method (i)
                     let body = if (even?(i)) text else make(<string-stream>, contents: text) end;
                     let response = http-post(concatenate(url, "/echo"), body, client: client);
                     if (response.client-response-text ~= text)
                       wrong-count := wrong-count + 1;
                     end;
                   end);
       assert-equal(0, wrong-count);
     end);
end test;

// Closing a response early, or not reading what has arrived, doesn't affect other requests.
define test test-http2-close-early ()
  call-with-http2-server
    (method (server)
       add-route(server, "/", hello);
       add-route(server, "/large",
                 method (request, response) send-response(response, make-text(300000)) end);
     end,
     method (url, client)
       for (i from 0 below 20)
         with-http-response (response = concatenate(url, "/large"), client: client)
           assert-equal("abc", read(response, 3));
         end;
         with-http-response (response = url, client: client)
           #f
         end;
       end;
       assert-equal("Hello, world!", http-get(url, client: client).client-response-text);
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

define test test-http2-early-error ()
  call-with-http2-server
    (method (server)
       add-route(server, "/", method (request, response)
                                response-status(response) := $status-forbidden;
                              end,
                 methods: #("POST"));
     end,
     method (url, client)
       for (body in list(make-text(3000000), make(<string-stream>, contents: make-text(3000000))))
         assert-equal($status-forbidden,
                      http-post(url, body, client: client).client-response-status);
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

define test test-http2-maximum-streams ()
  let streams = make(<stretchy-vector>);
  call-with-http2-script
    (method (session, stream, fields, index)
       // Respond to requests in pairs, so there must be two at once.
       add!(streams, stream);
       if (streams.size == 2)
         do(respond-hello, streams);
         streams.size := 0;
       end;
       #t
     end,
     method (url, client)
       run-threads(8, method (i) http-get(url, client: client, read-timeout: 5) end);
       assert-equal(1, connection-counts(client, url)[0]);
     end,
     maximum-connections: 1);
end test;

define test test-http2-idle-timeout ()
  call-with-http2-server
    (method (server) add-route(server, "/", hello) end,
     method (url, client)
       let response = open-http-response(url, client: client);
       sleep(0.2);
       assert-equal(#[1, 0], connection-counts(client, url));
       assert-equal("Hello, world!", response.client-response-text);
       wait-for-counts(client, url, #[0, 0]);
       assert-equal("Hello, world!", http-get(url, client: client).client-response-text);
     end,
     idle-timeout: 0.1);
end test;

define test test-http2-closed-client ()
  call-with-http2-server
    (method (server) add-route(server, "/", hello) end,
     method (url, client)
       let response = open-http-response(url, client: client);
       close(client);
       assert-signals(<http-client-error>, http-get(url, client: client),
                      "using a closed client is an error");
       assert-equal("Hello, world!", response.client-response-text);
       wait-for-counts(client, url, #[0, 0]);
     end);
end test;

// The server gets a proper goodbye when a client closes an idle connection.
define test test-http2-goodbye ()
  with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
    let context = server-context(protocols: $h2-protocols);
    let result = #f;
    let thread
      = make(<thread>,
             function: method ()
                         let sock = accept-client(listener, context);
                         let session
                           = make(<http2-session>,
                                  send: method (bytes, bpos, epos)
                                          send-bytes(sock, bytes, start: bpos, end: epos);
                                        end,
                                  receive-request: method (stream, fields)
                                                     respond-hello(stream);
                                                   end);
                         start-session(session);
                         result := block ()
                                     let buffer = sock.socket-input-buffer;
                                     while (receive-bytes(sock, timeout: 5) > 0)
                                       buffer.buffer-bpos
                                         := process-session-input
                                              (session, buffer.buffer-data,
                                               buffer.buffer-bpos, buffer.buffer-epos);
                                       flush-session(session);
                                     end;
                                     session.http2-session-closing?
                                   exception (err :: <error>)
                                     format-to-string("%s", err)
                                   end;
                         close(sock);
                       end);
    let client = make(<http-client>, tls-context: client-context());
    http-get(format-to-string("https://127.0.0.1:%d", listener.socket-port), client: client);
    sleep(0.05);
    close(client);
    join-thread(thread);
    assert-equal(#t, result);
  end;
end test;

define test test-http2-timeouts ()
  call-with-http2-script
    (method (session, stream, fields, index)
       select (index)
         0 => respond-hello(stream);
         1 => #f;
         otherwise => respond-with(stream, "a", #f, ":status", "200");
       end;
       #t
     end,
     method (url, client)
       http-get(url, client: client);
       sleep(0.01);
       assert-signals(<socket-timeout-error>, http-get(url, client: client, read-timeout: 0.1),
                      "no response in time is an error");
       // The server may have gone, so another request doesn't use the same connection.
       wait-for-counts(client, url, #[0, 0]);
       with-http-response (response = url, client: client, total-timeout: 0.3)
         assert-equal('a', read-element(response));
         assert-signals(<socket-timeout-error>, read-element(response),
                        "no more of the body in time is an error");
       end;
     end);
end test;

// Return the text of the response to a request, or the class of the error.
define function get-result
    (url :: <string>, client :: <http-client>, #key method: name = "GET", body) => (result)
  block ()
    client-response-text(http-request(name, url, client: client, body: body, read-timeout: 5))
  exception (err :: <error>)
    err.object-class
  end
end function;

define test test-http2-refused-streams ()
  // Requests that the server ignored are sent again, whatever the method.
  let refuse-count = 2;
  call-with-http2-script
    (method (session, stream, fields, index)
       if (index < refuse-count)
         reset-stream(stream, $http2-refused-stream);
         #t
       else
         respond-hello(stream)
       end
     end,
     method (url, client)
       assert-equal("Hello", get-result(url, client, method: "POST", body: "a"));
       refuse-count := 1000;
       assert-equal(<incomplete-response-error>, get-result(url, client));
       // A stream can't be read again.
       refuse-count := 0;
       assert-equal("Hello", get-result(url, client));
       refuse-count := 1000;
       assert-equal(<incomplete-response-error>,
                    get-result(url, client, method: "POST",
                               body: make(<string-stream>, contents: "a")));
     end);
end test;

// The server closes a connection properly, and then abruptly.
define test test-http2-closed-connections ()
  call-with-http2-script
    (method (session, stream, fields, index)
       select (index)
         1 =>
           // Finish this one, but don't accept any more.
           close-session(session, $http2-no-error);
           respond-hello(stream);
         3, 6 =>
           #f;
         otherwise =>
           respond-hello(stream);
       end
     end,
     method (url, client)
       for (i from 0 below 4)
         assert-equal("Hello", get-result(url, client), "request %d", i);
       end;
       // The fourth was sent twice, and it isn't safe to do that with this one.
       assert-equal("Hello", get-result(url, client));
       assert-equal(<incomplete-response-error>, get-result(url, client, method: "POST"));
       assert-equal("Hello", get-result(url, client));
     end);
end test;

define test test-http2-responses ()
  let respond = #f;
  call-with-http2-script
    (method (session, stream, fields, index)
       respond(stream);
       #t
     end,
     method (url, client)
       // Interim responses and trailers
       respond := method (stream)
                    respond-with(stream, "", #f, ":status", "103", "link", "a");
                    respond-with(stream, "abc", #f, ":status", "200", "a", "b");
                    respond-with(stream, "", #t, "sum", "1");
                  end;
       let response = http-get(url, client: client);
       assert-equal("abc", response.client-response-text);
       assert-equal("b", client-response-header(response, "A"));
       assert-false(client-response-header(response, "Link"));
       assert-equal("1", header-value(response.client-response-trailers, "Sum"));
       // Invalid responses
       for (item in list(list(<http-parse-error>, "a", "b"),
                         list(<http-parse-error>, ":status", "20"),
                         list(<http-parse-error>, ":status", "2x0"),
                         list(<http-parse-error>, ":status", "200", ":status", "200"),
                         list(<http-parse-error>, ":status", "200", "A", "b"),
                         list(<http-parse-error>, ":status", "200", "a", "b\r\nc: d"),
                         list(<http-parse-error>, ":status", "200", "connection", "close"),
                         list(<incomplete-response-error>, ":status", "200",
                           "content-length", "4"),
                         list(<incomplete-response-error>, ":status", "200",
                           "content-length", "2")))
         respond := method (stream)
                      apply(respond-with, stream, "abc", #t, item.tail);
                    end;
         let result = get-result(url, client);
         assert-true(result == item.head
                       // It depends on whether the body has arrived.
                       | (item.size == 5 & item[3] = "content-length"
                            & result == <http-parse-error>),
                     "%= gives %=", item.tail, result);
       end;
       respond := method (stream)
                    respond-with(stream, "", #t, ":status", "200", "a", make-text(5000));
                  end;
       assert-equal(<http-parse-error>, get-result(url, client));
       respond := method (stream)
                    respond-with(stream, make-text(5000), #t, ":status", "200");
                  end;
       assert-equal(<http-parse-error>, get-result(url, client));
       respond := respond-hello;
       assert-equal("Hello", get-result(url, client));
     end,
     limits: make(<http-limits>, head-bytes: 4000, body-bytes: 4000));
end test;

define test test-http2-redirect ()
  call-with-http2-server
    (method (server)
       add-route(server, "/", method (request, response) send-redirect(response, "/hello") end);
       add-route(server, "/hello", hello);
     end,
     method (url, client)
       let response = http-get(url, client: client);
       assert-equal("Hello, world!", response.client-response-text);
       assert-equal(concatenate(url, "/hello"), response.client-response-url);
     end);
end test;

define test test-http2-many-requests ()
  call-with-http2-server
    (method (server)
       add-route(server, "/echo", echo, methods: #("POST"));
     end,
     method (url, client)
       let wrong-count = 0;
       let lock = make(<lock>);
       run-threads(8,
                   method (n)
                     for (i from 0 below 50)
                       let body = format-to-string("%d-%d", n, i);
                       if (get-result(concatenate(url, "/echo"), client,
                                      method: "POST", body: body)
                             ~= body)
                         with-lock (lock)
                           wrong-count := wrong-count + 1;
                         end;
                       end;
                     end;
                   end);
       assert-equal(0, wrong-count);
     end);
end test;
