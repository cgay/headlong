Module: http-server-test-suite
Synopsis: A server and client for use by the tests

// The client is just a socket, so that tests can control exactly which bytes are sent, and
// when.


// If this is true the tests use TLS wherever they can, so that everything is tested both ways.
define constant $tls? :: <boolean> = environment-variable("HEADLONG_TEST_TLS") = "1";

// Return the name of a file made by write-test-certificates.
define function certificate-file (name :: <string>) => (file :: <file-locator>)
  let directory = test-temp-directory();
  let file = file-locator(directory, name);
  if (~file-exists?(file))
    write-test-certificates(directory);
  end;
  file
end function;

// Return a context for a server with the certificate that has the given name.
define function server-context
    (#key name :: <string> = "localhost", protocols = #("http/1.1"))
 => (context :: <tls-server-context>)
  make(<tls-server-context>,
       certificate-file: certificate-file(concatenate(name, ".crt")),
       key-file: certificate-file(concatenate(name, ".key")),
       protocols: protocols)
end function;

// Return a context for a client that trusts only the certificate that has the given name.
define function client-context
    (#key name :: <string> = "localhost") => (context :: <tls-client-context>)
  make(<tls-client-context>,
       certificate-authorities: certificate-file(concatenate(name, ".crt")))
end function;

// Return a listener on a free port.
define function free-listener () => (listener :: type-union(<string>, <tls-listener>))
  if ($tls?)
    make(<tls-listener>, address: "127.0.0.1:0", context: server-context())
  else
    "127.0.0.1:0"
  end
end function;

// Maps the ports of servers that use TLS to contexts for connecting to them.
define constant $tls-ports :: <table> = make(<table>);

// Make a server on a free port, call `add-routes` with it, start it, and call `fn` with its
// port. `options` are passed to make(<http-server>).
define function call-with-server
    (add-routes :: <function>, fn :: <function>, #rest options) => (#rest results)
  let server = apply(make, <http-server>, listeners: list(free-listener()), options);
  add-routes(server);
  start-server(server);
  let port = server.http-server-ports[0];
  if ($tls?)
    $tls-ports[port] := client-context();
  end;
  block ()
    fn(port)
  cleanup
    remove-key!($tls-ports, port);
    stop-server(server, timeout: 5);
  end
end function;

define function connect-to (port :: <integer>) => (sock :: <client-socket>)
  // The timeout is in case the server doesn't respond when it should.
  let sock = make(<tcp-client-socket>, address: "127.0.0.1", port: port, timeout: 10);
  let context = element($tls-ports, port, default: #f);
  if (context)
    start-tls(sock, context, host-name: "127.0.0.1")
  else
    sock
  end
end function;

define function lines (#rest lines) => (string :: <string>)
  join(map(method (line) concatenate(line, "\r\n") end, lines), "")
end function;

// Return a request with a Host field and the given header lines.
define function request-text
    (start :: <string>, #rest header-lines) => (text :: <string>)
  concatenate(lines(concatenate(start, " HTTP/1.1"), "Host: a"),
              apply(lines, header-lines),
              "\r\n")
end function;

define class <reply> (<object>)
  constant slot reply-status :: <integer>, required-init-keyword: status:;
  constant slot reply-headers :: <string-table>, required-init-keyword: headers:;
  constant slot reply-body :: <string>, required-init-keyword: body:;
  constant slot reply-chunk-count :: <integer>, required-init-keyword: chunk-count:;
end class;

// Names are in lowercase.
define function reply-header
    (reply :: <reply>, name :: <string>) => (value :: false-or(<string>))
  element(reply.reply-headers, name, default: #f)
end function;

define function receive-exactly
    (sock :: <socket>, count :: <integer>) => (string :: <string>)
  let string = make(<byte-string>, size: count, fill: ' ');
  for (i from 0 below count)
    string[i] := as(<character>, receive-byte(sock) | error("unexpected end of input"));
  end;
  string
end function;

define function receive-to-end (sock :: <socket>) => (string :: <string>)
  let bytes = make(<stretchy-vector>);
  iterate loop ()
    let byte = receive-byte(sock);
    if (byte)
      add!(bytes, as(<character>, byte));
      loop();
    end;
  end;
  as(<byte-string>, bytes)
end function;

// Read one response. This is deliberately independent of the parser in http-shared.
define function receive-reply
    (sock :: <socket>, #key head? :: <boolean>) => (reply :: <reply>)
  let status-line = receive-line(sock, eol-rule: $crlf-only);
  if (~starts-with?(status-line, "HTTP/1.1 "))
    error("invalid status line: %=", status-line);
  end;
  let status = string-to-integer(copy-sequence(status-line, start: 9, end: 12));
  let headers = make(<string-table>);
  iterate loop ()
    let line = receive-line(sock, eol-rule: $crlf-only);
    if (~empty?(line))
      let colon = position(line, ':');
      let name = as-lowercase(copy-sequence(line, end: colon));
      let value = copy-sequence(line, start: colon + 2);
      let old = element(headers, name, default: #f);
      if (old & name ~= "set-cookie")
        error("repeated header field: %=", line);
      end;
      headers[name] := if (old) concatenate(old, "\n", value) else value end;
      loop();
    end;
  end;
  let length = element(headers, "content-length", default: #f);
  let chunk-count = 0;
  let body
    = if (head? | status < 200 | status == $status-no-content | status == $status-not-modified)
        ""
      elseif (length)
        receive-exactly(sock, string-to-integer(length))
      elseif (element(headers, "transfer-encoding", default: #f) = "chunked")
        iterate loop (chunks = #())
          let nbytes = string-to-integer(receive-line(sock, eol-rule: $crlf-only), base: 16);
          let chunk = receive-exactly(sock, nbytes);
          receive-line(sock, eol-rule: $crlf-only);
          if (nbytes == 0)
            chunk-count := chunks.size;
            apply(concatenate, "", reverse(chunks))
          else
            loop(pair(chunk, chunks))
          end
        end
      else
        receive-to-end(sock)
      end;
  make(<reply>, status: status, headers: headers, body: body, chunk-count: chunk-count)
end function;

// Send `text` on a new connection and return the first response.
define function reply-to
    (port :: <integer>, text :: <string>, #key head? :: <boolean>) => (reply :: <reply>)
  with-socket (sock = connect-to(port))
    send-bytes(sock, text);
    receive-reply(sock, head?: head?)
  end
end function;

// Whether the server has closed its end of a connection, with nothing more to read.
define function closed-by-server? (sock :: <socket>) => (closed? :: <boolean>)
  ~receive-byte(sock)
end function;

// Return the class of the error that `fn` signals, or #f if it returns.
define function error-class (fn :: <function>) => (class :: false-or(<class>))
  block ()
    fn();
    #f
  exception (err :: <error>)
    err.object-class
  end
end function;

// Call `fn` as the handler of a GET request that has the given header lines, and return the
// response.
define function reply-with
    (fn :: <function>, start :: <string>, #rest header-lines) => (reply :: <reply>)
  let reply = #f;
  call-with-server
    (method (server)
       add-route(server, "/{path*}", method (request, response, #key path)
                                       fn(request, response)
                                     end,
                 methods: #("GET", "HEAD", "POST", "QUERY"));
     end,
     method (port)
       reply := reply-to(port, apply(request-text, start, header-lines));
     end);
  reply
end function;

// Handlers

define function hello (request :: <request>, response :: <response>) => ()
  response-header(response, "Content-Type") := "text/plain";
  write(response, "Hello, world!");
end function;

define function add-hello (server :: <http-server>) => ()
  add-route(server, "/hello", hello);
end function;

// Respond with the request body.
define function echo (request :: <request>, response :: <response>) => ()
  iterate loop ()
    let (data, bpos, epos) = read-body-bytes(request);
    if (bpos < epos)
      write(response, data, start: bpos, end: epos);
      loop();
    end;
  end;
end function;

define function add-echo (server :: <http-server>) => ()
  add-route(server, "/echo", echo, methods: #("POST"));
  add-hello(server);
end function;

// A log target that keeps everything in memory.
define class <string-log-target> (<stream-log-target>)
  inherited slot target-stream = make(<string-stream>, direction: #"output");
end class;

define function logged-text (target :: <string-log-target>) => (text :: <string>)
  stream-contents(target.target-stream)
end function;
