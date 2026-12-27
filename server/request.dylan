Module: http-server-internals
Synopsis: Requests, as seen by handlers


define sealed class <request> (<object>)
  constant slot %connection :: <exchange>,
    required-init-keyword: connection:;
  constant slot %head :: <request-head>,
    required-init-keyword: head:;
  slot %target :: <byte-string> = "";
  slot %path :: <byte-string> = "";
  slot %query :: false-or(<byte-string>) = #f;
  // The host and port in the target, if it's a whole URI.
  slot %authority :: false-or(<byte-string>) = #f;
  // These are parsed when they're first asked for.
  slot %query-parameters :: false-or(<parameters>) = #f;
  slot %cookies :: false-or(<parameters>) = #f;
  // Whether the head was parsed, and whether the request has been added to the access log.
  slot %valid? :: <boolean> = #f;
  slot %logged? :: <boolean> = #f;

  // What the client needs in the response.
  slot %head? :: <boolean> = #f;        // It's a HEAD request.
  slot %minor-version :: <integer> = 1;
  slot %persistent? :: <boolean> = #f;

  // The body. It's read first from the socket's own buffer. If it isn't all there, the rest is
  // received into %body-buffer, so that the head isn't overwritten or moved.
  slot %body-finished? :: <boolean> = #t;
  slot %body-remaining :: <integer> = 0; // If it isn't chunked.
  slot %body-decoder :: false-or(<chunked-decoder>) = #f;
  slot %body-buffer :: false-or(<socket-buffer>) = #f;
  slot %body-buffer-used? :: <boolean> = #f;
  // Whether the client is waiting for a 100 response before it sends the body.
  slot %continue-expected? :: <boolean> = #f;
end class;

// Prepare for a new request, for which the head has just been parsed.
define function reset-request (request :: <request>) => ()
  let head = request.%head;
  let fields = head.message-head-fields;
  let minor-version = head.message-head-minor-version;
  let target = head.request-head-target;
  request.%target := target;
  set-path-and-query(request, target, head.request-head-target-form);
  request.%query-parameters := #f;
  request.%cookies := #f;
  request.%valid? := #t;
  request.%logged? := #f;
  request.%head? := head.request-head-method = "HEAD";
  request.%minor-version := minor-version;
  // RFC 9112, section 9.3.
  request.%persistent?
    := ~header-has-token?(fields, "Connection", "close")
         & (minor-version > 0 | header-has-token?(fields, "Connection", "keep-alive"));
  let (framing, content-length) = request-body-framing(head);
  request.%body-remaining := content-length | 0;
  request.%body-decoder
    := framing == #"chunked"
         & make(<chunked-decoder>, limits: request.%connection.%server.%limits);
  request.%body-finished? := framing == #"none" | content-length == 0;
  request.%body-buffer-used? := #f;
  // An HTTP/1.0 client doesn't understand a 100 response (RFC 9110, section 10.1.1).
  request.%continue-expected?
    := ~request.%body-finished?
         & minor-version > 0
         & header-has-token?(fields, "Expect", "100-continue");
end function;

// Prepare to respond to a request for which the head is invalid, so nothing is known about it.
define function reset-request-after-error (request :: <request>) => ()
  request.%valid? := #f;
  request.%logged? := #f;
  request.%head? := #f;
  request.%minor-version := 1;
  request.%persistent? := #f;
  request.%body-finished? := #t;
  request.%body-buffer-used? := #f;
  request.%continue-expected? := #f;
end function;

