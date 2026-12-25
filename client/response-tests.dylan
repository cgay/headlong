Module: http-client-test-suite


define test test-response-accessors ()
  call-with-scripts
    (list(respond(response-text("404 Nothing Here", "abc", "Content-Length: 3", "X-A: 1",
                                "x-a: 2"))),
     method (url, client)
       let response = http-get(concatenate(url, "/a?b#c"), client: client);
       assert-equal($status-not-found, response.client-response-status);
       assert-equal("Nothing Here", response.client-response-reason);
       assert-equal("1, 2", client-response-header(response, "X-A"));
       assert-false(client-response-header(response, "X-B"));
       assert-equal(3, response.client-response-headers.size);
       assert-equal(concatenate(url, "/a?b"), response.client-response-url);
       assert-equal("abc", response.client-response-text);
       assert-equal(#[97, 98, 99], as(<vector>, response.client-response-body));
       assert-true(response.client-response-trailers.empty?);
     end);
end test;

// Send each response in pieces, broken at every position.
define test test-response-in-pieces ()
  for (text in list($hello-response,
                    response-text("200 OK", lines("3;x", "Hel", "2", "lo", "0", "T: 1", ""),
                                  "Transfer-Encoding: chunked"),
                    concatenate(lines("HTTP/1.1 103 Early Hints", "Link: a", ""),
                                lines("HTTP/1.1 100 Continue", ""),
                                $hello-response)))
    let positions = range(from: 1, below: text.size);
    call-with-scripts
      (list(method (sock)
              for (position in positions)
                receive-request(sock);
                send-bytes(sock, text, end: position);
                sleep(0.001);
                send-bytes(sock, text, start: position);
              end;
              wait-for-close(sock);
            end),
       method (url, client)
         for (position in positions)
           assert-equal("Hello", http-get(url, client: client).client-response-text,
                        "response in two pieces, broken at %d", position);
         end;
         // All of them were on one connection, because the script handles only one.
         assert-equal(#[1, 1], connection-counts(client, url));
       end);
  end;
end test;

define test test-response-trailers ()
  call-with-scripts
    (list(respond(response-text("200 OK", lines("2", "ab", "0", "X-T: 1", ""),
                                "Transfer-Encoding: chunked"))),
     method (url, client)
       let response = http-get(url, client: client);
       assert-equal("1", header-value(response.client-response-trailers, "X-T"));
       assert-false(client-response-header(response, "X-T"));
     end);
end test;

define test test-body-until-close ()
  call-with-scripts
    (list(respond("HTTP/1.1 200 OK\r\n\r\nabc", "def"),
          respond("HTTP/1.0 200 OK\r\n\r\n")),
     method (url, client)
       assert-equal("abcdef", http-get(url, client: client).client-response-text);
       assert-equal("", http-get(url, client: client).client-response-text);
       assert-equal(#[0, 0], connection-counts(client, url));
     end);
end test;

define test test-incomplete-response ()
  let scripts
    = list(respond("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nabc"),
           respond("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n"),
           respond("HTTP/1.1 200 OK\r\nContent-Len"),
           respond());
  call-with-scripts
    (scripts,
     method (url, client)
       for (script in scripts, i from 0)
         assert-signals(<incomplete-response-error>, http-get(url, client: client),
                        "incomplete response %d is an error", i);
         assert-equal(#[0, 0], connection-counts(client, url));
       end;
     end);
end test;

define test test-invalid-response ()
  let texts = #("HTTP/2.0 200 OK\r\n\r\n",
                "HTTP/1.1 abc\r\n\r\n",
                "HTTP/1.1 200 OK\r\nA : b\r\n\r\n",
                "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nab",
                "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\na",
                "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nx\r\n");
  call-with-scripts
    (map(respond, texts),
     method (url, client)
       for (text in texts)
         assert-signals(<http-parse-error>, http-get(url, client: client),
                        "response %= is an error", text);
         assert-equal(#[0, 0], connection-counts(client, url));
       end;
     end);
end test;

define test test-response-limits ()
  let texts = list(response-text("200 OK", "abcdef", "Content-Length: 6"),
                   response-text("200 OK", lines("6", "abcdef", "0", ""),
                                 "Transfer-Encoding: chunked"),
                   "HTTP/1.1 200 OK\r\n\r\nabcdef");
  call-with-scripts
    (map(respond, texts),
     method (url, client)
       for (text in texts)
         assert-signals(<http-parse-error>, http-get(url, client: client),
                        "body of %= over the limit is an error", text);
       end;
     end,
     limits: make(<http-limits>, body-bytes: 5));
end test;

define test test-responses-without-body ()
  call-with-scripts
    (list(method (sock)
            for (text in #("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n",
                           "HTTP/1.1 204 No Content\r\n\r\n",
                           "HTTP/1.1 304 Not Modified\r\nContent-Length: 5\r\n\r\n"))
              receive-request(sock);
              send-bytes(sock, text);
            end;
            wait-for-close(sock);
          end),
     method (url, client)
       let response = http-head(url, client: client);
       assert-equal("5", client-response-header(response, "Content-Length"));
       assert-equal("", response.client-response-text);
       for (status in list($status-no-content, $status-not-modified))
         let response = http-get(url, client: client);
         assert-equal(status, response.client-response-status);
         assert-equal("", response.client-response-text);
       end;
     end);
end test;

define constant $lines :: <string> = "one\ntwo\r\n\r\nthree\rfour";

// Each piece has one byte, so everything has to work across pieces.
define function lines-in-chunks () => (text :: <string>)
  concatenate("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n",
              apply(concatenate,
                    map-as(<vector>,
                           method (char)
                             lines("1", make(<string>, size: 1, fill: char))
                           end,
                           $lines)),
              "0\r\n\r\n")
end function;

define test test-response-stream ()
  let text = lines-in-chunks();
  call-with-scripts
    (list(method (sock)
            for (i from 0 below 5)
              receive-request(sock);
              send-bytes(sock, text);
            end;
            wait-for-close(sock);
          end),
     method (url, client)
       with-http-response (response = url, client: client)
         assert-true(response.stream-open?);
         assert-false(response.stream-at-end?);
         for (expected in #("one", "two", "", "three"))
           let (line, newline?) = read-line(response);
           assert-equal(expected, line);
           assert-true(newline?);
         end;
         let (line, newline?) = read-line(response);
         assert-equal("four", line);
         assert-false(newline?);
         assert-true(response.stream-at-end?);
         assert-false(read-line(response, on-end-of-stream: #f));
         assert-false(read-element(response, on-end-of-stream: #f));
         assert-equal(#"end", peek(response, on-end-of-stream: #"end"));
         assert-false(read(response, 1, on-end-of-stream: #f));
         assert-equal("", read-to-end(response));
         assert-signals(<end-of-stream-error>, read-element(response),
                        "reading at the end is an error");
         assert-signals(<end-of-stream-error>, read-line(response),
                        "reading a line at the end is an error");
       end;
       with-http-response (response = url, client: client)
         assert-equal('o', peek(response));
         assert-equal('o', read-element(response));
         assert-equal("ne\ntw", read(response, 5));
         let bytes = make(<vector>, size: 4, fill: 'x');
         assert-equal(2, read-into!(response, 2, bytes, start: 1));
         assert-equal(#['x', 'o', '\r', 'x'], bytes);
         assert-signals(<incomplete-read-error>, read(response, 100),
                        "reading past the end is an error");
       end;
       with-http-response (response = url, client: client)
         assert-equal($lines, read-to-end(response));
       end;
       with-http-response (response = url, client: client)
         read(response, 4);
         assert-equal(copy-sequence($lines, start: 4), response.client-response-text);
         // It can still be read as a stream, and got again.
         assert-equal("two", read-line(response));
         assert-equal(copy-sequence($lines, start: 4), response.client-response-text);
       end;
       // The low-level interface.
       with-http-response (response = url, client: client)
         let parts = make(<stretchy-vector>);
         iterate loop ()
           let (data, bpos, epos) = read-body-bytes(response);
           if (bpos < epos)
             add!(parts, map-as(<string>, curry(as, <character>),
                                copy-sequence(data, start: bpos, end: epos)));
             loop();
           end;
         end;
         assert-equal($lines, apply(concatenate, parts));
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;

define test test-closed-response ()
  call-with-server
    (method (server)
       add-route(server, "/", hello);
     end,
     method (url, client)
       let response = open-http-response(url, client: client);
       close(response);
       assert-false(response.stream-open?);
       assert-signals(<stream-closed-error>, read-line(response),
                      "reading a closed response is an error");
       assert-signals(<stream-closed-error>, client-response-text(response),
                      "getting the text of a closed response is an error");
       close(response);         // Does nothing.
       let response = with-http-response (response = url, client: client)
                        response.client-response-text;
                        response
                      end;
       assert-equal("Hello, world!", response.client-response-text);
     end);
end test;

// Closing a response before its end lets the connection be used again only if that doesn't mean
// waiting for the rest.
define test test-close-early ()
  call-with-scripts
    (list(method (sock)
            receive-request(sock);
            send-bytes(sock, $hello-response);
            receive-request(sock);
            send-bytes(sock, "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nabc");
            wait-for-close(sock);
          end,
          method (sock)
            receive-request(sock);
            send-bytes(sock, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2");
            wait-for-close(sock);
          end),
     method (url, client)
       with-http-response (response = url, client: client)
         assert-equal('H', read-element(response));
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
       for (i from 0 below 2)
         with-http-response (response = url, client: client)
           assert-equal("abc", read(response, 3));
         end;
         assert-equal(#[0, 0], connection-counts(client, url));
       end;
     end);
end test;

define test test-large-response ()
  let text = make-text(3000000);
  call-with-server
    (method (server)
       add-route(server, "/length", method (request, response)
                                      send-response(response, text);
                                    end);
       add-route(server, "/chunked", method (request, response)
                                       write(response, text);
                                     end);
     end,
     method (url, client)
       for (path in #("/length", "/chunked"))
         let response = http-get(concatenate(url, path), client: client);
         assert-true(text = response.client-response-text, "response from %s is right", path);
         with-http-response (response = concatenate(url, path), client: client)
           assert-true(text = read(response, text.size), "stream from %s is right", path);
         end;
       end;
       assert-equal(#[1, 1], connection-counts(client, url));
     end);
end test;
