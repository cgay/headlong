Module: http-server-internals
Synopsis: Responses, as seen by handlers


// How the body is sent. It's #"buffered" until the head is sent.
define constant <response-mode>
  = one-of(#"buffered",
           #"fixed",            // The head has been sent, with the length in %content-length.
           #"chunked",
           #"until-close",      // For HTTP/1.0 clients, which don't understand chunked
           #"no-body",          // The head has been sent, and the body is discarded.
           #"complete");

// The largest body that is sent with a Content-Length if it's written to the stream. Also the
// largest chunk.
define constant $response-buffer-bytes :: <integer> = 16384;

// A response is an output stream for its body.
define sealed class <response> (<stream>)
  constant slot %connection :: <exchange>,
    required-init-keyword: connection:;
  slot %status :: <integer> = $status-ok;
  // Alternating names and values.
  constant slot %headers :: <stretchy-object-vector> = make(<stretchy-object-vector>);
  slot %mode :: <response-mode> = #"complete";
  // Whether any of it has been sent, or an attempt made.
  slot %started? :: <boolean> = #f;
  // Whether the connection can be used again. Meaningful only when the head has been sent.
  slot %keep-alive? :: <boolean> = #f;
  // The part of the body that hasn't been sent.
  constant slot %body :: <byte-vector>
    = make(<byte-vector>, size: $response-buffer-bytes, fill: 0);
  slot %body-count :: <integer> = 0;
  // The length of the body, if it's known before any of it is written.
  slot %content-length :: false-or(<integer>) = #f;
  // How much of the body has been sent, not counting any chunk framing.
  slot %sent-count :: <integer> = 0;
  // Where heads and chunks are assembled.
  constant slot %output :: <byte-buffer> = make(<byte-buffer>);
end class;

define function reset-response (response :: <response>) => ()
  response.%status := $status-ok;
  response.%headers.size := 0;
  response.%mode := #"buffered";
  response.%started? := #f;
  response.%keep-alive? := #f;
  response.%body-count := 0;
  response.%content-length := #f;
  response.%sent-count := 0;
end function;

// Replace anything the handler has done with a description of the error.
define function set-error-response
    (response :: <response>, status :: <integer>, #key message :: false-or(<string>)) => ()
  reset-response(response);
  response.%status := status;
  response-header(response, "Content-Type") := "text/plain";
  write(response, integer-to-string(status));
  write(response, " ");
  write(response, status-reason(status) | "Error");
  write(response, "\n");
  if (message)
    // It may have characters that can't be written.
    write(response, map(method (char)
                          if (as(<integer>, char) < 256) char else '?' end
                        end,
                        message));
    write(response, "\n");
  end;
end function;


// --------------------------------------------------------------------------------
// Status and header fields

define function check-not-started (response :: <response>) => ()
  if (response.%mode ~== #"buffered")
    server-error("the head of the response has already been sent");
  end;
end function;

define function response-status (response :: <response>) => (status :: <integer>)
  response.%status
end function;

define function response-status-setter
    (status :: <integer>, response :: <response>) => (status :: <integer>)
  check-not-started(response);
  // The 1xx codes are only for interim responses.
  if (status < 200 | status > 599)
    server-error("%d is not a valid status code for a response", status);
  end;
  response.%status := status
end function;

define function find-response-header
    (response :: <response>, name :: <byte-string>) => (index :: false-or(<integer>))
  let headers = response.%headers;
  iterate loop (i :: <integer> = 0)
    if (i < headers.size)
      if (string-equal-ic?(headers[i], name)) i else loop(i + 2) end
    end
  end
end function;

define function response-header
    (response :: <response>, name :: <byte-string>) => (value :: false-or(<byte-string>))
  let index = find-response-header(response, name);
  index & response.%headers[index + 1]
end function;

// Set a header field, replacing any earlier value.
define function response-header-setter
    (value :: <byte-string>, response :: <response>, name :: <byte-string>)
 => (value :: <byte-string>)
  check-not-started(response);
  check-header(name, value);
  let index = find-response-header(response, name);
  if (index)
    response.%headers[index + 1] := value;
  else
    add!(response.%headers, name);
    add!(response.%headers, value);
  end;
  value
end function;

// Add a header field without replacing any that have the same name.
define function add-response-header
    (response :: <response>, name :: <byte-string>, value :: <byte-string>) => ()
  check-not-started(response);
  check-header(name, value);
  add!(response.%headers, name);
  add!(response.%headers, value);
end function;

// The options are those of format-cookie.
define function add-response-cookie
    (response :: <response>, name :: <byte-string>, value :: <byte-string>,
     #rest options, #key, #all-keys)
 => ()
  add-response-header(response, "Set-Cookie", apply(format-cookie, name, value, options));
end function;

define function send-redirect
    (response :: <response>, url :: <byte-string>, #key status :: <integer> = $status-found)
 => ()
  if (~member?(status, $redirect-statuses))
    server-error("%d is not a status code for a redirect", status);
  end;
  response-status(response) := status;
  response-header(response, "Location") := url;
  send-response(response, "");
end function;

define constant $redirect-statuses :: <list>
  = list($status-moved-permanently, $status-found, $status-see-other,
         $status-temporary-redirect, $status-permanent-redirect);

// These say where the response ends, so they must agree with what is really sent.
define constant $reserved-headers :: <simple-object-vector>
  = vector("Connection", "Content-Length", "Transfer-Encoding");

define function check-header (name :: <byte-string>, value :: <byte-string>) => ()
  if (~valid-header-name?(name))
    server-error("invalid header field name: %=", name);
  end;
  if (~valid-header-value?(value))
    server-error("the value of the %s header field contains a control character: %=",
                 name, value);
  end;
  if (any?(curry(string-equal-ic?, name), $reserved-headers))
    server-error("the %s header field is set by the server", name);
  end;
end function;


// --------------------------------------------------------------------------------
// The stream protocol

define sealed method stream-element-type (response :: <response>) => (type :: <type>)
  <byte-character>
end method;

define sealed method stream-open? (response :: <response>) => (open? :: <boolean>)
  response.%mode ~== #"complete"
end method;

define function check-incomplete (response :: <response>) => ()
  if (response.%mode == #"complete")
    server-error("the response is already complete");
  end;
end function;

define sealed method write-element (response :: <response>, elt :: <character>) => ()
  write-element(response, as(<integer>, elt))
end method;

define sealed method write-element (response :: <response>, byte :: <integer>) => ()
  if (byte < 0 | byte > 255)
    server-error("only bytes, and characters with codes less than 256, can be written to a"
                   " response");
  end;
  check-incomplete(response);
  if (response.%body-count == $response-buffer-bytes)
    send-buffered(response);
  end;
  response.%body[response.%body-count] := byte;
  response.%body-count := response.%body-count + 1;
end method;

define sealed method write
    (response :: <response>, elements :: <sequence>,
     #key start :: <integer> = 0, end: epos :: false-or(<integer>))
 => ()
  for (i :: <integer> from start below epos | elements.size)
    write-element(response, elements[i]);
  end;
end method;

define sealed method write
    (response :: <response>, elements :: <byte-string>,
     #key start :: <integer> = 0, end: epos :: false-or(<integer>))
 => ()
  write-bytes(response, elements, start, epos | elements.size)
end method;

define sealed method write
    (response :: <response>, elements :: <byte-vector>,
     #key start :: <integer> = 0, end: epos :: false-or(<integer>))
 => ()
  write-bytes(response, elements, start, epos | elements.size)
end method;

define function check-bounds
    (bytes :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  if (bpos < 0 | epos > bytes.size | bpos > epos)
    server-error("the range %d to %d is out of bounds for a sequence of size %d",
                 bpos, epos, bytes.size);
  end;
end function;

define function write-bytes
    (response :: <response>, bytes :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  check-incomplete(response);
  check-bounds(bytes, bpos, epos);
  iterate loop (bpos :: <integer> = bpos)
    if (bpos < epos)
      if (response.%body-count == $response-buffer-bytes)
        send-buffered(response);
      end;
      let count = response.%body-count;
      let nbytes = min(epos - bpos, $response-buffer-bytes - count);
      copy-bytes(response.%body, count, bytes, bpos, nbytes);
      response.%body-count := count + nbytes;
      loop(bpos + nbytes);
    end;
  end;
end function;

// Write the next `nbytes` bytes of `stream`, which must be there. This avoids needing another
// buffer.
define function write-from-stream
    (response :: <response>, stream :: <stream>, nbytes :: <integer>) => ()
  check-incomplete(response);
  iterate loop (remaining :: <integer> = nbytes)
    if (remaining > 0)
      if (response.%body-count == $response-buffer-bytes)
        send-buffered(response);
      end;
      let start = response.%body-count;
      let count = min(remaining, $response-buffer-bytes - start);
      read-into!(stream, count, response.%body, start: start);
      response.%body-count := start + count;
      loop(remaining - count);
    end;
  end;
end function;

// Send what has been written so far.
define sealed method force-output
    (response :: <response>, #key synchronize? :: <boolean>) => ()
  ignore(synchronize?);
  check-incomplete(response);
  send-buffered(response);
end method;


// --------------------------------------------------------------------------------
// Sending

// Send the contents of the body buffer, after the head if that hasn't been sent. This is only
// for when there may be more to come.
define function send-buffered (response :: <response>) => ()
  if (response.http2?)
    send-http2-part(response, #f);
  else
    send-http1-buffered(response);
  end;
end function;

define function send-http1-buffered (response :: <response>) => ()
  let output = response.%output;
  output.byte-buffer-count := 0;
  if (response.%mode == #"buffered")
    let mode = case
                 ~body-allowed?(response) => #"no-body";
                 response.%content-length => #"fixed";
                 response.%connection.%request.%minor-version == 0 => #"until-close";
                 otherwise => #"chunked";
               end;
    put-head(response, mode, response.%content-length);
    response.%mode := mode;
  end;
  put-body(response);
  send-output(response);
end function;

// Add the contents of the body buffer to the output, and empty it.
define function put-body (response :: <response>) => ()
  let output = response.%output;
  let count = response.%body-count;
  if (count > 0)
    let mode = response.%mode;
    if (mode ~== #"no-body")
      response.%sent-count := response.%sent-count + count;
    end;
    select (mode)
      #"chunked" =>
        put-integer(output, count, 16);
        put-string(output, "\r\n");
        put-bytes(output, response.%body, 0, count);
        put-string(output, "\r\n");
      #"until-close", #"fixed" =>
        put-bytes(output, response.%body, 0, count);
      otherwise =>
        #f;
    end;
    response.%body-count := 0;
  end;
end function;

define function send-output (response :: <response>) => ()
  let output = response.%output;
  if (output.byte-buffer-count > 0)
    response.%started? := #t;
    send-all(response.%connection, output.byte-buffer-bytes, 0, output.byte-buffer-count);
  end;
end function;

// Send whatever hasn't been sent. Called after the handler returns.
define function finish-response (response :: <response>) => ()
  if (response.%mode ~== #"complete")
    check-content-length(response);
    if (response.http2?)
      send-http2-part(response, #t);
    else
      finish-http1-response(response);
    end;
  end;
end function;

define function finish-http1-response (response :: <response>) => ()
  let mode = response.%mode;
  let output = response.%output;
  output.byte-buffer-count := 0;
  if (mode == #"buffered")
    let count = response.%body-count;
    put-head(response, mode, response.%content-length | count);
    if (body-allowed?(response))
      put-bytes(output, response.%body, 0, count);
      response.%sent-count := count;
    end;
  else
    put-body(response);
    if (mode == #"chunked")
      put-string(output, "0\r\n\r\n");
    end;
  end;
  // Do this first so that nothing can be written after an error.
  response.%mode := #"complete";
  send-output(response);
end function;

// If the wrong amount was written the client couldn't tell where the next response starts.
define function check-content-length (response :: <response>) => ()
  let expected = response.%content-length;
  let actual = response.%sent-count + response.%body-count;
  if (expected & body-allowed?(response) & expected ~== actual)
    server-error("the length of the response body is %d instead of %d", actual, expected);
  end;
end function;

// Send a response whose whole body is known. This is the fastest way.
define function send-response
    (response :: <response>, body :: <bytes>,
     #key start: bpos :: <integer> = 0, end: epos :: <integer> = body.size)
 => ()
  check-not-started(response);
  if (response.%body-count > 0)
    server-error("send-response was called after writing to the response");
  end;
  check-bounds(body, bpos, epos);
  if (response.http2?)
    send-http2-response(response, body, bpos, epos);
  else
    send-http1-response(response, body, bpos, epos);
  end;
end function;

define function send-http1-response
    (response :: <response>, body :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  let output = response.%output;
  let nbytes = epos - bpos;
  output.byte-buffer-count := 0;
  put-head(response, #"buffered", nbytes);
  response.%mode := #"complete";
  if (~body-allowed?(response))
    send-output(response);
  elseif (nbytes <= $response-buffer-bytes)
    // Copying a small body costs less than another system call.
    put-bytes(output, body, bpos, epos);
    send-output(response);
  else
    send-output(response);
    send-all(response.%connection, body, bpos, epos);
  end;
  if (body-allowed?(response))
    response.%sent-count := nbytes;
  end;
end function;

// Whether anything can follow the head (RFC 9112, section 6.3).
define function body-allowed? (response :: <response>) => (allowed? :: <boolean>)
  let status = response.%status;
  ~(response.%connection.%request.%head?
      | status == $status-no-content
      | status == $status-reset-content
      | status == $status-not-modified)
end function;

// Status lines, indexed by status code.
define constant $status-lines :: <simple-object-vector>
  = begin
      let lines = make(<simple-object-vector>, size: 600, fill: "");
      for (status from 200 below 600)
        lines[status] := concatenate("HTTP/1.1 ", integer-to-string(status), " ",
                                     status-reason(status) | "", "\r\n");
      end;
      lines
    end;

// Add the head to the output. `content-length` is #f if it isn't known.
define function put-head
    (response :: <response>, mode :: <response-mode>, content-length :: false-or(<integer>))
 => ()
  let output = response.%output;
  let conn :: <connection> = response.%connection;
  let request = conn.%request;
  let status = response.%status;
  // If the handler is still writing it may also still be reading, so there's no way to know yet
  // how much of the request body will have to be skipped.
  let skippable? = if (mode == #"buffered")
                     body-skippable?(request)
                   else
                     ~request.%continue-expected?
                   end;
  let keep-alive? = request.%persistent?
                      & mode ~== #"until-close"
                      & conn.%input-ok?
                      & skippable?
                      & ~conn.%server.%stopping?;
  response.%keep-alive? := keep-alive?;
  put-string(output, $status-lines[status]);
  if (~find-response-header(response, "Date"))
    put-string(output, "Date: ");
    put-string(output, current-http-date());
    put-string(output, "\r\n");
  end;
  let headers = response.%headers;
  for (i :: <integer> from 0 below headers.size by 2)
    put-string(output, headers[i]);
    put-string(output, ": ");
    put-string(output, headers[i + 1]);
    put-string(output, "\r\n");
  end;
  if (~keep-alive?)
    put-string(output, "Connection: close\r\n");
  elseif (request.%minor-version == 0)
    put-string(output, "Connection: keep-alive\r\n");
  end;
  case
    // RFC 9110, section 8.6, forbids a Content-Length with the first of these, and with the
    // second it would have to be that of the response to a GET request.
    status == $status-no-content | status == $status-not-modified =>
      #f;
    status == $status-reset-content =>
      put-string(output, "Content-Length: 0\r\n");
    content-length =>
      put-string(output, "Content-Length: ");
      put-integer(output, content-length, 10);
      put-string(output, "\r\n");
    // The response to a HEAD request has the same fields as it would for GET.
    request.%minor-version > 0 =>
      put-string(output, "Transfer-Encoding: chunked\r\n");
  end;
  put-string(output, "\r\n");
end function;
