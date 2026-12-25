Module: http-server-test-suite


define test test-routes ()
  local method handler-for (text)
          method (request, response) write(response, text) end
        end;
  call-with-server
    (method (server)
       add-route(server, "/", handler-for("root"));
       add-route(server, "/a", handler-for("get a"));
       add-route(server, "/a", handler-for("post or put a"), methods: #("POST", "PUT"));
       add-route(server, "/a/", handler-for("a slash"));
       add-route(server, "/b", handler-for("head b"), methods: #("HEAD", "DELETE"));
     end,
     method (port)
       local method body (start) reply-to(port, request-text(start)).reply-body end;
       assert-equal("root", body("GET /"));
       assert-equal("get a", body("GET /a"));
       assert-equal("get a", body("GET /a?b=c"));
       assert-equal("post or put a", body("POST /a"));
       assert-equal("post or put a", body("PUT /a"));
       assert-equal("a slash", body("GET /a/"));

       for (start in #("GET /c", "GET /A", "GET /a/b", "POST /c", "OPTIONS *", "CONNECT a:1"))
         assert-equal($status-not-found, reply-to(port, request-text(start)).reply-status,
                      "%s gives 404 error", start);
       end;

       let reply = reply-to(port, request-text("DELETE /a"));
       assert-equal($status-method-not-allowed, reply.reply-status,
                    "method without a route gives 405 error");
       assert-equal("GET, POST, PUT, HEAD", reply-header(reply, "allow"));
       // Methods are case-sensitive.
       let reply = reply-to(port, request-text("delete /b"));
       assert-equal($status-method-not-allowed, reply.reply-status,
                    "method in lowercase gives 405 error");
       assert-equal("HEAD, DELETE", reply-header(reply, "allow"));
     end);
end test;

define test test-invalid-routes ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0"));
  add-route(server, "/a", hello);
  for (path in #("", "a", "/{b}", "/b?c", "/b#c"))
    assert-signals(<http-server-error>, add-route(server, path, hello),
                   "invalid path %= is an error", path);
  end;
  assert-signals(<http-server-error>, add-route(server, "/a", hello),
                 "duplicate route is an error");
  assert-signals(<http-server-error>, add-route(server, "/b", hello, methods: #()),
                 "route without methods is an error");
  start-server(server);
  assert-signals(<http-server-error>, add-route(server, "/b", hello),
                 "adding a route after the server is started is an error");
  stop-server(server);
end test;
