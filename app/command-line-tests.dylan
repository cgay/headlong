Module: headlong-app-test-suite


define function no-wait (server) => ()
  error("the server was started");
end function;

// Return the status and what was written to standard output and standard error.
define function run-with-output
    (arguments :: <sequence>, #key wait :: <function> = no-wait)
 => (status :: <integer>, output :: <string>, error-output :: <string>)
  let output = make(<byte-string-stream>, direction: #"output");
  let error-output = make(<byte-string-stream>, direction: #"output");
  let status = dynamic-bind (*standard-output* = output, *standard-error* = error-output)
                 run-headlong(arguments, wait: wait)
               end;
  values(status, output.stream-contents, error-output.stream-contents)
end function;

define test test-version ()
  let (status, output) = run-with-output(#("--version"));
  assert-equal(0, status);
  assert-equal("headlong 0.1.0\n", output);
end test;

define test test-help ()
  let (status, output) = run-with-output(#("--help"));
  assert-equal(0, status);
  assert-true(find-substring(output, "--config"));
end test;

define test test-usage-errors ()
  for (arguments in #(#(), #("--check"), #("--listen", "127.0.0.1:0"), #("--unknown"),
                      #("--config", "a", "--root", "b"),
                      #("--config", "a", "--listen", "127.0.0.1:0"), #("--root")))
    let (status, output, error-output) = run-with-output(arguments);
    assert-equal(2, status, "status for %=", arguments);
    assert-true(starts-with?(error-output, "headlong: "), "message for %=", arguments);
  end;
end test;

define test test-run-errors ()
  let directory = as(<string>, test-temp-directory());
  for (arguments in list(#("--config", "/nonexistent.toml"),
                         #("--root", "/nonexistent"),
                         list("--root", directory, "--listen", "80"),
                         list("--root", directory, "--listen", "127.0.0.1:x")))
    let (status, output, error-output) = run-with-output(arguments);
    assert-equal(1, status, "status for %=", arguments);
    assert-true(starts-with?(error-output, "headlong: "), "message for %=", arguments);
  end;
end test;

define test test-check ()
  let file = write-config($listener-lines, "[[host]]");
  let (status, output) = run-with-output(list("--check", "--config", file));
  assert-equal(0, status);
  assert-equal("The configuration is valid.\n", output);
  let file = write-config($listener-lines);
  let (status, output, error-output) = run-with-output(list("--check", "--config", file));
  assert-equal(1, status);
  assert-equal(format-to-string("headlong: %s: there must be at least one [[host]]\n", file),
               error-output);
end test;

define test test-serve-root ()
  let file = write-test-file("root/a.txt", contents: "text");
  let status
    = run-headlong(list("--root", as(<string>, file.locator-directory),
                        "--listen", "127.0.0.1:0", "--listen", "127.0.0.1:0"),
                   wait: method (server)
                           assert-equal(2, server.http-server-ports.size);
                           for (port in server.http-server-ports)
                             let url = format-to-string("http://127.0.0.1:%d/a.txt", port);
                             let response = http-get(url);
                             assert-equal($status-ok, response.client-response-status);
                             assert-equal("text", response.client-response-text);
                           end;
                         end);
  assert-equal(0, status);
end test;

define test test-serve-config ()
  write-test-file("one/index.html", contents: "one");
  write-test-file("two/a/b.html", contents: "two");
  let file = write-config("[server]\naccess-log = 'access.log'\nlog-level = 'error'",
                          $listener-lines,
                          "[[host]]\nnames = ['one.test']",
                          "[[host.directory]]\nurl = '/'\npath = 'one'",
                          "[[host]]",
                          "[[host.directory]]\nurl = '/x/'\npath = 'two'\nlisting = true");
  let status
    = run-headlong(list("--config", file),
                   wait: method (server)
                           let base = format-to-string("http://127.0.0.1:%d",
                                                       server.http-server-ports[0]);
                           local method get (path, host)
                                   http-get(concatenate(base, path), headers: list("Host", host))
                                 end;
                           assert-equal("one", get("/", "one.test").client-response-text);
                           assert-equal($status-not-found,
                                        get("/x/a/b.html", "one.test").client-response-status);
                           assert-equal("two", get("/x/a/b.html", "a").client-response-text);
                           assert-equal($status-not-found, get("/", "a").client-response-status);
                           assert-true(find-substring(get("/x/a/", "a").client-response-text,
                                                      "b.html"));
                         end);
  assert-equal(0, status);
  // The name is relative to the directory of the configuration file.
  assert-true(file-exists?(merge-locators(as(<file-locator>, "access.log"),
                                          test-temp-directory())));
end test;

// The client gets the certificate for the host that it asks for.
define test test-serve-with-tls ()
  let directory = test-temp-directory();
  write-test-certificates(directory);
  write-test-file("one/index.html", contents: "one");
  write-test-file("two/index.html", contents: "two");
  let file = write-config("[server]\nlog-level = 'error'",
                          $listener-lines,
                          "certificate = 'localhost.crt'\nkey = 'localhost.key'",
                          "[[host]]\nnames = ['other.test']",
                          "certificate = 'other.crt'\nkey = 'other.key'",
                          "[[host.directory]]\nurl = '/'\npath = 'one'",
                          "[[host]]",
                          "[[host.directory]]\nurl = '/'\npath = 'two'");
  local method get (port, host, certificate) => (response :: <string>)
          let context = make(<tls-client-context>,
                             certificate-authorities: file-locator(directory, certificate));
          let sock = make(<tcp-client-socket>, address: "127.0.0.1", port: port, timeout: 5);
          with-socket (sock = start-tls(sock, context, host-name: host),
                       stream = make(<socket-stream>, socket: sock))
            write(stream, concatenate("GET / HTTP/1.1\r\nConnection: close\r\nHost: ", host,
                                      "\r\n\r\n"));
            force-output(stream);
            as(<string>, read-to-end(stream))
          end
        end;
  let status
    = run-headlong(list("--config", file),
                   wait: method (server)
                           let port = server.http-server-ports[0];
                           assert-true(ends-with?(get(port, "other.test", "other.crt"), "one"));
                           assert-true(ends-with?(get(port, "localhost", "localhost.crt"), "two"));
                         end);
  assert-equal(0, status);
end test;

define test test-http2-option ()
  let directory = test-temp-directory();
  write-test-certificates(directory);
  write-test-file("site/index.html", contents: "x");
  for (option in #("", "http2 = true", "http2 = false"), expected in #("h2", "h2", "http/1.1"))
    let file = write-config("[server]\nlog-level = 'error'", option, $listener-lines,
                            "certificate = 'localhost.crt'\nkey = 'localhost.key'",
                            "[[host]]\n[[host.directory]]\nurl = '/'\npath = 'site'");
    run-headlong(list("--config", file),
                 wait: method (server)
                         let context = make(<tls-client-context>, verify?: #f,
                                            protocols: #("h2", "http/1.1"));
                         let sock = make(<tcp-client-socket>, address: "127.0.0.1",
                                         port: server.http-server-ports[0], timeout: 5);
                         with-socket (sock = start-tls(sock, context, host-name: "localhost"))
                           assert-equal(expected, sock.tls-protocol, "%s", option);
                         end;
                       end);
  end;
end test;
