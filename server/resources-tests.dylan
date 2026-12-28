Module: http-server-test-suite


define class <counter> (<resource>)
  slot counter-value :: <integer> = 0;
end class;

define method respond-to-get
    (counter :: <counter>, request :: <request>, response :: <response>,
     #key name :: <string> = "nobody")
 => ()
  format(response, "%s: %d", name, counter.counter-value);
end method;

define method respond-to-post
    (counter :: <counter>, request :: <request>, response :: <response>, #key name) => ()
  counter.counter-value := counter.counter-value + 1;
  response-status(response) := $status-no-content;
end method;

// Inherits the methods above.
define class <erasable-counter> (<counter>) end;

define method respond-to-delete
    (counter :: <erasable-counter>, request :: <request>, response :: <response>, #key name)
 => ()
  counter.counter-value := 0;
end method;

define class <useless-resource> (<resource>) end;

define test test-resource ()
  call-with-server
    (method (server)
       add-route(server, "/a/{name?}", make(<counter>));
       add-route(server, "/b/{name?}", make(<erasable-counter>));
     end,
     method (port)
       local
         method reply (start) reply-to(port, request-text(start)) end,
         method body (path) reply(concatenate("GET ", path)).reply-body end;
       for (path in #("/a", "/b"))
         assert-equal("nobody: 0", body(path));
         assert-equal($status-no-content, reply(concatenate("POST ", path)).reply-status);
         assert-equal("me: 1", body(concatenate(path, "/me")));
       end;
       assert-equal($status-ok, reply("DELETE /b").reply-status);
       assert-equal("nobody: 0", body("/b"));
       let reply-a = reply("DELETE /a");
       assert-equal($status-method-not-allowed, reply-a.reply-status,
                    "method that the resource doesn't have gives 405 error");
       assert-equal("GET, POST, HEAD, OPTIONS", reply-header(reply-a, "allow"));
       assert-equal("GET, POST, DELETE, HEAD, OPTIONS",
                    reply-header(reply("OPTIONS /b"), "allow"));
     end);
end test;

define test test-invalid-resources ()
  let server = make(<http-server>, listeners: #());
  assert-signals(<http-server-error>, add-route(server, "/", make(<useless-resource>)),
                 "resource without any methods is an error");
  assert-signals(<http-server-error>, add-route(server, "/{other}", make(<counter>)),
                 "resource that doesn't accept a path variable is an error");
  assert-signals(<http-server-error>, add-route(server, "/", make(<counter>), methods: #("GET")),
                 "giving the methods of a resource is an error");
end test;
