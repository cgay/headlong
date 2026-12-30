Module: http-client-test-suite


// Start a server that uses TLS, and call `fn` with the start of a URL for it.
define function call-with-tls-server (fn :: <function>, #rest options) => ()
  let context = apply(server-context, options);
  let server = make(<http-server>,
                    listeners: list(make(<tls-listener>,
                                         address: "127.0.0.1:0", context: context)));
  add-route(server, "/", hello);
  start-server(server);
  block ()
    fn(format-to-string("https://127.0.0.1:%d", server.http-server-ports[0]));
  cleanup
    stop-server(server, timeout: 5);
  end;
end function;

define function get-with-context
    (url :: <string>, context :: <tls-client-context>) => (text :: <string>)
  let client = make(<http-client>, tls-context: context);
  block ()
    http-get(url, client: client).client-response-text
  cleanup
    close(client);
  end
end function;

define test test-https ()
  call-with-tls-server
    (method (url)
       let client = make(<http-client>, tls-context: client-context());
       for (i from 0 below 3)
         assert-equal("Hello, world!", http-get(url, client: client).client-response-text);
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
       close(client);
     end);
end test;

define test test-https-certificates ()
  call-with-tls-server
    (method (url)
       assert-signals(<tls-certificate-error>, http-get(url),
                      "a self-signed certificate is an error by default");
       assert-signals(<tls-certificate-error>,
                      get-with-context(url, client-context(name: "other")),
                      "a certificate from an unknown authority is an error");
       assert-equal("Hello, world!",
                    get-with-context(url, make(<tls-client-context>, verify?: #f)));
     end);
  call-with-tls-server
    (method (url)
       assert-signals(<tls-certificate-error>,
                      get-with-context(url, client-context(name: "other")),
                      "a certificate for another host is an error");
     end,
     name: "other");
end test;

// Even if the application offers another protocol, and the server accepts.
define test test-https-protocol ()
  with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
    let context = server-context(protocols: #("other"));
    let thread = make(<thread>,
                      function: method ()
                                  let sock = accept-client(listener, context);
                                  close(sock);
                                end);
    let client-context = make(<tls-client-context>, verify?: #f, protocols: #("other"));
    assert-signals(<http-client-error>,
                   get-with-context(format-to-string("https://127.0.0.1:%d", listener.socket-port),
                                    client-context),
                   "a protocol that isn't supported is an error");
    join-thread(thread);
  end;
end test;

// The connect timeout includes starting TLS.
define test test-https-connect-timeout ()
  with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
    let url = format-to-string("https://127.0.0.1:%d", listener.socket-port);
    assert-signals(<socket-timeout-error>, http-get(url, connect-timeout: 0.2),
                   "a server that doesn't respond is an error");
  end;
end test;

// The end of a response that has no length must be authentic.
define test test-truncated-response ()
  let context = server-context();
  for (abort? in #(#f, #t))
    with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
      let thread = make(<thread>,
                        function: method ()
                                    let sock = accept-client(listener, context);
                                    receive-request(sock);
                                    send-bytes(sock, "HTTP/1.1 200 OK\r\n\r\nHello");
                                    close(sock, abort?: abort?);
                                  end);
      let url = format-to-string("https://127.0.0.1:%d", listener.socket-port);
      if (abort?)
        assert-signals(<incomplete-response-error>, get-with-context(url, client-context()),
                       "a response that was cut off is an error");
      else
        assert-equal("Hello", get-with-context(url, client-context()));
      end;
      join-thread(thread);
    end;
  end;
end test;

define test test-redirect-to-https ()
  call-with-tls-server
    (method (https-url)
       let server = make(<http-server>, listeners: #("127.0.0.1:0"));
       add-route(server, "/", method (request, response) send-redirect(response, https-url) end);
       start-server(server);
       block ()
         let url = format-to-string("http://127.0.0.1:%d", server.http-server-ports[0]);
         assert-equal("Hello, world!", get-with-context(url, client-context()));
       cleanup
         stop-server(server);
       end;
     end);
end test;
