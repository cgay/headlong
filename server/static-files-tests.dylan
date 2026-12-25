Module: http-server-test-suite


// Make some files, serve them at /files, and call `fn` with the port.
define function call-with-files (fn :: <function>, #rest options) => ()
  let site = subdirectory-locator(test-temp-directory(), "site");
  write-test-file("site/a.txt", contents: "0123456789");
  write-test-file("site/empty.html", contents: "");
  write-test-file("site/long.bin", contents: $long-string);
  write-test-file("site/sub/index.html", contents: "index");
  write-test-file("site/sub/b c&.html", contents: "b c");
  write-test-file("site/list/one", contents: "1");
  write-test-file("site/list/<two>.txt", contents: "2");
  write-test-file("site/list/dir/three", contents: "3");
  write-test-file("site/list/.hidden", contents: "hidden");
  write-test-file("site/.secret/file", contents: "hidden");
  write-test-file("outside.txt", contents: "outside");
  write-test-file("site-2/file", contents: "outside");
  create-symbolic-link(as(<file-locator>, "a.txt"), file-locator(site, "link.txt"));
  create-symbolic-link(as(<file-locator>, "../outside.txt"), file-locator(site, "escape.txt"));
  create-symbolic-link(as(<file-locator>, "../site-2"), file-locator(site, "escape"));
  create-symbolic-link(as(<file-locator>, "../../outside.txt"),
                       file-locator(site, "list", "escape-2"));
  call-with-server
    (method (server)
       add-route(server, "/files/{path*}",
                 apply(make, <static-files>, directory: site, options));
     end,
     fn);
end function;

define test test-static-files ()
  call-with-files
    (method (port)
       local method reply (path)
               reply-to(port, request-text(concatenate("GET ", path)))
             end;
       for (item in #(#("/files/a.txt", "0123456789", "text/plain; charset=utf-8"),
                      #("/files/a.txt?query", "0123456789", "text/plain; charset=utf-8"),
                      #("/files/%61.txt", "0123456789", "text/plain; charset=utf-8"),
                      #("/files/empty.html", "", "text/html; charset=utf-8"),
                      #("/files/sub/b%20c&.html", "b c", "text/html; charset=utf-8"),
                      #("/files/sub/", "index", "text/html; charset=utf-8"),
                      #("/files/link.txt", "0123456789", "text/plain; charset=utf-8"),
                      #("/files/list/one", "1", "application/octet-stream")))
         let (path, body, content-type) = apply(values, item);
         let reply = reply(path);
         assert-equal($status-ok, reply.reply-status, "GET %s", path);
         assert-equal(body, reply.reply-body);
         assert-equal(content-type, reply-header(reply, "content-type"));
         assert-equal(integer-to-string(body.size), reply-header(reply, "content-length"));
       end;
       let long = reply("/files/long.bin");
       assert-true($long-string = long.reply-body);
       assert-equal("50000", reply-header(long, "content-length"));
       for (path in #("/files/missing", "/files/a.txt/", "/files/a.txt/b", "/files/",
                      "/files/list/", "/files/sub//", "/files//a.txt", "/files//",
                      "/files/sub/../a.txt", "/files/../outside.txt", "/files/%2e%2e/outside.txt",
                      "/files/..%2foutside.txt", "/files/sub%2Findex.html", "/files/./a.txt",
                      "/files/a.txt%00", "/files/a.txt%00.html", "/files/escape.txt",
                      "/files/escape/file", "/files/escape/", "/files/list/escape-2",
                      "/files/../site-2/file", "/files/.secret/file", "/files/list/.hidden",
                      "/files//example.com/sub"))
         assert-equal($status-not-found, reply(path).reply-status, "GET %s gives 404 error", path);
       end;
       // A path longer than the operating system allows.
       let path = concatenate("/files/", make(<byte-string>, size: 5000, fill: 'a'));
       assert-equal($status-not-found, reply(path).reply-status,
                    "very long file name gives 404 error");
       for (path in #("/files", "/files/sub"))
         let reply = reply(path);
         assert-equal($status-moved-permanently, reply.reply-status, "GET %s", path);
         assert-equal(concatenate(path, "/"), reply-header(reply, "location"));
       end;
       assert-equal("/files/sub/?a=b", reply-header(reply("/files/sub?a=b"), "location"));
       assert-equal($status-method-not-allowed,
                    reply-to(port, request-text("POST /files/a.txt")).reply-status,
                    "POST to a file gives 405 error");
     end);
end test;

define test test-static-files-options ()
  call-with-files
    (method (port)
       local method reply (path)
               reply-to(port, request-text(concatenate("GET ", path)))
             end;
       assert-equal("hidden", reply("/files/.secret/file").reply-body);
       assert-equal($status-not-found, reply("/files/../outside.txt").reply-status,
                    "GET /files/../outside.txt gives 404 error");
       assert-equal("1", reply("/files/list/").reply-body);
       assert-equal("no-cache", reply-header(reply("/files/a.txt"), "cache-control"));
     end,
     hidden-files?: #t, index-files: #("dir", "missing", "one"), cache-control: "no-cache");
end test;

define test test-directory-listing ()
  call-with-files
    (method (port)
       local method reply (path)
               reply-to(port, request-text(concatenate("GET ", path)))
             end;
       let reply-1 = reply("/files/list/");
       assert-equal("text/html; charset=utf-8", reply-header(reply-1, "content-type"));
       let body = reply-1.reply-body;
       for (text in #("<title>list</title>",
                      "<a href=\"../\">../</a>",
                      "<a href=\"one\">one</a>",
                      "<a href=\"dir/\">dir/</a>",
                      "<a href=\"%3Ctwo%3E.txt\">&lt;two&gt;.txt</a>"))
         assert-true(find-substring(body, text), "%= is in the listing", text);
       end;
       for (text in #("hidden", "escape", "<two>"))
         assert-false(find-substring(body, text), "%= is not in the listing", text);
       end;
       assert-false(find-substring(reply("/files/").reply-body, "../"),
                    "the top directory has no link to its parent");
       assert-equal("index", reply("/files/sub/").reply-body);
     end,
     listings?: #t);
end test;

define test test-invalid-static-files ()
  assert-signals(<http-server-error>, make(<static-files>, directory: "/no/such/directory"),
                 "missing directory is an error");
  let server = make(<http-server>, listeners: #());
  assert-signals(<http-server-error>,
                 add-route(server, "/{file*}",
                           make(<static-files>, directory: test-temp-directory())),
                 "route for files with the wrong variable is an error");
end test;

define test test-conditional-requests ()
  call-with-files
    (method (port)
       with-socket (sock = connect-to(port))
         local
           method request (#rest header-lines)
             send-bytes(sock, apply(request-text, "GET /files/a.txt", header-lines));
             receive-reply(sock)
           end;
         let reply = request();
         let etag = reply-header(reply, "etag");
         let modified = reply-header(reply, "last-modified");
         let past = "Sun, 06 Nov 1994 08:49:37 GMT";
         let future = "Fri, 01 Jan 2100 00:00:00 GMT";
         assert-true(starts-with?(etag, "\"") & ends-with?(etag, "\""));
         assert-true(parse-http-date(modified));
         let ok = $status-ok;
         let same = $status-not-modified;
         let failed = $status-precondition-failed;
         for (item in list(list(same, "If-None-Match", etag),
                           list(same, "If-None-Match", concatenate("\"x\", W/", etag)),
                           list(same, "If-None-Match", "*"),
                           list(ok, "If-None-Match", "\"x\""),
                           list(same, "If-Modified-Since", modified),
                           list(same, "If-Modified-Since", future),
                           list(ok, "If-Modified-Since", past),
                           list(ok, "If-Modified-Since", "yesterday"),
                           // If-None-Match takes precedence.
                           list(ok, "If-None-Match", "\"x\"", "If-Modified-Since", modified),
                           list(same, "If-None-Match", etag, "If-Modified-Since", past),
                           list(ok, "If-Match", etag),
                           list(ok, "If-Match", "*"),
                           list(failed, "If-Match", "\"x\""),
                           list(failed, "If-Match", concatenate("W/", etag)),
                           list(ok, "If-Unmodified-Since", modified),
                           list(ok, "If-Unmodified-Since", future),
                           list(failed, "If-Unmodified-Since", past),
                           list(ok, "If-Unmodified-Since", "yesterday"),
                           list(ok, "If-Match", etag, "If-Unmodified-Since", past),
                           list(failed, "If-Match", "\"x\"", "If-None-Match", etag)))
           let fields = item.tail;
           let header-lines = map(method (i)
                                    concatenate(fields[i], ": ", fields[i + 1])
                                  end,
                                  range(from: 0, below: fields.size, by: 2));
           let reply = apply(request, header-lines);
           assert-equal(item.head, reply.reply-status, "%s", join(header-lines, ", "));
           if (item.head == same)
             assert-equal(etag, reply-header(reply, "etag"));
             assert-false(reply-header(reply, "content-length"));
           elseif (item.head == ok)
             assert-equal("0123456789", reply.reply-body);
           end;
         end;
       end;
     end);
end test;

define test test-range-requests ()
  call-with-files
    (method (port)
       with-socket (sock = connect-to(port))
         local
           method request (file, #rest header-lines)
             send-bytes(sock, apply(request-text, concatenate("GET /files/", file),
                                    header-lines));
             receive-reply(sock)
           end;
         let reply = request("a.txt");
         assert-equal("bytes", reply-header(reply, "accept-ranges"));
         let etag = reply-header(reply, "etag");
         for (item in #(#("bytes=2-4", "234", "bytes 2-4/10"),
                        #("bytes=7-", "789", "bytes 7-9/10"),
                        #("bytes=-2", "89", "bytes 8-9/10"),
                        #("bytes=0-0", "0", "bytes 0-0/10")))
           let (range, body, content-range) = apply(values, item);
           let reply = request("a.txt", concatenate("Range: ", range));
           assert-equal($status-partial-content, reply.reply-status, "Range: %s", range);
           assert-equal(body, reply.reply-body);
           assert-equal(content-range, reply-header(reply, "content-range"));
           assert-equal(etag, reply-header(reply, "etag"));
         end;
         let reply = request("long.bin", "Range: bytes=20000-39999");
         assert-true(copy-sequence($long-string, start: 20000, end: 40000) = reply.reply-body);

         let reply = request("a.txt", "Range: bytes=10-");
         assert-equal($status-range-not-satisfiable, reply.reply-status,
                      "range after the end gives 416 error");
         assert-equal("bytes */10", reply-header(reply, "content-range"));

         // These get the whole file.
         for (header-lines in list(#("Range: bytes=1-2,4-5"),
                                   #("Range: bytes=x"),
                                   #("Range: bytes=1-2", "If-Range: \"x\""),
                                   list("Range: bytes=1-2", concatenate("If-Range: W/", etag)),
                                   #("Range: bytes=1-2",
                                     "If-Range: Sun, 06 Nov 1994 08:49:37 GMT")))
           let reply = apply(request, "a.txt", header-lines);
           assert-equal($status-ok, reply.reply-status, "%s", join(header-lines, ", "));
           assert-equal("0123456789", reply.reply-body);
         end;
         let reply = request("a.txt", "Range: bytes=1-2", concatenate("If-Range: ", etag));
         assert-equal("12", reply.reply-body);

         // A range is ignored unless the method is GET.
         send-bytes(sock, request-text("HEAD /files/a.txt", "Range: bytes=1-2"));
         let reply = receive-reply(sock, head?: #t);
         assert-equal($status-ok, reply.reply-status);
         assert-equal("10", reply-header(reply, "content-length"));
         assert-equal(etag, reply-header(reply, "etag"));
         assert-equal("0123456789", request("a.txt").reply-body);
       end;
     end);
end test;

define test test-send-file ()
  let file = write-test-file("a.txt", contents: "contents");
  let reply = reply-with(method (request, response)
                           response-header(response, "ETag") := "\"mine\"";
                           send-file(request, response, file, content-type: "text/x");
                         end,
                         "GET /", "If-None-Match: \"other\"");
  assert-equal("contents", reply.reply-body);
  assert-equal("text/x", reply-header(reply, "content-type"));
  assert-equal("\"mine\"", reply-header(reply, "etag"));
  // Conditions and ranges are only for GET.
  let reply = reply-with(rcurry(send-file, file), "POST /", "If-None-Match: *",
                         "Range: bytes=0-1");
  assert-equal("contents", reply.reply-body);
end test;

// The modification time must be right whatever the local time zone is.
define test test-last-modified ()
  let before = time-now();
  let file = write-test-file("a", contents: "contents");
  let reply = reply-with(rcurry(send-file, file), "GET /");
  let modified = parse-http-date(reply-header(reply, "last-modified"));
  let seconds = duration-nanoseconds(modified - before) / 1000000000.0d0;
  assert-true(abs(seconds) < 5, "%s seconds between writing and Last-Modified", seconds);
end test;

define test test-content-type-for-file ()
  for (item in #(#("a.html", "text/html; charset=utf-8"), #("/b.c/A.PNG", "image/png"),
                 #("a.tar.gz", "application/gzip"), #("a", "application/octet-stream"),
                 #("a.", "application/octet-stream"), #("/a.png/b", "application/octet-stream"),
                 #("a.unknown", "application/octet-stream")))
    assert-equal(item[1], content-type-for-file(item[0]), item[0]);
  end;
end test;

define test test-html-escape ()
  assert-equal("", html-escape(""));
  assert-equal("a&lt;b&gt;&amp;&quot;&#39;", html-escape("a<b>&\"'"));
end test;
