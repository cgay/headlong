Module: http-server-test-suite


// Return the response to a GET (or other) request for which `fn` is the handler.
define function reply-from
    (fn :: <function>, #key method-name = "GET", version = "1.1") => (reply :: <reply>)
  call-with-server
    (method (server)
       add-route(server, "/", fn);
     end,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, lines(concatenate(method-name, " / HTTP/", version), "Host: a", ""));
         receive-reply(sock, head?: method-name = "HEAD")
       end
     end)
end function;

define test test-simple-response ()
  let reply = reply-from(hello);
  assert-equal($status-ok, reply.reply-status);
  assert-equal("Hello, world!", reply.reply-body);
  assert-equal("13", reply-header(reply, "content-length"));
  assert-equal("text/plain", reply-header(reply, "content-type"));
  assert-equal("Sun, 06 Nov 1994 08:49:37 GMT".size, reply-header(reply, "date").size);
  assert-false(reply-header(reply, "transfer-encoding"));
end test;

define test test-response-head ()
  let reply = reply-from(method (request, response)
                           response-status(response) := $status-not-found;
                           response-header(response, "X-A") := "1";
                           response-header(response, "X-B") := "";
                           response-header(response, "x-a") := "2";
                           response-header(response, "Date") := "today";
                           format(response, "%s %s %s", response.response-status,
                                  response-header(response, "X-a"),
                                  response-header(response, "X-C"));
                         end);
  assert-equal($status-not-found, reply.reply-status);
  assert-equal("404 2 #f", reply.reply-body);
  assert-equal("2", reply-header(reply, "x-a"));
  assert-equal("", reply-header(reply, "x-b"));
  assert-equal("today", reply-header(reply, "date"));
end test;

