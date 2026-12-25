Module: http-benchmark-server
Synopsis: The server measured by run.py

// Usage: http-benchmark-server [host:port [directory [workers]]]
//
// Serves until it's killed. The default is port 8080 of the loopback interface. The files in the
// directory, if there is one, are served under /files.


define function make-body (nbytes :: <integer>) => (body :: <byte-string>)
  let body = make(<byte-string>, size: nbytes);
  for (i from 0 below nbytes)
    body[i] := as(<character>, as(<integer>, 'a') + modulo(i, 26));
  end;
  body
end function;

define constant $10-kilobytes :: <byte-string> = make-body(10 * 1024);
define constant $1-megabyte :: <byte-string> = make-body(1024 * 1024);

define function plaintext (request :: <request>, response :: <response>) => ()
  response-header(response, "Content-Type") := "text/plain";
  send-response(response, "Hello, World!");
end function;

define function json (request :: <request>, response :: <response>) => ()
  response-header(response, "Content-Type") := "application/json";
  write(response, "{\"message\": \"Hello, World!\", \"id\": 12345}");
end function;

// Read the request body, and respond with its size.
define function upload (request :: <request>, response :: <response>) => ()
  iterate loop (total :: <integer> = 0)
    let (_, bpos, epos) = read-body-bytes(request);
    if (bpos < epos)
      loop(total + epos - bpos)
    else
      format(response, "%d", total);
    end;
  end;
end function;

// The total number of bytes allocated so far, from the Boehm garbage collector.
define c-function allocated-bytes
  result nbytes :: <c-unsigned-long>;
  c-name: "GC_get_total_bytes";
end c-function;

define function allocated (request :: <request>, response :: <response>) => ()
  format(response, "%d", allocated-bytes());
end function;

define function main () => ()
  let arguments = application-arguments();
  let listener = if (empty?(arguments)) "127.0.0.1:8080" else arguments[0] end;
  let server = make(<http-server>, listeners: list(listener), maximum-connections: 2000,
                    workers: if (arguments.size > 2) string-to-integer(arguments[2]) else 100 end);
  add-route(server, "/plaintext", plaintext);
  add-route(server, "/json", json);
  add-route(server, "/10k", method (request, response)
                              send-response(response, $10-kilobytes);
                            end);
  add-route(server, "/1m", method (request, response)
                             send-response(response, $1-megabyte);
                           end);
  add-route(server, "/upload", upload, methods: #("POST"));
  add-route(server, "/allocated", allocated);
  if (arguments.size > 1)
    add-route(server, "/files/{path*}", make(<static-files>, directory: arguments[1]));
  end;
  start-server(server);
  format-out("%d\n", server.http-server-ports[0]);
  force-out();
  wait-for-server(server);
end function;

main();
