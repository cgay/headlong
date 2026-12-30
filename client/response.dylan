Module: http-client-internals
Synopsis: Responses, as seen by applications


// A response is an input stream for its body. It's for use by one thread at a time.
define sealed class <client-response> (<stream>)
  constant slot %client :: <http-client>, required-init-keyword: client:;
  constant slot %timeouts :: <timeouts>, required-init-keyword: timeouts:;
  constant slot %url :: <url>, required-init-keyword: url:;
  constant slot %status :: <integer>, required-init-keyword: status:;
  constant slot %reason :: <byte-string>, required-init-keyword: reason:;
  constant slot %fields :: <header-fields>, required-init-keyword: fields:;
  slot %open? :: <boolean> = #t;
  slot %closing? :: <boolean> = #f;

  // #f after the connection has been closed or returned to the pool. That happens as soon as the
  // application asks for something after the last piece of the body.
  slot %connection :: type-union(singleton(#f), <client-connection>, <http2-exchange>),
    required-init-keyword: connection:;
  // Whether another request can use the connection after the end of the body.
  slot %reusable? :: <boolean>, required-init-keyword: reusable?:;

  constant slot %framing :: <symbol>, required-init-keyword: framing:;
  slot %body-finished? :: <boolean> = #f; // All of it has been received.
  slot %body-remaining :: <integer> = 0;  // If the framing is #"length"
  slot %body-count :: <integer> = 0;      // If the framing is #"until-close"
  constant slot %body-decoder :: false-or(<chunked-decoder>) = #f,
    init-keyword: decoder:;

  slot %trailers :: <header-fields> = make(<header-fields>);

  // What hasn't been read of the last piece of the body, in the socket's input buffer or in %body.
  slot %data :: <byte-vector> = make(<byte-vector>, size: 0);
  slot %bpos :: <integer> = 0;
  slot %epos :: <integer> = 0;
  // The whole body, or as much as hadn't been read when the application asked for all of it.
  slot %body :: false-or(<byte-vector>) = #f;
end class;

// Make a response, given a connection that has just received the head. If the request wasn't sent
// completely then `reusable?` is false.
define function make-response
    (client :: <http-client>, conn :: <client-connection>, timeouts :: <timeouts>, url :: <url>,
     method-name :: <byte-string>, reusable? :: <boolean>)
 => (response :: <client-response>)
  let head = conn.%head;
  let fields = head.message-head-fields;
  let (framing, content-length) = response-body-framing(head, method-name);
  let status = head.response-head-status;
  // RFC 9112, section 9.3.
  let persistent?
    = ~header-has-token?(fields, "Connection", "close")
        & (head.message-head-minor-version > 0
             | header-has-token?(fields, "Connection", "keep-alive"));
  let response
    = make(<client-response>,
           client: client,
           timeouts: timeouts,
           url: url,
           status: status,
           reason: head.response-head-reason,
           fields: copy-header-fields(fields),
           connection: conn,
           reusable?: reusable? & persistent? & framing ~== #"until-close"
                        & status ~== $status-switching-protocols,
           framing: framing,
           decoder: framing == #"chunked"
                      & make(<chunked-decoder>, limits: client.%limits));
  response.%body-remaining := content-length | 0;
  if (framing == #"none" | content-length == 0)
    response.%body-finished? := #t;
    finish-with-connection(response);
  end;
  response
end function;

define function client-response-url (response :: <client-response>) => (url :: <byte-string>)
  response.%url.url-string
end function;

define function client-response-status (response :: <client-response>) => (status :: <integer>)
  response.%status
end function;

define function client-response-reason
    (response :: <client-response>) => (reason :: <byte-string>)
  response.%reason
end function;

define function client-response-headers
    (response :: <client-response>) => (fields :: <header-fields>)
  response.%fields
end function;

define function client-response-header
    (response :: <client-response>, name :: <byte-string>)
 => (value :: false-or(<byte-string>))
  header-value(response.%fields, name)
end function;

// These are complete only after the end of the body.
define function client-response-trailers
    (response :: <client-response>) => (fields :: <header-fields>)
  response.%trailers
end function;


// --------------------------------------------------------------------------------
// The connection

// Return the connection to the pool, if possible, or close it.
define function finish-with-connection (response :: <client-response>) => ()
  let conn = response.%connection;
  if (instance?(conn, <http2-exchange>))
    response.%connection := #f;
    finish-exchange(conn);
  elseif (conn)
    response.%connection := #f;
    let buffer = conn.%socket.socket-input-buffer;
    // There can't be anything after the response, because there hasn't been another request.
    if (response.%reusable?
          & response.%body-finished?
          & buffer.buffer-bpos == buffer.buffer-epos)
      release-connection(response.%client, conn);
    else
      discard-connection(response.%client, conn);
    end;
  end;
end function;

define constant $maximum-interim-responses :: <integer> = 100;

// Receive at least one byte. Returns #f if the server has closed its end.
define function receive-more
    (conn :: <client-connection>, timeouts :: <timeouts>) => (more? :: <boolean>)
  let sock = conn.%socket;
  let buffer = sock.socket-input-buffer;
  if (buffer.buffer-bpos == buffer.buffer-epos)
    // Make the whole buffer available.
    buffer.buffer-bpos := 0;
    buffer.buffer-epos := 0;
  end;
  let nbytes = block ()
                 receive-bytes(sock, timeout: limit-timeout(timeouts, timeouts.%read))
               exception (<tls-truncation-error>)
                 // Someone else may have cut off the rest, so this isn't the same as the end.
                 incomplete-response-error("the connection ended, but the server didn't say that"
                                             " it had finished");
               end;
  if (nbytes > 0)
    conn.%response-started? := #t;
  end;
  nbytes > 0
end function;

// Parse the head of a response if all of it has been received, skipping any interim responses,
// such as 103 (RFC 9110, section 15.2).
define function parse-response-head
    (conn :: <client-connection>) => (parsed? :: <boolean>)
  let head = conn.%head;
  let buffer = conn.%socket.socket-input-buffer;
  iterate loop (interim-count :: <integer> = 0)
    let next = parse-head(head, buffer.buffer-data, buffer.buffer-bpos, buffer.buffer-epos);
    if (~next)
      #f
    else
      buffer.buffer-bpos := next;
      let status = head.response-head-status;
      if (status >= 200 | status == $status-switching-protocols)
        #t
      elseif (interim-count == $maximum-interim-responses)
        incomplete-response-error("there are too many interim responses")
      else
        loop(interim-count + 1)
      end
    end
  end
end function;

define function read-response-head
    (conn :: <client-connection>, timeouts :: <timeouts>) => ()
  iterate loop ()
    if (~parse-response-head(conn))
      if (~receive-more(conn, timeouts))
        incomplete-response-error("the server closed the connection before sending a response");
      end;
      loop();
    end;
  end;
end function;


// --------------------------------------------------------------------------------
// The body

define function check-open (response :: <client-response>) => ()
  if (~response.%open?)
    error(make(<stream-closed-error>, stream: response,
               format-string: "the HTTP response has been closed"));
  end;
end function;

// Make sure that %data has something that hasn't been read, waiting for it if necessary. Returns
// #f at the end of the body.
define inline function data-available?
    (response :: <client-response>) => (available? :: <boolean>)
  response.%bpos < response.%epos | next-piece(response)
end function;

define function next-piece (response :: <client-response>) => (available? :: <boolean>)
  check-open(response);
  if (response.%body-finished?)
    // The application has finished with the last piece, so the buffer can be used again.
    finish-with-connection(response);
    #f
  else
    let conn = response.%connection
                 | incomplete-response-error("can't read the response after an earlier error");
    let done? = #f;
    block ()
      if (instance?(conn, <http2-exchange>))
        find-http2-piece(response, conn);
      else
        find-piece(response, conn);
      end;
      done? := #t;
    cleanup
      if (~done?)
        response.%reusable? := #f;
        finish-with-connection(response);
      end;
    end;
    response.%bpos < response.%epos | next-piece(response)
  end
end function;

// Set the bounds of the next piece. It's empty only if that's the end of the body.
define function find-piece
    (response :: <client-response>, conn :: <client-connection>) => ()
  let buffer = conn.%socket.socket-input-buffer;
  iterate loop ()
    let data = buffer.buffer-data;
    let bpos = buffer.buffer-bpos;
    let epos = buffer.buffer-epos;
    let (body-bpos :: <integer>, body-epos :: <integer>)
      = select (response.%framing)
          #"chunked" =>
            let decoder = response.%body-decoder;
            let (body-bpos, body-epos, next) = decode-chunked(decoder, data, bpos, epos);
            buffer.buffer-bpos := next;
            response.%body-finished? := chunked-decoder-finished?(decoder);
            if (response.%body-finished?)
              response.%trailers := copy-header-fields(chunked-decoder-trailers(decoder));
            end;
            values(body-bpos, body-epos);
          #"length" =>
            let next = bpos + min(epos - bpos, response.%body-remaining);
            buffer.buffer-bpos := next;
            response.%body-remaining := response.%body-remaining - (next - bpos);
            response.%body-finished? := response.%body-remaining == 0;
            values(bpos, next);
          otherwise =>
            buffer.buffer-bpos := epos;
            count-body-bytes(response, epos - bpos);
            values(bpos, epos);
        end;
    if (body-bpos < body-epos | response.%body-finished?)
      response.%data := data;
      response.%bpos := body-bpos;
      response.%epos := body-epos;
    else
      if (response.%closing? & ~wait-for-socket(conn.%socket, timeout: 0))
        incomplete-response-error("the rest of the response hasn't been received");
      end;
      if (~receive-more(conn, response.%timeouts))
        if (response.%framing ~== #"until-close")
          incomplete-response-error("the server closed the connection before the end of the"
                                      " response");
        end;
        response.%body-finished? := #t;
      end;
      loop();
    end;
  end iterate;
end function;

// The other kinds of body are checked by http-shared.
define function count-body-bytes (response :: <client-response>, nbytes :: <integer>) => ()
  let limit = response.%client.%limits.http-limits-body-bytes;
  response.%body-count := response.%body-count + nbytes;
  if (limit & response.%body-count > limit)
    error(make(<http-parse-error>,
               status: $status-content-too-large,
               format-string: "message body is larger than %d bytes",
               format-arguments: list(limit)));
  end;
end function;

define sealed method read-body-bytes
    (response :: <client-response>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  data-available?(response);
  let bpos = response.%bpos;
  let epos = response.%epos;
  response.%bpos := epos;
  values(response.%data, bpos, epos)
end method;

// Read the whole body, or all that hasn't been read, and keep it.
define function client-response-body
    (response :: <client-response>) => (body :: <byte-vector>)
  response.%body
    | begin
        let body = read-rest(response);
        response.%data := body;
        response.%bpos := 0;
        response.%epos := body.size;
        response.%body := body
      end
end function;

define function client-response-text
    (response :: <client-response>) => (text :: <byte-string>)
  let body = client-response-body(response);
  copy-to-text(body, 0, body.size)
end function;

define function copy-to-text
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (text :: <byte-string>)
  let text = make(<byte-string>, size: epos - bpos);
  copy-bytes(text, 0, data, bpos, epos - bpos);
  text
end function;

define function read-rest (response :: <client-response>) => (bytes :: <byte-vector>)
  if (~data-available?(response))
    make(<byte-vector>, size: 0)
  elseif (response.%body-finished?)
    let (data, bpos, epos) = read-body-bytes(response);
    let bytes = copy-sequence(data, start: bpos, end: epos);
    next-piece(response);       // Finish with the connection.
    bytes
  else
    let bytes = make(<byte-buffer>);
    iterate loop ()
      let (data, bpos, epos) = read-body-bytes(response);
      if (bpos < epos)
        put-bytes(bytes, data, bpos, epos);
        loop();
      end;
    end;
    copy-sequence(bytes.byte-buffer-bytes, end: bytes.byte-buffer-count)
  end
end function;


// --------------------------------------------------------------------------------
// The stream protocol

define sealed method stream-element-type (response :: <client-response>) => (type :: <type>)
  <byte-character>
end method;

define sealed method stream-open? (response :: <client-response>) => (open? :: <boolean>)
  response.%open?
end method;

define sealed method stream-at-end? (response :: <client-response>) => (at-end? :: <boolean>)
  ~data-available?(response)
end method;

define sealed method stream-input-available?
    (response :: <client-response>) => (available? :: <boolean>)
  check-open(response);
  response.%bpos < response.%epos
    | (~response.%body-finished?
         & response.%connection
         & if (instance?(response.%connection, <http2-exchange>))
             stream-bytes-available?(response.%connection.%stream)
           else
             wait-for-socket(response.%connection.%socket, timeout: 0)
           end)
end method;

// If the rest of the body has already been received, the connection can be used again. Don't wait
// for it, since it might be long or never arrive. A body that was read completely can still be
// retrieved afterwards.
define sealed method close (response :: <client-response>, #key abort? :: <boolean>) => ()
  if (response.%open?)
    block ()
      // With HTTP/2 the server can be told not to send the rest.
      if (~abort? & instance?(response.%connection, <client-connection>))
        skip-available(response);
      end;
    cleanup
      response.%bpos := response.%epos;
      response.%open? := #f;
      finish-with-connection(response);
    exception (<error>)
      #f
    end;
  end;
end method;

define function skip-available (response :: <client-response>) => ()
  response.%closing? := #t;     // Never wait.
  iterate loop (total :: <integer> = 0)
    response.%bpos := response.%epos;
    if (~response.%body-finished?
          & total < $input-buffer-bytes
          & stream-input-available?(response))
      let (_, bpos, epos) = read-body-bytes(response);
      loop(total + epos - bpos);
    end;
  end;
end function;

define function end-of-response (response :: <client-response>, value)
  if (supplied?(value))
    value
  else
    error(make(<end-of-stream-error>, stream: response))
  end
end function;

define sealed method read-element
    (response :: <client-response>, #key on-end-of-stream = unsupplied()) => (element)
  if (data-available?(response))
    let bpos = response.%bpos;
    response.%bpos := bpos + 1;
    as(<byte-character>, response.%data[bpos])
  else
    end-of-response(response, on-end-of-stream)
  end
end method;

define sealed method peek
    (response :: <client-response>, #key on-end-of-stream = unsupplied()) => (element)
  if (data-available?(response))
    as(<byte-character>, response.%data[response.%bpos])
  else
    end-of-response(response, on-end-of-stream)
  end
end method;

define sealed method read
    (response :: <client-response>, n :: <integer>, #key on-end-of-stream = unsupplied())
 => (elements)
  let string = make(<byte-string>, size: n);
  let result = read-into!(response, n, string, on-end-of-stream: on-end-of-stream);
  if (result == on-end-of-stream) result else string end
end method;

define sealed method read-into!
    (response :: <client-response>, n :: <integer>, sequence :: <mutable-sequence>,
     #key start :: <integer> = 0, on-end-of-stream = unsupplied())
 => (count)
  iterate loop (count :: <integer> = 0)
    if (count >= n)
      count
    elseif (data-available?(response))
      let bpos = response.%bpos;
      let nbytes = min(n - count, response.%epos - bpos);
      copy-elements(sequence, start + count, response.%data, bpos, nbytes);
      response.%bpos := bpos + nbytes;
      loop(count + nbytes)
    elseif (supplied?(on-end-of-stream) | count == 0)
      end-of-response(response, on-end-of-stream)
    else
      error(make(<incomplete-read-error>,
                 stream: response,
                 count: count,
                 sequence: copy-sequence(sequence, start: start, end: start + count)))
    end
  end
end method;

define method copy-elements
    (to :: <bytes>, to-bpos :: <integer>, from :: <byte-vector>, from-bpos :: <integer>,
     count :: <integer>)
 => ()
  copy-bytes(to, to-bpos, from, from-bpos, count);
end method;

define method copy-elements
    (to :: <mutable-sequence>, to-bpos :: <integer>, from :: <byte-vector>,
     from-bpos :: <integer>, count :: <integer>)
 => ()
  for (i :: <integer> from 0 below count)
    to[to-bpos + i] := as(<byte-character>, from[from-bpos + i]);
  end;
end method;

define sealed method read-to-end (response :: <client-response>) => (elements :: <byte-string>)
  let bytes = read-rest(response);
  copy-to-text(bytes, 0, bytes.size)
end method;

// Like the method for other streams, this accepts a CR, an LF or both as the end of a line.
define sealed method read-line
    (response :: <client-response>, #key on-end-of-stream = unsupplied())
 => (line, newline? :: <boolean>)
  local method finish-line (parts :: <list>, newline? :: <boolean>)
          values(if (parts.tail == #()) parts.head else apply(concatenate, reverse!(parts)) end,
                 newline?)
        end;
  if (~data-available?(response))
    values(end-of-response(response, on-end-of-stream), #f)
  else
    // There's usually only one part, but a line can continue in the next piece.
    iterate loop (parts :: <list> = #())
      if (~data-available?(response))
        finish-line(parts, #f)
      else
        let data = response.%data;
        let bpos = response.%bpos;
        let epos = response.%epos;
        let line-epos = iterate scan (pos :: <integer> = bpos)
                          if (pos < epos & data[pos] ~== $lf & data[pos] ~== $cr)
                            scan(pos + 1)
                          else
                            pos
                          end
                        end;
        let parts = pair(copy-to-text(data, bpos, line-epos), parts);
        if (line-epos == epos)
          response.%bpos := epos;
          loop(parts)
        else
          response.%bpos := line-epos + 1;
          // The LF may be in the next piece.
          if (data[line-epos] == $cr & data-available?(response)
                & response.%data[response.%bpos] == $lf)
            response.%bpos := response.%bpos + 1;
          end;
          finish-line(parts, #t)
        end
      end
    end
  end
end method;

define constant $cr :: <integer> = as(<integer>, '\r');
define constant $lf :: <integer> = as(<integer>, '\n');
