Module: http-server-test-suite


// Start a server with an access log, call `fn` with the port, stop the server, and return the
// lines of the log, in order of the paths in them.
define function log-lines
    (add-routes :: <function>, fn :: <function>, #rest log-options) => (lines :: <sequence>)
  let stream = make(<string-stream>, direction: #"output");
  call-with-server(add-routes, fn,
                   access-log: apply(make, <access-log>, stream: stream, log-options));
  let text = stream-contents(stream);
  assert-true(empty?(text) | ends-with?(text, "\n"));
  split(text, '\n', remove-if-empty?: #t)
end function;

// Check that a line has a valid date, and return the parts before and after it.
define function split-log-line (line :: <string>) => (start :: <string>, rest :: <string>)
  let bpos = position(line, '[');
  let epos = position(line, ']');
  let date = copy-sequence(line, start: bpos + 1, end: epos);
  assert-equal(26, date.size, "date in %=", line);
  assert-equal(date.size, size("10/Oct/2000:13:55:36 -0700"));
  values(copy-sequence(line, end: bpos), copy-sequence(line, start: epos + 1))
end function;

define test test-access-log ()
  let lines
    = log-lines(method (server)
                  add-echo(server);
                  add-route(server, "/long",
                            method (request, response) write(response, $long-string) end);
                  add-route(server, "/late",
                            method (request, response)
                              write(response, "abc");
                              force-output(response);
                              error("this error is expected in test-access-log");
                            end);
                end,
                method (port)
                  // One connection, so that the entries are in order.
                  with-socket (sock = connect-to(port))
                    local method request (text, #key head?)
                            send-bytes(sock, text);
                            receive-reply(sock, head?: head?);
                          end;
                    request(request-text("GET /hello?a=b"));
                    request(request-text("HEAD /hello", "User-Agent: me"), head?: #t);
                    request(request-text("GET /long", "Referer: http://a/\"\\\<e9>"));
                    request(request-text("GET /missing"));
                    // The body overwrites the buffer that had the head.
                    request(concatenate(request-text("POST /hello", "Content-Length: 20000",
                                                     "User-Agent: you"),
                                        make(<byte-string>, size: 20000, fill: 'x')));
                    request(concatenate(request-text("POST /echo", "Content-Length: 4"), "body"));
                    send-bytes(sock, request-text("GET /late"));
                    receive-to-end(sock);
                  end;
                  // Only one entry each for these.
                  reply-to(port, "GET / HTTP/1.1\r\nbad\r\n\r\n");
                  // A connection with no request has none.
                  close(connect-to(port));
                end);
  let expected
    = #("\"GET /hello?a=b HTTP/1.1\" 200 13 \"-\" \"-\"",
        "\"HEAD /hello HTTP/1.1\" 200 - \"-\" \"me\"",
        "\"GET /long HTTP/1.1\" 200 50000 \"http://a/\\x22\\x5c\\xe9\" \"-\"",
        "\"GET /missing HTTP/1.1\" 404 14 \"-\" \"-\"",
        "\"POST /hello HTTP/1.1\" 405 23 \"-\" \"you\"",
        "\"POST /echo HTTP/1.1\" 200 4 \"-\" \"-\"",
        "\"GET /late HTTP/1.1\" 200 3 \"-\" \"-\"",
        "\"-\" 400 16 \"-\" \"-\"");
  assert-equal(expected.size, lines.size);
  // The last one was on another connection.
  local method invalid? (line) ends-with?(line, expected.last) end;
  let lines = concatenate(choose(complement(invalid?), lines), choose(invalid?, lines));
  for (line in lines, text in expected)
    let (start, rest) = split-log-line(line);
    assert-equal("127.0.0.1 - - ", start);
    assert-equal(concatenate(" ", text), rest);
  end;
end test;

define test test-common-log-format ()
  let lines = log-lines(add-hello,
                        method (port) reply-to(port, request-text("GET /hello")) end,
                        format: #"common");
  assert-equal(1, lines.size);
  let (_, rest) = split-log-line(lines[0]);
  assert-equal(" \"GET /hello HTTP/1.1\" 200 13", rest);
end test;

define test test-many-log-entries ()
  let lines = log-lines(add-hello,
                        method (port)
                          let threads
                            = map(method (_)
                                    make(<thread>,
                                         function: method ()
                                                     with-socket (sock = connect-to(port))
                                                       for (i from 0 below 200)
                                                         send-bytes(sock,
                                                                    request-text("GET /hello"));
                                                         receive-reply(sock);
                                                       end;
                                                     end;
                                                   end)
                                  end,
                                  range(below: 10));
                          do(join-thread, threads);
                        end);
  assert-equal(2000, lines.size);
  assert-true(every?(rcurry(ends-with?, "\"GET /hello HTTP/1.1\" 200 13 \"-\" \"-\""), lines));
end test;

define test test-access-log-file ()
  let file = write-test-file("access.log", contents: "existing\n");
  call-with-server(add-hello,
                   method (port)
                     reply-to(port, request-text("GET /hello"));
                   end,
                   access-log: make(<access-log>, file: as(<string>, file)));
  let text = with-open-file (stream = file) read-to-end(stream) end;
  assert-true(starts-with?(text, "existing\n127.0.0.1 "), "entries are appended to the file");
  assert-equal(2, count(text, curry(\==, '\n')));
end test;

define function count (sequence :: <sequence>, test :: <function>) => (count :: <integer>)
  size(choose(test, sequence))
end function;

define test test-invalid-access-log ()
  assert-signals(<http-server-error>, make(<access-log>),
                 "access log without a file or stream is an error");
  // The port must not remain in use if the log can't be opened.
  let server = make(<http-server>,
                    listeners: #("127.0.0.1:0"),
                    access-log: make(<access-log>, file: "/no/such/directory/log"));
  assert-signals(<error>, start-server(server), "log file that can't be opened is an error");
  assert-equal(0, server.http-server-ports.size);
end test;

define test test-put-escaped ()
  for (item in #(#("abc ~", "abc ~"), #("a\"b\\c", "a\\x22b\\x5cc"), #("\n\0\<7f>\<ff>",
                                                                     "\\x0a\\x00\\x7f\\xff")))
    let buffer = make(<byte-buffer>);
    put-escaped(buffer, item[0]);
    assert-equal(item[1], map-as(<byte-string>, curry(as, <character>),
                                 copy-sequence(buffer.%bytes, end: buffer.%count)));
  end;
end test;

// Errors in handlers are written to the log that was given to the server.
define test test-error-log ()
  let target = make(<string-log-target>);
  call-with-server
    (method (server)
       add-route(server, "/", method (request, response) error("this 100%s is expected") end);
     end,
     method (port)
       assert-equal($status-internal-server-error,
                    reply-to(port, request-text("GET /")).reply-status,
                    "handler error gives 500 error");
     end,
     log: make(<log>, name: "test-error-log", targets: list(target), additive?: #f));
  let text = target.logged-text;
  assert-true(find-substring(text, "error in the handler for GET /: "), "%= is logged", text);
end test;
