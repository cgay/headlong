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

       for (start in #("GET /c", "GET /A", "GET /a/b", "POST /c", "CONNECT a:1"))
         assert-equal($status-not-found, reply-to(port, request-text(start)).reply-status,
                      "%s gives 404 error", start);
       end;

       let reply = reply-to(port, request-text("DELETE /a"));
       assert-equal($status-method-not-allowed, reply.reply-status,
                    "method without a route gives 405 error");
       assert-equal("GET, POST, PUT, HEAD, OPTIONS", reply-header(reply, "allow"));
       // Methods are case-sensitive.
       let reply = reply-to(port, request-text("delete /b"));
       assert-equal($status-method-not-allowed, reply.reply-status,
                    "method in lowercase gives 405 error");
       assert-equal("HEAD, DELETE, OPTIONS", reply-header(reply, "allow"));
     end);
end test;

// Start a server with a route for each of `paths`, whose handler responds with the path and the
// values of any variables named a, b and c. Then make requests and check the bodies.
define function verify-routes (paths :: <sequence>, #rest expected) => ()
  call-with-server
    (method (server)
       for (path in paths)
         add-route(server, path,
                   method (request, response, #key a = "-", b = "-", c = "-")
                     local method describe (value)
                             if (instance?(value, <string>)) value else join(value, "|") end
                           end;
                     format(response, "%s %s,%s,%s", path, describe(a), describe(b), describe(c));
                   end);
       end;
     end,
     method (port)
       for (i from 0 below expected.size by 2)
         let path = expected[i];
         let reply = reply-to(port, request-text(concatenate("GET ", path)));
         let body = expected[i + 1];
         if (body)
           assert-equal(body, reply.reply-body, "GET %s", path);
         else
           assert-equal($status-not-found, reply.reply-status, "GET %s gives 404 error", path);
         end;
       end;
     end);
end function;

define test test-path-variables ()
  verify-routes(#("/x/{a}", "/x/{a}/y/{b}", "/{a}/{b}/{c}"),
                "/x/1", "/x/{a} 1,-,-",
                "/x/1/y/2", "/x/{a}/y/{b} 1,2,-",
                "/x/1/2", "/{a}/{b}/{c} x,1,2",
                "/x/", #f,
                "/x", #f,
                "/x/1/", #f,
                "/x/1/y/2/3", #f);
end test;

define test test-optional-variable ()
  verify-routes(#("/x/{a?}", "/y/{a}/{b?}"),
                "/x/1", "/x/{a?} 1,-,-",
                "/x/", "/x/{a?} -,-,-",
                "/x", "/x/{a?} -,-,-",
                "/x/1/2", #f,
                "/y/1/2", "/y/{a}/{b?} 1,2,-",
                "/y/1", "/y/{a}/{b?} 1,-,-",
                "/y/", #f);
end test;

define test test-rest-variables ()
  verify-routes(#("/x/{a*}", "/y/{a+}", "/z/{a}/{b*}"),
                "/x", "/x/{a*} ,-,-",
                "/x/", "/x/{a*} ,-,-",
                "/x/1", "/x/{a*} 1,-,-",
                "/x/1/2//3/", "/x/{a*} 1|2||3|,-,-",
                "/y", #f,
                "/y/", #f,
                "/y/1/2", "/y/{a+} 1|2,-,-",
                "/z/1", "/z/{a}/{b*} 1,,-",
                "/z/1/2/3", "/z/{a}/{b*} 1,2|3,-");
  verify-routes(#("/{a*}"),
                "/", "/{a*} ,-,-",
                "/1/2", "/{a*} 1|2,-,-");
end test;

// A literal segment wins over a variable, but if that leads nowhere the variable is tried.
define test test-route-precedence ()
  verify-routes(#("/{a*}", "/", "/x/y", "/x/{a}", "/x/{a}/z", "/{a}/y/w", "/v/{a?}", "/v"),
                "/", "/ -,-,-",
                "/x", "/{a*} x,-,-",
                "/x/y", "/x/y -,-,-",
                "/x/1", "/x/{a} 1,-,-",
                "/x/y/z", "/x/{a}/z y,-,-",
                "/x/y/w", "/{a}/y/w x,-,-",
                "/x/y/1", "/{a*} x|y|1,-,-",
                "/v", "/v -,-,-",
                "/v/", "/v/{a?} -,-,-",
                "/v/1", "/v/{a?} 1,-,-");
end test;

// Segments are decoded after the path is split.
define test test-route-escapes ()
  verify-routes(#("/x y/{a}", "/%7Ez", "/r/{a*}"),
                "/x%20y/1%2F2%3f", "/x y/{a} 1/2?,-,-",
                "/%78%20y/1+2", "/x y/{a} 1+2,-,-",
                "/~z", "/%7Ez -,-,-",
                "/%7ez", "/%7Ez -,-,-",
                "/r/%2f/%2E%2E", "/r/{a*} /|..,-,-",
                "/r%2F1", #f);
  call-with-server
    (method (server) add-route(server, "/{a}", method (request, response, #key a) end) end,
     method (port)
       with-socket (sock = connect-to(port))
         for (path in #("/%", "/%4", "/%zz"))
           send-bytes(sock, request-text(concatenate("GET ", path)));
           assert-equal($status-bad-request, receive-reply(sock).reply-status,
                        "invalid escape in %s gives 400 error", path);
         end;
       end;
     end);
end test;

// Enough children to need a binary search.
define test test-many-routes ()
  let paths = map(method (i) format-to-string("/%x", modulo(i * 37, 101)) end, range(below: 101));
  apply(verify-routes, paths,
        "/zz", #f, "/-", #f,
        reduce(method (list, path)
                 pair(path, pair(concatenate(path, " -,-,-"), list))
               end,
               #(), paths));
end test;

define test test-options ()
  call-with-server
    (method (server)
       add-hello(server);
       add-route(server, "/custom",
                 method (request, response) write(response, "custom") end,
                 methods: #("OPTIONS"));
     end,
     method (port)
       let reply = reply-to(port, request-text("OPTIONS /hello"));
       assert-equal($status-no-content, reply.reply-status);
       assert-equal("GET, HEAD, OPTIONS", reply-header(reply, "allow"));
       assert-equal($status-no-content, reply-to(port, request-text("OPTIONS *")).reply-status);
       assert-equal("custom", reply-to(port, request-text("OPTIONS /custom")).reply-body);
       assert-equal($status-not-found, reply-to(port, request-text("OPTIONS /x")).reply-status,
                    "OPTIONS for a missing path gives 404 error");
     end);
end test;

define test test-query-method ()
  local method reply (#rest header-lines)
          apply(reply-with, echo, "QUERY /", header-lines)
        end;
  assert-equal($status-bad-request, reply("Content-Length: 0").reply-status,
               "QUERY without a content type gives 400 error");
  assert-equal($status-ok, reply("Content-Length: 0", "Content-Type: a/b").reply-status);
end test;

define test test-invalid-routes ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0"));
  let handler = method (request, response, #key b, c) end;
  add-route(server, "/a", handler);
  add-route(server, "/v/{b}", handler);
  add-route(server, "/o/{b?}", handler);
  for (path in #("", "a", "/b?c", "/b#c", "/{}", "/{b", "/b}", "/x{b}", "/{b}x", "/{b c}", "/{?}",
                 "/{b*}/c", "/{b?}/c", "/{b+}/{c}", "/{b}/{b}", "/%zz"))
    assert-signals(<http-server-error>, add-route(server, path, handler),
                   "invalid path %= is an error", path);
  end;
  for (path in #("/a", "/v/{c}", "/o/{c}", "/o/{c*}", "/%61"))
    assert-signals(<http-server-error>, add-route(server, path, handler),
                   "route for %= conflicts with another", path);
  end;
  assert-signals(<http-server-error>, add-route(server, "/b", hello, methods: #()),
                 "route without methods is an error");
  assert-signals(<http-server-error>, add-route(server, "/b/{b}", hello),
                 "handler that doesn't accept a path variable is an error");
  assert-signals(<http-server-error>, add-route(server, "/b", method (request) end),
                 "handler with too few parameters is an error");
  start-server(server);
  assert-signals(<http-server-error>, add-route(server, "/b", hello),
                 "adding a route after the server is started is an error");
  assert-signals(<http-server-error>, add-virtual-host(server, #("a")),
                 "adding a virtual host after the server is started is an error");
  stop-server(server);
end test;

define test test-route-url ()
  let server = make(<http-server>, listeners: #());
  let handler = method (request, response, #key a, b) end;
  add-route(server, "/", handler, name: "root");
  add-route(server, "/x y/{a}/{b?}", handler, name: "optional");
  add-route(server, "/r/{a*}", handler, name: "any");
  add-route(server, "/s/{a+}", handler, name: "some");
  assert-equal("/", route-url(server, "root"));
  assert-equal("/x%20y/1", route-url(server, "optional", a: 1));
  assert-equal("/x%20y/a%2F%3F/b@c", route-url(server, "optional", a: "a/?", b: "b@c"));
  assert-equal("/r", route-url(server, "any"));
  assert-equal("/r/1/2%20", route-url(server, "any", a: #("1", "2 ")));
  assert-equal("/s/1", route-url(server, "some", a: #("1")));
  assert-signals(<http-server-error>, route-url(server, "missing"),
                 "missing route is an error");
  assert-signals(<http-server-error>, route-url(server, "optional"),
                 "missing variable is an error");
  assert-signals(<http-server-error>, route-url(server, "some", a: #()),
                 "empty value is an error");
  assert-signals(<http-server-error>, route-url(server, "any", b: "1"),
                 "unknown variable is an error");
  assert-signals(<http-server-error>, route-url(server, "optional", a: 1.5),
                 "value that isn't a string or integer is an error");
  assert-signals(<http-server-error>, add-route(server, "/y", handler, name: "any"),
                 "duplicate name is an error");
end test;

define test test-virtual-hosts ()
  local method respond-with (text)
          method (request, response) write(response, text) end
        end;
  call-with-server
    (method (server)
       let host = add-virtual-host(server, #("Example.com", "www.example.com", "[::1]"));
       add-route(host, "/", respond-with("example"));
       add-route(server, "/", respond-with("default"));
       add-route(server, "/a", respond-with("default a"));
       assert-signals(<http-server-error>, add-virtual-host(server, #("WWW.example.com")),
                      "duplicate virtual host is an error");
       for (names in #(#(), #(""), #("a:80"), #("a/b")))
         assert-signals(<http-server-error>, add-virtual-host(server, names),
                        "virtual host with names %= is an error", names);
       end;
     end,
     method (port)
       local method body (target, host)
               let text = concatenate(lines(concatenate("GET ", target, " HTTP/1.1"),
                                            concatenate("Host: ", host)),
                                      "\r\n");
               let reply = reply-to(port, text);
               if (reply.reply-status == $status-ok) reply.reply-body else reply.reply-status end
             end;
       for (host in #("example.com", "EXAMPLE.com:8080", "www.example.com", "[::1]",
                      "[::1]:8080"))
         assert-equal("example", body("/", host), "Host: %s", host);
       end;
       for (host in #("other.com", "example.com.other", "", "[::2]"))
         assert-equal("default", body("/", host), "Host: %s", host);
       end;
       assert-equal($status-not-found, body("/a", "example.com"),
                    "path that only the default host has gives 404 error");
       // The host in the target takes precedence.
       assert-equal("example", body("http://example.com:80/", "other.com"));
       assert-equal("default", body("http://other.com/", "example.com"));
     end);
end test;