define test test-invalid-response-head ()
  let classes = make(<stretchy-vector>);
  local method try (name, value)
          add!(classes, name);
        end;
  reply-from(method (request, response)
               for (item in #(#("", "a"), #("A B", "a"), #("A:", "a"), #("A\r\nB", "a"),
                              #("A", "a\r\nB: c"), #("A", "a\n"), #("A", "a\0"),
                              #("Content-Length", "5"), #("transfer-encoding", "chunked"),
                              #("Connection", "close")))
                 add!(classes,
                      error-class(method ()
                                    response-header(response, item[0]) := item[1];
                                  end));
               end;
               for (status in #(0, 100, 199, 600))
                 add!(classes,
                      error-class(method () response-status(response) := status end));
               end;
             end);
  assert-equal(14, classes.size);
  assert-true(every?(curry(\==, <http-server-error>), classes),
              "invalid header fields and status codes are errors: %=", classes);
end test;

define constant $long-string :: <byte-string>
  = begin
      let string = make(<byte-string>, size: 50000);
      for (i from 0 below string.size)
        string[i] := as(<character>, as(<integer>, 'a') + modulo(i, 26));
      end;
      string
    end;

define test test-chunked-response ()
  let reply = reply-from(method (request, response)
                           write(response, $long-string);
                         end);
  assert-true($long-string = reply.reply-body);
  assert-equal("chunked", reply-header(reply, "transfer-encoding"));
  assert-false(reply-header(reply, "content-length"));
  assert-equal(4, reply.reply-chunk-count);

  let reply = reply-from(method (request, response)
                           for (i from 0 below $long-string.size)
                             write-element(response, $long-string[i]);
                           end;
                         end);
  assert-true($long-string = reply.reply-body);
end test;

define test test-largest-buffered-response ()
  let reply = reply-from(method (request, response)
                           write(response, $long-string, end: 16384);
                         end);
  assert-equal("16384", reply-header(reply, "content-length"));
end test;

define test test-force-output ()
  let reply = reply-from(method (request, response)
                           write(response, "one");
                           force-output(response);
                           force-output(response); // Must not send an empty chunk.
                           write(response, #[116, 119, 111]);
                           write(response, #('!', 33));
                         end);
  assert-equal("onetwo!!", reply.reply-body);
  assert-equal(2, reply.reply-chunk-count);
end test;

define test test-response-to-old-client ()
  let reply = reply-from(method (request, response)
                           write(response, $long-string);
                         end,
                         version: "1.0");
  assert-false(reply-header(reply, "transfer-encoding"));
  assert-equal("close", reply-header(reply, "connection"));
  assert-true($long-string = reply.reply-body);
end test;

define test test-send-response ()
  for (size in #(0, 13, 16384, 16385, 50000))
    let body = copy-sequence($long-string, end: size);
    let reply = reply-from(method (request, response)
                             send-response(response, body);
                           end);
    assert-equal(integer-to-string(size), reply-header(reply, "content-length"));
    assert-true(body = reply.reply-body, "body of %d bytes", size);
  end;
  let reply = reply-from(method (request, response)
                           send-response(response, as(<byte-vector>, #[97, 98, 99, 100]),
                                         start: 1, end: 3);
                         end);
  assert-equal("bc", reply.reply-body);
end test;

define test test-too-late ()
  let classes = make(<stretchy-vector>);
  local method try (fn)
          add!(classes, error-class(fn));
        end;
  reply-from(method (request, response)
               write(response, "a");
               try(method () send-response(response, "b") end);
               force-output(response);
               try(method () response-status(response) := $status-ok end);
               try(method () response-header(response, "A") := "b" end);
             end);
  reply-from(method (request, response)
               send-response(response, "a");
               try(method () send-response(response, "b") end);
               try(method () write(response, "b") end);
               try(method () write-element(response, 'b') end);
               try(method () force-output(response) end);
             end);
  assert-equal(7, classes.size);
  assert-true(every?(curry(\==, <http-server-error>), classes),
              "changes after the response is sent are errors: %=", classes);
end test;

// The fields must be the same as for GET, but there's no body.
define test test-head-request ()
  local method verify (fn, name, value)
          call-with-server
            (method (server) add-route(server, "/", fn) end,
             method (port)
               with-socket (sock = connect-to(port))
                 for (i from 0 below 2)
                   send-bytes(sock, request-text("HEAD /"));
                   let reply = receive-reply(sock, head?: #t);
                   assert-equal($status-ok, reply.reply-status);
                   assert-equal(value, reply-header(reply, name));
                 end;
               end;
             end);
        end;
  verify(hello, "content-length", "13");
  verify(method (request, response) send-response(response, $long-string) end,
         "content-length", "50000");
  verify(method (request, response) write(response, $long-string) end,
         "transfer-encoding", "chunked");
end test;

define test test-status-without-body ()
  for (status in list($status-no-content, $status-not-modified, $status-reset-content),
       length in #(#f, #f, "0"))
    call-with-server
      (method (server)
         add-route(server, "/",
                   method (request, response)
                     response-status(response) := status;
                     write(response, "This must not be sent.");
                   end);
       end,
       method (port)
         with-socket (sock = connect-to(port))
           for (i from 0 below 2)
             send-bytes(sock, request-text("GET /"));
             let reply = receive-reply(sock);
             assert-equal(status, reply.reply-status);
             assert-equal(length, reply-header(reply, "content-length"));
             assert-false(reply-header(reply, "transfer-encoding"));
           end;
         end;
       end);
  end;
end test;

define test test-repeated-response-header ()
  let reply = reply-from(method (request, response)
                           add-response-cookie(response, "a", "1", path: "/");
                           add-response-cookie(response, "b", "2", http-only?: #f,
                                               same-site: #f);
                         end);
  assert-equal("a=1; Path=/; HttpOnly; SameSite=Lax\nb=2", reply-header(reply, "set-cookie"));
end test;

define test test-send-redirect ()
  let reply = reply-from(method (request, response) send-redirect(response, "/a?b") end);
  assert-equal($status-found, reply.reply-status);
  assert-equal("/a?b", reply-header(reply, "location"));
  assert-equal("0", reply-header(reply, "content-length"));
  let reply = reply-from(method (request, response)
                           send-redirect(response, "/", status: $status-see-other);
                         end);
  assert-equal($status-see-other, reply.reply-status);
  let classes = make(<stretchy-vector>);
  reply-from(method (request, response)
               for (fn in list(method () send-redirect(response, "/", status: $status-ok) end,
                               method () send-redirect(response, "/\r\nA: b") end))
                 add!(classes, error-class(fn));
               end;
             end);
  assert-equal(list(<http-server-error>, <http-server-error>), as(<list>, classes),
               "invalid redirects are errors");
end test;

define test test-http-status-error ()
  let log = make(<string-log-target>);
  call-with-server
    (method (server)
       add-hello(server);
       add-route(server, "/error",
                 method (request, response)
                   response-header(response, "X-A") := "b";
                   http-status-error($status-conflict, "it's %s", "taken");
                 end);
     end,
     method (port)
       with-socket (sock = connect-to(port))
         send-bytes(sock, request-text("GET /error"));
         let reply = receive-reply(sock);
         assert-equal($status-conflict, reply.reply-status);
         assert-equal("409 Conflict\nit's taken\n", reply.reply-body);
         assert-false(reply-header(reply, "x-a"));
         send-bytes(sock, request-text("GET /hello"));
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
       end;
     end,
     log: make(<log>, name: "test-http-status-error", targets: list(log), additive?: #f));
  assert-equal("", log.logged-text, "it isn't logged as an error in the handler");
  assert-signals(<http-server-error>, http-status-error($status-ok, "ok"),
                 "status that isn't an error is an error");
end test;
