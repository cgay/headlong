Module: http-client-test-suite
Synopsis: Servers for use by the tests


define function lines (#rest lines) => (string :: <string>)
  join(map(method (line) concatenate(line, "\r\n") end, lines), "")
end function;

// Return a response with the given status line and header lines, and a body.
define function response-text
    (status :: <string>, body :: <string>, #rest header-lines) => (text :: <string>)
  concatenate(lines(concatenate("HTTP/1.1 ", status)), apply(lines, header-lines), "\r\n", body)
end function;

define constant $hello-response :: <string>
  = response-text("200 OK", "Hello", "Content-Length: 5");

// Run a server for which `add-routes` adds the handlers, and call `fn` with the start of a URL for
// it, and a client.
define function call-with-server
    (add-routes :: <function>, fn :: <function>, #rest client-options) => ()
  let server = make(<http-server>, listeners: #("127.0.0.1:0"));
  add-routes(server);
  start-server(server);
  let client = apply(make, <http-client>, client-options);
  block ()
    fn(format-to-string("http://127.0.0.1:%d", server.http-server-ports[0]), client);
  cleanup
    close(client);
    stop-server(server, timeout: 5);
  end;
end function;

// Accept one connection for each member of `scripts`, one at a time, and call that member with the
// socket. The connection is closed when it returns. This is for responses that a real server wouldn't
// send, or not reliably. Returns when both `fn` and the last script have.
define function call-with-scripts
    (scripts :: <sequence>, fn :: <function>, #rest client-options) => ()
  with-socket (listener = make(<tcp-server-socket>, address: "127.0.0.1", port: 0))
    let failure = #f;
    let thread
      = make(<thread>,
             function: method ()
                         block ()
                           for (script in scripts)
                             with-socket (sock = accept(listener, timeout: 5))
                               sock.socket-timeout := 5;
                               socket-option(sock, $tcp-nodelay) := 1;
                               script(sock);
                             end;
                           end;
                         exception (err :: <error>)
                           failure := format-to-string("%s", err);
                         end;
                       end);
    let client = apply(make, <http-client>, client-options);
    block ()
      fn(format-to-string("http://127.0.0.1:%d", listener.socket-port), client);
    cleanup
      close(client);
      join-thread(thread);
    end;
    assert-false(failure, "the script finishes without an error: %s", failure);
  end;
end function;

// Read a request, and return its lines up to the empty one.
define function receive-request (sock :: <socket>) => (lines :: <sequence>)
  let lines = make(<stretchy-vector>);
  iterate loop ()
    let (line, newline?) = receive-line(sock);
    if (~newline?)
      error("unexpected end of input");
    end;
    if (~empty?(line))
      add!(lines, line);
      loop();
    end;
  end;
  lines
end function;

// Return a script that reads one request and sends each of `texts`, with a delay between them.
define function respond (#rest texts) => (script :: <function>)
  method (sock)
    receive-request(sock);
    for (text in texts, first? = #t then #f)
      if (~first?)
        sleep(0.02);
      end;
      send-bytes(sock, text);
    end;
  end
end function;

// Wait for the client to close the connection.
define function wait-for-close (sock :: <socket>) => ()
  while (receive-byte(sock)) end;
end function;

// Return the number of connections that are open, and how many are idle.
define function connection-counts
    (client :: <http-client>, url :: <string>) => (counts :: <sequence>)
  let (open-count, idle-count) = client-connection-counts(client, url);
  vector(open-count, idle-count)
end function;

define function make-text (count :: <integer>) => (text :: <byte-string>)
  let text = make(<byte-string>, size: count);
  for (i from 0 below count)
    text[i] := as(<character>, as(<integer>, 'a') + modulo(i, 23));
  end;
  text
end function;

// Handlers

define function hello (request :: <request>, response :: <response>) => ()
  response-header(response, "Content-Type") := "text/plain";
  write(response, "Hello, world!");
end function;

// Respond with the method, some of the header fields, and the body.
define function describe (request :: <request>, response :: <response>) => ()
  format(response, "%s|%s|%s|", request.request-method,
         request-header(request, "Content-Type"), request-header(request, "Content-Length"));
  echo(request, response);
end function;

define function echo (request :: <request>, response :: <response>) => ()
  iterate loop ()
    let (data, bpos, epos) = read-body-bytes(request);
    if (bpos < epos)
      write(response, data, start: bpos, end: epos);
      loop();
    end;
  end;
end function;

define constant $all-methods :: <sequence>
  = #("GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "QUERY", "PURGE");