// RFC 9112, section 3.2.
define function set-path-and-query
    (request :: <request>, target :: <byte-string>, form :: <symbol>) => ()
  local method find (char :: <byte-character>, start :: <integer>)
         => (index :: false-or(<integer>))
          iterate loop (i :: <integer> = start)
            if (i < target.size)
              if (target[i] == char) i else loop(i + 1) end
            end
          end
        end;
  // Only a proxy is normally sent a whole URI, but a server must accept it.
  request.%authority := #f;
  let bpos = if (form == #"absolute")
               let colon :: <integer> = find(':', 0);
               let authority
                 = if (colon + 2 < target.size
                         & target[colon + 1] == '/' & target[colon + 2] == '/')
                     colon + 3
                   else
                     colon + 1
                   end;
               let authority-epos = min(find('/', authority) | target.size,
                                        find('?', authority) | target.size);
               request.%authority
                 := copy-sequence(target, start: authority, end: authority-epos);
               authority-epos
             else
               0
             end;
  let query = find('?', bpos);
  let epos = query | target.size;
  request.%path := if (bpos == epos)
                     "/"
                   elseif (bpos == 0 & epos == target.size)
                     target
                   else
                     copy-sequence(target, start: bpos, end: epos)
                   end;
  request.%query := query & copy-sequence(target, start: query + 1);
end function;

define function request-method (request :: <request>) => (method-name :: <byte-string>)
  request.%head.request-head-method
end function;

define function request-target (request :: <request>) => (target :: <byte-string>)
  request.%target
end function;

define function request-path (request :: <request>) => (path :: <byte-string>)
  request.%path
end function;

define function request-query (request :: <request>) => (query :: false-or(<byte-string>))
  request.%query
end function;

define function request-header
    (request :: <request>, name :: <byte-string>) => (value :: false-or(<byte-string>))
  header-value(request.%head.message-head-fields, name)
end function;

// Return the name or address of the host that the request is for, in lowercase and without a
// port, or #f if there isn't one, as is possible in HTTP/1.0. If the target is a whole URI, the
// Host field must be ignored (RFC 9112, section 3.2.2).
define function request-host (request :: <request>) => (host :: false-or(<byte-string>))
  let host = host-without-port(request.%authority | request-header(request, "Host") | "");
  ~empty?(host) & as-lowercase(host)
end function;

// The host may be an IPv6 address in brackets, which has colons of its own.
define function host-without-port (host :: <byte-string>) => (host :: <byte-string>)
  let colon = find-last(host, ':');
  let bracket = find-last(host, ']');
  if (colon & (~bracket | bracket < colon))
    copy-sequence(host, end: colon)
  else
    host
  end
end function;

// Return whether the request was sent using TLS.
define function request-secure? (request :: <request>) => (secure? :: <boolean>)
  let exchange = request.%connection;
  select (exchange by instance?)
    <connection> => exchange.tls?;
    <http2-exchange> => exchange.%connection.tls?;
  end
end function;

define function request-client-address
    (request :: <request>) => (address :: <byte-string>)
  request.%connection.%client-address
end function;

define function request-query-parameters
    (request :: <request>) => (parameters :: <parameters>)
  request.%query-parameters
    | (request.%query-parameters := with-valid-values
                                      parse-urlencoded-form(request.%query | "")
                                    end)
end function;

define function request-cookies (request :: <request>) => (cookies :: <parameters>)
  request.%cookies
    | begin
        let cookies = make(<parameters>);
        for (value in header-values(request.%head.message-head-fields, "Cookie"))
          parse-cookies(value, parameters: cookies);
        end;
        request.%cookies := cookies
      end
end function;


// --------------------------------------------------------------------------------
// Bodies

define constant $body-buffer-bytes :: <integer> = 16384;

define sealed method read-body-bytes
    (request :: <request>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  let exchange = request.%connection;
  if (instance?(exchange, <connection>))
    read-http1-body(request, exchange)
  else
    read-http2-body(request, exchange)
  end
end method;

define function read-http1-body
    (request :: <request>, conn :: <connection>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  iterate loop ()
    let buffer = body-source(request);
    let data = buffer.buffer-data;
    let bpos = buffer.buffer-bpos;
    let epos = buffer.buffer-epos;
    if (request.%body-finished?)
      values(data, bpos, bpos)
    else
      if (~conn.%input-ok?)
        error(make(<incomplete-body-error>,
                   format-string: "can't read the request body after an earlier error"));
      end;
      let (body-bpos :: <integer>, body-epos :: <integer>)
        = if (request.%body-decoder)
            conn.%input-ok? := #f;      // In case it's invalid.
            let (body-bpos, body-epos, next)
              = decode-chunked(request.%body-decoder, data, bpos, epos);
            conn.%input-ok? := #t;
            buffer.buffer-bpos := next;
            request.%body-finished? := chunked-decoder-finished?(request.%body-decoder);
            values(body-bpos, body-epos)
          else
            let next = bpos + min(epos - bpos, request.%body-remaining);
            buffer.buffer-bpos := next;
            request.%body-remaining := request.%body-remaining - (next - bpos);
            request.%body-finished? := request.%body-remaining == 0;
            values(bpos, next)
          end;
      if (body-bpos < body-epos | request.%body-finished?)
        values(data, body-bpos, body-epos)
      else
        receive-body(request);
        loop()
      end
    end
  end iterate
end function;

define function body-source (request :: <request>) => (buffer :: <socket-buffer>)
  if (request.%body-buffer-used?)
    request.%body-buffer
  else
    request.request-input-buffer
  end
end function;

// Only for HTTP/1.1.
define inline function request-input-buffer
    (request :: <request>) => (buffer :: <socket-buffer>)
  let conn :: <connection> = request.%connection;
  conn.%socket.socket-input-buffer
end function;

define function receive-body (request :: <request>) => ()
  let conn :: <connection> = request.%connection;
  if (~request.%body-buffer-used?)
    start-body-buffer(request);
  end;
  if (request.%continue-expected?)
    request.%continue-expected? := #f;
    // It would be confusing after the start of the final response.
    if (~conn.%response.%started?)
      send-all(conn, $continue-response, 0, $continue-response.size);
    end;
  end;
  if (receive-into(conn, request.%body-buffer, conn.%server.%body-timeout) == 0)
    conn.%input-ok? := #f;
    error(make(<incomplete-body-error>,
               format-string: "the client closed the connection before the end of the"
                 " request body"));
  end;
end function;

define constant $continue-response :: <byte-string> = "HTTP/1.1 100 Continue\r\n\r\n";

// Start using the body buffer. If there's an incomplete trailer section in the socket's buffer
// it must be moved, because it has to be all in one place.
define function start-body-buffer (request :: <request>) => ()
  let from = request.request-input-buffer;
  let nbytes = from.unconsumed-bytes;
  let to = request.%body-buffer;
  if (~to | to.buffer-data.size < nbytes)
    to := make(<socket-buffer>,
               data: make(<byte-vector>, size: max($body-buffer-bytes, nbytes), fill: 0));
    request.%body-buffer := to;
  end;
  copy-bytes(to.buffer-data, 0, from.buffer-data, from.buffer-bpos, nbytes);
  to.buffer-bpos := 0;
  to.buffer-epos := nbytes;
  from.buffer-bpos := from.buffer-epos;
  request.%body-buffer-used? := #t;
end function;

// If a handler doesn't read all of a body, the rest is skipped if there's no more than this.
// Otherwise it's quicker for the client to make a new connection.
define constant $maximum-skipped-bytes :: <integer> = 65536;

// Whether it makes sense to skip what remains of the body, as far as is known. If the client is
// still waiting for a 100 response there's no way to know whether it will send the body.
define function body-skippable? (request :: <request>) => (skippable? :: <boolean>)
  request.%body-finished?
    | (~request.%continue-expected?
         & request.%body-remaining <= $maximum-skipped-bytes)
end function;

// Move past the end of the body, so that the next request is at the start of the socket's
// buffer. Returns #f if there's too much to skip.
define function skip-body (request :: <request>) => (skipped? :: <boolean>)
  iterate loop (total :: <integer> = 0)
    if (request.%body-finished?)
      if (request.%body-buffer-used?)
        // There may be part of the next request in the body buffer.
        exchange-buffers(request.request-input-buffer, request.%body-buffer);
        request.%body-buffer-used? := #f;
      end;
      #t
    elseif (total <= $maximum-skipped-bytes & body-skippable?(request))
      let (_, bpos, epos) = read-body-bytes(request);
      loop(total + epos - bpos)
    end
  end
end function;

define function exchange-buffers (b1 :: <socket-buffer>, b2 :: <socket-buffer>) => ()
  let data = b1.buffer-data;
  let bpos = b1.buffer-bpos;
  let epos = b1.buffer-epos;
  b1.buffer-data := b2.buffer-data;
  b1.buffer-bpos := b2.buffer-bpos;
  b1.buffer-epos := b2.buffer-epos;
  b2.buffer-data := data;
  b2.buffer-bpos := bpos;
  b2.buffer-epos := epos;
end function;
