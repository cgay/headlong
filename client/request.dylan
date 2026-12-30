Module: http-client-internals
Synopsis: Making requests


// --------------------------------------------------------------------------------
// Request bodies

define constant <body>
  = type-union(<bytes>, <parameters>, <string-table>, <stream>);

define constant $form-content-type :: <byte-string> = "application/x-www-form-urlencoded";

// Return what to send for a body, which is bytes or a stream, and its type if that's known.
define generic encode-body
    (body :: false-or(<body>))
 => (body :: type-union(<bytes>, <stream>), content-type :: false-or(<byte-string>));

define method encode-body
    (body == #f) => (body :: <bytes>, content-type :: false-or(<byte-string>))
  values("", #f)
end method;

define method encode-body
    (body :: <bytes>) => (body :: <bytes>, content-type :: false-or(<byte-string>))
  values(body, #f)
end method;

define method encode-body
    (body :: <stream>) => (body :: <stream>, content-type :: false-or(<byte-string>))
  values(body, #f)
end method;

define method encode-body
    (body :: <parameters>) => (body :: <bytes>, content-type :: false-or(<byte-string>))
  values(format-urlencoded-form(body), $form-content-type)
end method;

define method encode-body
    (body :: <string-table>) => (body :: <bytes>, content-type :: false-or(<byte-string>))
  let parameters = make(<parameters>);
  for (value keyed-by name in body)
    add-parameter(parameters, name, value);
  end;
  encode-body(parameters)
end method;


// --------------------------------------------------------------------------------
// One request, without any redirects

// Everything here stays the same if the request is sent again. Redirects make a new one.
define sealed class <client-request> (<object>)
  constant slot %method :: <byte-string>, required-init-keyword: method:;
  constant slot %url :: <url>, required-init-keyword: url:;
  constant slot %headers :: <sequence>, required-init-keyword: headers:; // Names and values
  constant slot %body :: type-union(<bytes>, <stream>), required-init-keyword: body:;
end class;

// These say where the request ends or what happens to the connection, so they must agree with what
// is really sent.
define constant $reserved-headers :: <simple-object-vector>
  = vector("Connection", "Content-Length", "Transfer-Encoding");

define function check-headers (headers :: <sequence>) => ()
  if (odd?(headers.size))
    client-error("headers: must have a value for every name: %=", headers);
  end;
  for (i :: <integer> from 0 below headers.size by 2)
    let name = headers[i];
    let value = headers[i + 1];
    if (~instance?(name, <byte-string>) | ~valid-header-name?(name))
      client-error("invalid header field name: %=", name);
    end;
    if (~instance?(value, <byte-string>) | ~valid-header-value?(value))
      client-error("the value of the %s header field is invalid: %=", name, value);
    end;
    if (any?(curry(string-equal-ic?, name), $reserved-headers))
      client-error("the %s header field is set by the client library", name);
    end;
  end;
end function;

define function find-header
    (headers :: <sequence>, name :: <byte-string>) => (value :: false-or(<byte-string>))
  iterate loop (i :: <integer> = 0)
    if (i < headers.size)
      if (string-equal-ic?(headers[i], name)) headers[i + 1] else loop(i + 2) end
    end
  end
end function;

define function has-header? (headers :: <sequence>, name :: <byte-string>) => (has? :: <boolean>)
  find-header(headers, name) & #t
end function;

// RFC 9110, section 8.6. Methods other than these don't usually have a body. The length of a
// stream isn't known.
define function needs-content-length? (request :: <client-request>) => (needs? :: <boolean>)
  let body = request.%body;
  ~instance?(body, <stream>)
    & (~empty?(body) | member?(request.%method, #("POST", "PUT", "PATCH"), test: \=))
end function;

define function remove-headers
    (headers :: <sequence>, names :: <sequence>) => (headers :: <sequence>)
  let result = make(<stretchy-vector>);
  for (i :: <integer> from 0 below headers.size by 2)
    if (~any?(curry(string-equal-ic?, headers[i]), names))
      add!(result, headers[i]);
      add!(result, headers[i + 1]);
    end;
  end;
  result
end function;

define function put-request-head
    (output :: <byte-buffer>, client :: <http-client>, request :: <client-request>) => ()
  let headers = request.%headers;
  let body = request.%body;
  local method put-field (name :: <byte-string>, value :: <byte-string>)
          put-string(output, name);
          put-string(output, ": ");
          put-string(output, value);
          put-string(output, "\r\n");
        end;
  put-string(output, request.%method);
  put-string(output, " ");
  put-string(output, request.%url.%target);
  put-string(output, " HTTP/1.1\r\n");
  if (~has-header?(headers, "Host"))
    put-field("Host", request.%url.url-authority);
  end;
  if (client.%user-agent & ~has-header?(headers, "User-Agent"))
    put-field("User-Agent", client.%user-agent);
  end;
  for (i :: <integer> from 0 below headers.size by 2)
    put-field(headers[i], headers[i + 1]);
  end;
  if (instance?(body, <stream>))
    put-field("Transfer-Encoding", "chunked");
  elseif (needs-content-length?(request))
    put-field("Content-Length", integer-to-string(body.size));
  end;
  put-string(output, "\r\n");
end function;

// Bodies are sent in pieces of up to this size, and the timeout applies to each.
define constant $piece-bytes :: <integer> = 65536;

// A body that's no larger than this is sent together with the head.
define constant $small-body-bytes :: <integer> = 16384;

// Send a request. Returns #f if the server responded with an error before the end of the body, in
// which case the rest isn't sent. Either way, the head of the response may already have been
// parsed.
define function send-request
    (client :: <http-client>, conn :: <client-connection>, request :: <client-request>,
     timeouts :: <timeouts>)
 => (complete? :: <boolean>, response? :: <boolean>)
  let sock = conn.%socket;
  let output = conn.%output;
  let body = request.%body;
  let response? = #f;
  local
    method send (bytes :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
      send-bytes(sock, bytes, start: bpos, end: epos,
                 timeout: limit-timeout(timeouts, timeouts.%read));
    end,
    method send-output () => ()
      send(output.byte-buffer-bytes, 0, output.byte-buffer-count);
      output.byte-buffer-count := 0;
    end,
    // Wait until more can be sent. Meanwhile look for a response, because if the server doesn't
    // want the body it may never read it (RFC 9112, section 9.5).
    method continue? () => (continue? :: <boolean>)
      if (response?)
        #t
      else
        let timeout = limit-timeout(timeouts, timeouts.%read);
        let (input?, output?) = wait-for-socket(sock, output?: #t, timeout: timeout);
        if (input?)
          if (~receive-more(conn, timeouts))
            incomplete-response-error("the server closed the connection before receiving the"
                                        " whole request");
          end;
          response? := parse-response-head(conn);
          if (response? & conn.%head.response-head-status >= $status-bad-request)
            #f
          else
            continue?()
          end
        else
          // If it isn't ready for either, the timeout has expired, and sending will signal that.
          #t
        end
      end
    end;
  output.byte-buffer-count := 0;
  put-request-head(output, client, request);
  if (instance?(body, <stream>))
    let complete?
      = iterate loop ()
          let piece = read-piece(body);
          put-integer(output, piece.size, 16);
          put-string(output, "\r\n");
          put-bytes(output, piece, 0, piece.size);
          put-string(output, "\r\n");
          send-output();
          empty?(piece) | (continue?() & loop())
        end;
    values(complete?, response?)
  elseif (body.size <= $small-body-bytes)
    put-bytes(output, body, 0, body.size);
    send-output();
    values(#t, #f)
  else
    send-output();
    let complete?
      = iterate loop (bpos :: <integer> = 0)
          bpos == body.size
            | (continue?()
                 & begin
                     let epos = min(bpos + $piece-bytes, body.size);
                     send(body, bpos, epos);
                     loop(epos)
                   end)
        end;
    values(complete?, response?)
  end
end function;

// Return the next part of a stream's contents. It's empty only at the end. This doesn't use
// read-into! because on a <sequence-stream> that loses the elements if there are too few.
define function read-piece (stream :: <stream>) => (piece :: <bytes>)
  let (piece, count)
    = block ()
        values(read(stream, $small-body-bytes), $small-body-bytes)
      exception (err :: <incomplete-read-error>)
        values(err.stream-error-sequence, err.stream-error-count)
      exception (<end-of-stream-error>)
        values("", 0)
      end;
  let piece = if (count == piece.size) piece else copy-sequence(piece, end: count) end;
  if (instance?(piece, <bytes>)) piece else as(<byte-vector>, piece) end
end function;

// Send a request and receive the head of the response.
define function exchange
    (client :: <http-client>, request :: <client-request>, timeouts :: <timeouts>)
 => (response :: <client-response>)
  // If the server closed an idle connection just as the request was sent, the request can be sent
  // again, but only if handling it twice would have the same effect (RFC 9110, section 9.2.2).
  // The second attempt uses a new connection, so there's never a third, except if a server that
  // uses HTTP/2 says that it ignored the request.
  let retry? = idempotent-method?(request.%method) & ~instance?(request.%body, <stream>);
  iterate try (new? :: <boolean> = #f, count :: <integer> = 1)
    let conn = get-connection(client, request.%url, timeouts, new?);
    let response
      = if (instance?(conn, <http2-exchange>))
          http2-response(client, conn, request, timeouts,
                         idempotent-method?(request.%method))
        else
          block ()
            exchange-on-connection(client, conn, request, timeouts)
          exception (err :: type-union(<connection-reset-error>, <incomplete-response-error>),
                     test: method (_)
                             retry? & conn.%reused? & ~conn.%response-started?
                           end)
            #f
          end
        end;
    if (~response & count == $maximum-attempts)
      incomplete-response-error("the server refused the request several times");
    end;
    response | try(#t, count + 1)
  end
end function;

define constant $maximum-attempts :: <integer> = 4;

define function idempotent-method? (name :: <byte-string>) => (idempotent? :: <boolean>)
  member?(name, #("GET", "HEAD", "PUT", "DELETE", "OPTIONS", "TRACE", "QUERY"), test: \=)
end function;

define function exchange-on-connection
    (client :: <http-client>, conn :: <client-connection>, request :: <client-request>,
     timeouts :: <timeouts>)
 => (response :: <client-response>)
  let response = #f;
  block ()
    let (complete?, response?)
      = block ()
          send-request(client, conn, request, timeouts)
        exception (err :: <connection-reset-error>)
          // The server may have sent a response and then closed the connection, without reading
          // the whole request. If there isn't one, this signals an error.
          values(#f, #f)
        end;
    if (~response?)
      read-response-head(conn, timeouts);
    end;
    response := make-response(client, conn, timeouts, request.%url, request.%method, complete?)
  cleanup
    if (~response)
      discard-connection(client, conn);
    end;
  end
end function;


// --------------------------------------------------------------------------------
// Redirects

// Return the request to make next if `response` is a redirect that can be followed (RFC 9110,
// section 15.4), or #f.
define function redirected-request
    (request :: <client-request>, response :: <client-response>)
 => (request :: false-or(<client-request>))
  let status = response.%status;
  let location = client-response-header(response, "Location");
  let method-name = request.%method;
  let get? = status == $status-see-other
               | ((status == $status-moved-permanently | status == $status-found)
                    & method-name = "POST");
  if (location
        & member?(status, $redirect-statuses)
        // A stream can't be read again.
        & (get? | ~instance?(request.%body, <stream>)))
    let url = block ()
                resolve-url(request.%url, location)
              exception (<http-client-error>)
                #f
              end;
    if (url)
      let headers = request.%headers;
      if (get?)
        headers := remove-headers(headers, #("Content-Type", "Content-Encoding",
                                             "Content-Language", "Content-Location"));
      end;
      // These were meant only for the original server.
      if (url.url-origin ~= request.%url.url-origin)
        headers := remove-headers(headers, #("Authorization", "Proxy-Authorization", "Cookie",
                                             "Host"));
      end;
      make(<client-request>,
           method: if (get? & method-name ~= "HEAD") "GET" else method-name end,
           url: url,
           headers: headers,
           body: if (get?) "" else request.%body end)
    end
  end
end function;

define constant $redirect-statuses :: <list>
  = list($status-moved-permanently, $status-found, $status-see-other,
         $status-temporary-redirect, $status-permanent-redirect);


// --------------------------------------------------------------------------------
// The API

// Make a request, and return the response when its head has been received. The caller must close
// it. Redirects are followed first.
define function open-http-response
    (url :: <string>,
     #key client :: <http-client> = $default-client,
          method: method-name :: <byte-string> = "GET",
          headers :: <sequence> = #(),
          body :: false-or(<body>) = #f,
          content-type :: false-or(<byte-string>) = #f,
          follow-redirects :: <boolean> = #t,
          check-status :: <boolean> = #f,
          connect-timeout :: <timeout> = client.%connect-timeout,
          read-timeout :: <timeout> = client.%read-timeout,
          total-timeout :: <timeout> = client.%total-timeout)
 => (response :: <client-response>)
  let timeouts = make(<timeouts>,
                      connect: connect-timeout, read: read-timeout, total: total-timeout);
  if (~valid-header-name?(method-name) | method-name = "CONNECT")
    client-error("invalid request method %=", method-name);
  end;
  let (body, default-type) = encode-body(body);
  let type = content-type | (~has-header?(headers, "Content-Type") & default-type);
  let headers = if (type) concatenate(headers, vector("Content-Type", type)) else headers end;
  check-headers(headers);
  let request = make(<client-request>,
                     method: method-name, url: parse-url(url), headers: headers, body: body);
  iterate loop (request :: <client-request> = request, redirect-count :: <integer> = 0)
    let response = exchange(client, request, timeouts);
    let next = follow-redirects & redirected-request(request, response);
    if (next)
      close(response);
      if (redirect-count == client.%maximum-redirects)
        error(make(<too-many-redirects-error>,
                   format-string: "more than %d redirects from %s",
                   format-arguments: list(client.%maximum-redirects, url)));
      end;
      loop(next, redirect-count + 1)
    elseif (check-status & response.%status >= $status-bad-request)
      // Make the body available to the handler for the error.
      finish-reading(response);
      error(make(<http-response-error>,
                 response: response,
                 format-string: "the response to %s %s has status %d",
                 format-arguments: list(request.%method, request.%url.url-string,
                                        response.%status)))
    else
      response
    end
  end iterate
end function;

// Read the whole body, or close the connection if that fails.
define function finish-reading
    (response :: <client-response>) => (response :: <client-response>)
  block ()
    client-response-body(response);
  cleanup
    if (~response.%body)
      close(response, abort?: #t);
    end;
  end;
  response
end function;

// Bind a variable to a response, execute the body, and close the response. The options are those
// of open-http-response.
define macro with-http-response
  { with-http-response (?var:variable = ?url:expression, #rest ?options:expression) ?:body end }
    => { let _response = #f;
         block ()
           _response := open-http-response(?url, ?options);
           let ?var = _response;
           ?body
         cleanup
           if (_response)
             close(_response);
           end;
         end }
end macro;

// Make a request and read the whole response. The options are those of open-http-response, except
// for method:.
define function http-request
    (method-name :: <byte-string>, url :: <string>, #rest options, #key, #all-keys)
 => (response :: <client-response>)
  finish-reading(apply(open-http-response, url, method: method-name, options))
end function;

define function http-get
    (url :: <string>, #rest options, #key, #all-keys) => (response :: <client-response>)
  apply(http-request, "GET", url, options)
end function;

define function http-head
    (url :: <string>, #rest options, #key, #all-keys) => (response :: <client-response>)
  apply(http-request, "HEAD", url, options)
end function;

define function http-delete
    (url :: <string>, #rest options, #key, #all-keys) => (response :: <client-response>)
  apply(http-request, "DELETE", url, options)
end function;

define function http-post
    (url :: <string>, body :: false-or(<body>), #rest options, #key, #all-keys)
 => (response :: <client-response>)
  apply(http-request, "POST", url, body: body, options)
end function;

define function http-put
    (url :: <string>, body :: false-or(<body>), #rest options, #key, #all-keys)
 => (response :: <client-response>)
  apply(http-request, "PUT", url, body: body, options)
end function;

define function http-patch
    (url :: <string>, body :: false-or(<body>), #rest options, #key, #all-keys)
 => (response :: <client-response>)
  apply(http-request, "PATCH", url, body: body, options)
end function;

define function http-query
    (url :: <string>, body :: false-or(<body>), #rest options, #key, #all-keys)
 => (response :: <client-response>)
  apply(http-request, "QUERY", url, body: body, options)
end function;
