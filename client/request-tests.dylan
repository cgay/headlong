Module: http-client-test-suite


// Return the lines of the head of the request that `fn` makes when called with a URL and a client.
define function request-lines
    (fn :: <function>, #rest client-options) => (lines :: <sequence>)
  let lines = #f;
  apply(call-with-scripts,
        list(method (sock)
               lines := receive-request(sock);
               send-bytes(sock, "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n");
             end),
        fn, client-options);
  lines
end function;

define test test-request-head ()
  let host = #f;
  let lines = request-lines(method (url, client)
                              host := copy-sequence(url, start: $url-start.size - 10);
                              http-get(concatenate(url, "/a/b?c=d#e"), client: client,
                                       headers: #("Accept", "text/plain", "X-A", ""));
                            end);
  assert-equal(vector("GET /a/b?c=d HTTP/1.1", concatenate("Host: ", host),
                      "User-Agent: dylan-http-client/0.1.0", "Accept: text/plain", "X-A: "),
               as(<vector>, lines));
  let lines = request-lines(method (url, client)
                              http-post(url, #f, client: client,
                                        headers: #("host", "h", "user-agent", "u"));
                            end);
  assert-equal(#["POST / HTTP/1.1", "host: h", "user-agent: u", "Content-Length: 0"],
               as(<vector>, lines));
  let lines = request-lines(method (url, client) http-delete(url, client: client) end,
                            user-agent: #f);
  assert-equal(2, lines.size);
  assert-equal("DELETE / HTTP/1.1", lines[0]);
end test;

define test test-request-methods ()
  call-with-server
    (method (server)
       add-route(server, "/", describe, methods: $all-methods);
     end,
     method (url, client)
       local method check-text (expected, response)
               assert-equal(expected, response.client-response-text);
             end;
       check-text("GET|#f|#f|", http-get(url, client: client));
       check-text("DELETE|#f|#f|", http-delete(url, client: client));
       check-text("", http-head(url, client: client));
       check-text("POST|#f|1|a", http-post(url, "a", client: client));
       check-text("PUT|#f|1|a", http-put(url, "a", client: client));
       check-text("PATCH|text/x|1|a",
                  http-patch(url, "a", client: client, content-type: "text/x"));
       check-text("QUERY|text/x|1|a",
                  http-query(url, "a", client: client, content-type: "text/x"));
       check-text("PURGE|#f|#f|", http-request("PURGE", url, client: client));
       check-text("PURGE|#f|1|a", http-request("PURGE", url, client: client, body: "a"));
     end);
end test;

define test test-invalid-requests ()
  local method check-invalid (description, #rest options)
          assert-signals(<http-client-error>,
                         apply(open-http-response, "http://127.0.0.1:1", options),
                         "%s is an error", description);
        end;
  check-invalid("invalid method", method: "A B");
  check-invalid("empty method", method: "");
  check-invalid("CONNECT method", method: "CONNECT");
  check-invalid("header without a value", headers: #("A"));
  check-invalid("invalid header name", headers: #("A:", "b"));
  check-invalid("header value with a line end", headers: #("A", "b\r\nC: d"));
  check-invalid("header value that isn't a string", headers: #("A", 1));
  check-invalid("Content-Length header", headers: #("content-length", "1"));
  check-invalid("Transfer-Encoding header", headers: #("Transfer-Encoding", "chunked"));
  check-invalid("content type with a line end", content-type: "a\r\nb: c");
  check-invalid("timeout of 0", read-timeout: 0);
end test;

define test test-request-bodies ()
  call-with-server
    (method (server)
       add-route(server, "/", describe, methods: $all-methods);
     end,
     method (url, client)
       local method check-post (expected, body, #rest options)
               let response = apply(http-post, url, body, client: client, options);
               assert-true(expected = response.client-response-text,
                           "response is %=...", copy-sequence(expected, end: min(20, expected.size)));
             end;
       check-post("POST|#f|3|abc", as(<byte-vector>, #[97, 98, 99]));
       let form = make(<parameters>);
       add-parameter(form, "a", "1 2");
       add-parameter(form, "a", "&");
       check-post("POST|application/x-www-form-urlencoded|13|a=1%202&a=%26", form);
       check-post("POST|text/x|13|a=1%202&a=%26", form, content-type: "text/x");
       check-post("POST|text/y|13|a=1%202&a=%26", form, headers: #("content-type", "text/y"));
       let table = make(<string-table>);
       table["b"] := "c";
       check-post("POST|application/x-www-form-urlencoded|3|b=c", table);
       // Around the sizes at which bodies are divided. The server reads all of the body and
       // echoes it at the same time, so this also has to work while a response is arriving.
       for (size in #(1, 16383, 16384, 16385, 65536, 65537, 200000))
         let text = make-text(size);
         check-post(format-to-string("POST|#f|%d|%s", size, text), text);
         let expected = concatenate("POST|#f|#f|", text);
         check-post(expected, make(<string-stream>, contents: text));
       end;
       check-post("POST|#f|#f|", make(<string-stream>, contents: ""));
       check-post("POST|#f|#f|abc",
                  make(<sequence-stream>, contents: as(<byte-vector>, #[97, 98, 99])));
     end);
end test;

define test test-file-body ()
  let text = make-text(50000);
  let file = write-test-file("body", contents: text);
  call-with-server
    (method (server)
       add-route(server, "/", echo, methods: #("POST"));
     end,
     method (url, client)
       for (element-type in list(<byte>, <byte-character>))
         with-open-file (stream = file, element-type: element-type)
           let response = http-post(url, stream, client: client);
           assert-true(text = response.client-response-text);
         end;
       end;
     end);
end test;

// The server responds with an error without reading the body, and may never read it.
define test test-early-error-response ()
  let body = make-text(20000000);
  local method reject (sock)
          receive-request(sock);
          send-bytes(sock, response-text("413 Content Too Large", "no", "Content-Length: 2"));
          sleep(0.1);
        end;
  call-with-scripts
    (list(reject, reject),
     method (url, client)
       for (body in list(body, make(<string-stream>, contents: body)))
         let response = http-post(url, body, client: client);
         assert-equal($status-content-too-large, response.client-response-status);
         assert-equal("no", response.client-response-text);
         assert-equal(#[0, 0], connection-counts(client, url));
       end;
     end);
end test;

define test test-check-status ()
  call-with-server
    (method (server)
       add-route(server, "/bad", method (request, response)
                                   http-status-error($status-conflict, "try again");
                                 end);
       add-route(server, "/good", hello);
     end,
     method (url, client)
       let bad = concatenate(url, "/bad");
       assert-equal($status-conflict, http-get(bad, client: client).client-response-status);
       for (fn in list(http-get, open-http-response))
         let err = block ()
                     fn(bad, client: client, check-status: #t);
                     #f
                   exception (err :: <http-response-error>)
                     err
                   end;
         assert-true(err);
         let response = err.http-response-error-response;
         assert-equal($status-conflict, response.client-response-status);
         assert-equal("409 Conflict\ntry again\n", response.client-response-text);
       end;
       let response = http-get(concatenate(url, "/good"), client: client, check-status: #t);
       assert-equal($status-ok, response.client-response-status);
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

define function redirect-handler
    (status :: <integer>, url :: <byte-string>) => (handler :: <function>)
  method (request :: <request>, response :: <response>)
    send-redirect(response, url, status: status);
  end
end function;

define test test-redirects ()
  call-with-server
    (method (server)
       for (status in list($status-moved-permanently, $status-found, $status-see-other,
                           $status-temporary-redirect, $status-permanent-redirect))
         add-route(server, format-to-string("/%d", status), redirect-handler(status, "b/./c?d"),
                   methods: $all-methods);
       end;
       add-route(server, "/b/c", describe, methods: $all-methods);
     end,
     method (url, client)
       for (item in list(list("GET", $status-moved-permanently, "GET|#f|#f|"),
                         list("GET", $status-see-other, "GET|#f|#f|"),
                         list("GET", $status-permanent-redirect, "GET|#f|#f|"),
                         list("POST", $status-moved-permanently, "GET|#f|#f|"),
                         list("POST", $status-found, "GET|#f|#f|"),
                         list("POST", $status-see-other, "GET|#f|#f|"),
                         list("POST", $status-temporary-redirect, "POST|text/x|1|a"),
                         list("POST", $status-permanent-redirect, "POST|text/x|1|a"),
                         list("PUT", $status-found, "PUT|text/x|1|a"),
                         list("PUT", $status-see-other, "GET|#f|#f|"),
                         list("HEAD", $status-see-other, "")))
         let (method-name, status, expected) = apply(values, item);
         let body? = member?(method-name, #("POST", "PUT"), test: \=);
         let response = http-request(method-name, format-to-string("%s/%d", url, status),
                                     client: client,
                                     body: body? & "a",
                                     content-type: body? & "text/x");
         assert-equal(expected, response.client-response-text, "%s with status %d",
                      method-name, status);
         assert-equal(concatenate(url, "/b/c?d"), response.client-response-url);
       end;
       // A stream can't be sent again.
       let response = http-post(format-to-string("%s/%d", url, $status-temporary-redirect),
                                make(<string-stream>, contents: "a"), client: client);
       assert-equal($status-temporary-redirect, response.client-response-status);
       let response = http-get(format-to-string("%s/%d", url, $status-found),
                               client: client, follow-redirects: #f);
       assert-equal($status-found, response.client-response-status);
       assert-equal("b/./c?d", client-response-header(response, "Location"));
     end);
end test;

define test test-redirect-limit ()
  call-with-server
    (method (server)
       add-route(server, "/loop", redirect-handler($status-found, "/loop"));
       add-route(server, "/1", redirect-handler($status-found, "/2"));
       add-route(server, "/2", redirect-handler($status-found, "/3"));
       add-route(server, "/3", hello);
       add-route(server, "/ftp", redirect-handler($status-found, "ftp://a/"));
     end,
     method (url, client)
       assert-signals(<too-many-redirects-error>,
                      http-get(concatenate(url, "/loop"), client: client),
                      "endless redirect is an error");
       assert-equal("Hello, world!",
                    http-get(concatenate(url, "/1"), client: client).client-response-text);
       // One that can't be followed is returned.
       assert-equal($status-found,
                    http-get(concatenate(url, "/ftp"), client: client).client-response-status);
       assert-equal(#[1, 1], connection-counts(client, url));
     end,
     maximum-redirects: 2);
end test;

// Credentials must not be sent to another server, but are kept for the same one.
define test test-redirect-credentials ()
  local method describe-credentials (request, response)
          format(response, "%s|%s|%s|%s", request-header(request, "Authorization"),
                 request-header(request, "Cookie"), request-header(request, "X-A"),
                 request-host(request));
        end;
  let headers = #("Authorization", "secret", "Cookie", "a=b", "X-A", "1", "Host", "h");
  call-with-server
    (method (server)
       add-route(server, "/", describe-credentials);
       add-route(server, "/same", redirect-handler($status-found, "/"));
     end,
     method (other-url, _)
       call-with-server
         (method (server)
            add-route(server, "/", describe-credentials);
            add-route(server, "/same", redirect-handler($status-found, "/"));
            add-route(server, "/other",
                      redirect-handler($status-found, as(<byte-string>, other-url)));
          end,
          method (url, client)
            assert-equal("secret|a=b|1|h",
                         http-get(concatenate(url, "/same"), client: client, headers: headers)
                           .client-response-text);
            assert-equal("#f|#f|1|127.0.0.1",
                         http-get(concatenate(url, "/other"), client: client, headers: headers)
                           .client-response-text);
          end);
     end);
end test;

// The default client is used if none is given.
// The default client doesn't trust the certificate for the tests.
define test test-default-client (when: method () ~$tls? end)
  call-with-server
    (method (server)
       add-route(server, "/", hello);
     end,
     method (url, client)
       assert-equal("Hello, world!", http-get(url).client-response-text);
     end);
end test;
