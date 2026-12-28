Module: http-server-test-suite


// Respond with everything in a form.
define function describe-form (request :: <request>, response :: <response>) => ()
  let (parameters, files) = request-form(request, maximum-bytes: 1000);
  do-parameters(method (name, value) format(response, "%s=%s,", name, value) end, parameters);
  for (file in files)
    format(response, "%s:%s:%s:%s,", file.form-file-name, file.form-file-filename,
           file.form-file-content-type, map-as(<byte-string>, curry(as, <character>),
                                               file.form-file-contents));
  end;
end function;

define function add-form-routes (server :: <http-server>) => ()
  add-hello(server);
  add-route(server, "/form", describe-form, methods: #("POST"));
  // Respond with the name and size of each part.
  add-route(server, "/parts",
            method (request, response)
              do-form-parts(method (part)
                              iterate loop (total = 0)
                                let (_, bpos, epos) = read-body-bytes(part);
                                if (bpos < epos)
                                  loop(total + epos - bpos)
                                else
                                  format(response, "%s=%d,", part.form-part-name, total)
                                end
                              end;
                            end,
                            request);
            end,
            methods: #("POST"));
end function;

define function form-text
    (path :: <string>, content-type :: false-or(<string>), body :: <string>)
 => (text :: <string>)
  let length = format-to-string("Content-Length: %d", body.size);
  let start = concatenate("POST ", path);
  concatenate(if (content-type)
                request-text(start, length, concatenate("Content-Type: ", content-type))
              else
                request-text(start, length)
              end,
              body)
end function;

define constant $urlencoded = "application/x-www-form-urlencoded";
define constant $multipart = "multipart/form-data; boundary=xyz";

define function multipart-body (#rest parts) => (body :: <string>)
  apply(concatenate,
        concatenate(map(method (part)
                          concatenate("--xyz\r\nContent-Disposition: form-data; ", part, "\r\n")
                        end,
                        parts),
                    #("--xyz--\r\n")))
end function;

define test test-forms ()
  call-with-server
    (add-form-routes,
     method (port)
       with-socket (sock = connect-to(port))
         local
           method reply (#rest arguments)
             send-bytes(sock, apply(form-text, arguments));
             receive-reply(sock)
           end,
           method check-error (status, description, #rest arguments)
             let actual = apply(reply, arguments).reply-status;
             assert-equal(status, actual, "%s gives %d error", description, status);
           end;
         assert-equal("a=1 2,b=\<c3>\<a9>,a=,",
                      reply("/form", $urlencoded, "a=1+2&b=%C3%A9&a=").reply-body);
         assert-equal("a=1,",
                      reply("/form", "Application/X-WWW-Form-Urlencoded; charset=utf-8", "a=1")
                        .reply-body);
         assert-equal("", reply("/form", $urlencoded, "").reply-body);
         let body = multipart-body("name=a\r\n\r\n1 2",
                                   "name=f; filename=\"g.txt\"\r\nContent-Type: a/b\r\n\r\nx\r\ny",
                                   "name=c\r\n\r\n");
         assert-equal("a=1 2,c=,f:g.txt:a/b:x\r\ny,", reply("/form", $multipart, body).reply-body);

         // All of these leave the connection open.
         let large = make(<byte-string>, size: 1001, fill: 'a');
         check-error($status-unsupported-media-type, "missing content type", "/form", #f, "a=1");
         check-error($status-unsupported-media-type, "other content type", "/form",
                     "text/plain", "a=1");
         check-error($status-unsupported-media-type, "urlencoded form read in parts", "/parts",
                     $urlencoded, "a=1");
         check-error($status-bad-request, "invalid escape in a form", "/form", $urlencoded,
                     "a=%x");
         check-error($status-bad-request, "missing boundary", "/form", "multipart/form-data", "");
         check-error($status-bad-request, "incomplete multipart form", "/form", $multipart,
                     "--xyz\r\n");
         check-error($status-content-too-large, "large urlencoded form", "/form", $urlencoded,
                     large);
         check-error($status-content-too-large, "large multipart form", "/form", $multipart,
                     multipart-body(concatenate("name=a\r\n\r\n", large)));
         check-error($status-content-too-large, "form with many parts", "/form", $multipart,
                     apply(multipart-body, make(<list>, size: 600, fill: "name=a\r\n\r\n")));
         send-bytes(sock, request-text("GET /hello"));
         assert-equal("Hello, world!", receive-reply(sock).reply-body);
       end;
     end);
end test;

define test test-form-parts ()
  call-with-server
    (add-form-routes,
     method (port)
       // Larger than any of the buffers.
       let large = make(<byte-string>, size: 300000, fill: '\r');
       let body = multipart-body(concatenate("name=a\r\n\r\n", large), "name=b\r\n\r\n12");
       assert-equal("a=300000,b=2,",
                    reply-to(port, form-text("/parts", $multipart, body)).reply-body);
     end);
end test;

// The client goes away, or sends an invalid chunk, in the middle of a form.
define test test-form-in-invalid-body ()
  call-with-server
    (add-form-routes,
     method (port)
       let text = concatenate(request-text("POST /form", "Transfer-Encoding: chunked",
                                           concatenate("Content-Type: ", $urlencoded)),
                              "3\r\na=1\r\nx\r\n");
       let reply = reply-to(port, text);
       assert-equal($status-bad-request, reply.reply-status,
                    "invalid chunk in a form gives 400 error");
       assert-equal("close", reply-header(reply, "connection"));
     end);
end test;
