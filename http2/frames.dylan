Module: http2-internals
Synopsis: Frames and error codes (RFC 9113, sections 4, 6 and 7)


// --------------------------------------------------------------------------------
// Errors

define constant $http2-no-error :: <integer> = #x0;
define constant $http2-protocol-error :: <integer> = #x1;
define constant $http2-internal-error :: <integer> = #x2;
define constant $http2-flow-control-error :: <integer> = #x3;
define constant $http2-settings-timeout :: <integer> = #x4;
define constant $http2-stream-closed :: <integer> = #x5;
define constant $http2-frame-size-error :: <integer> = #x6;
define constant $http2-refused-stream :: <integer> = #x7;
define constant $http2-cancel :: <integer> = #x8;
define constant $http2-compression-error :: <integer> = #x9;
define constant $http2-connect-error :: <integer> = #xa;
define constant $http2-enhance-your-calm :: <integer> = #xb;
define constant $http2-inadequate-security :: <integer> = #xc;
define constant $http2-http-1-1-required :: <integer> = #xd;

// Something is wrong with what the other side sent, so the connection must be closed.
define sealed class <http2-error> (<http-error>)
  constant slot http2-error-code :: <integer>,
    required-init-keyword: code:;
end class;

define function connection-error
    (code :: <integer>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  error(make(<http2-error>,
             code: code, format-string: format-string, format-arguments: format-arguments));
end function;

// A stream can't be used any more, because either side reset it or the connection failed.
define sealed class <http2-stream-error> (<http-error>)
  // Whether the other side has said that it did nothing with the request, so it can be sent again.
  constant slot http2-stream-refused? :: <boolean> = #f,
    init-keyword: refused?:;
end class;


// --------------------------------------------------------------------------------
// Frames

define constant $data-frame :: <integer> = 0;
define constant $headers-frame :: <integer> = 1;
define constant $priority-frame :: <integer> = 2;
define constant $rst-stream-frame :: <integer> = 3;
define constant $settings-frame :: <integer> = 4;
define constant $push-promise-frame :: <integer> = 5;
define constant $ping-frame :: <integer> = 6;
define constant $goaway-frame :: <integer> = 7;
define constant $window-update-frame :: <integer> = 8;
define constant $continuation-frame :: <integer> = 9;

define constant $end-stream-flag :: <integer> = #x1;
define constant $ack-flag :: <integer> = #x1;
define constant $end-headers-flag :: <integer> = #x4;
define constant $padded-flag :: <integer> = #x8;
define constant $priority-flag :: <integer> = #x20;

define constant $frame-header-bytes :: <integer> = 9;

// The largest payload that is sent or accepted. This is what every implementation must accept.
define constant $maximum-payload :: <integer> = 16384;

define constant $header-table-size-setting :: <integer> = 1;
define constant $enable-push-setting :: <integer> = 2;
define constant $maximum-streams-setting :: <integer> = 3;
define constant $initial-window-setting :: <integer> = 4;
define constant $maximum-frame-size-setting :: <integer> = 5;
define constant $maximum-header-list-setting :: <integer> = 6;

define constant $maximum-window :: <integer> = ash(1, 31) - 1;

// What a client sends first, before any frame.
define constant $preface :: <byte-string> = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";

define inline function flag-set?
    (flags :: <integer>, flag :: <integer>) => (set? :: <boolean>)
  logand(flags, flag) ~== 0
end function;

// Return the integer in the `nbytes` bytes at `pos`.
define function get-integer
    (data :: <byte-vector>, pos :: <integer>, nbytes :: <integer>) => (n :: <integer>)
  iterate loop (i :: <integer> = 0, n :: <integer> = 0)
    if (i == nbytes)
      n
    else
      let byte :: <integer> = data[pos + i];
      loop(i + 1, ash(n, 8) + byte)
    end
  end
end function;

// Return the stream id at `pos`, without the bit before it.
define function get-stream-id
    (data :: <byte-vector>, pos :: <integer>) => (id :: <integer>)
  logand(get-integer(data, pos, 4), #x7fffffff)
end function;

define function put-uint
    (buffer :: <byte-buffer>, n :: <integer>, nbytes :: <integer>) => ()
  for (i :: <integer> from nbytes - 1 to 0 by -1)
    put-byte(buffer, logand(ash(n, -8 * i), #xff));
  end;
end function;

define function put-frame-header
    (buffer :: <byte-buffer>, nbytes :: <integer>, type :: <integer>, flags :: <integer>,
     id :: <integer>)
 => ()
  put-uint(buffer, nbytes, 3);
  put-byte(buffer, type);
  put-byte(buffer, flags);
  put-uint(buffer, id, 4);
end function;

define function put-setting
    (buffer :: <byte-buffer>, setting :: <integer>, value :: <integer>) => ()
  put-uint(buffer, setting, 2);
  put-uint(buffer, value, 4);
end function;

// Add a frame whose payload is one 32 bit integer: an error code or a window increment.
define function put-integer-frame
    (buffer :: <byte-buffer>, type :: <integer>, id :: <integer>, n :: <integer>) => ()
  put-frame-header(buffer, 4, type, 0, id);
  put-uint(buffer, n, 4);
end function;

// Add DATA frames for a range of bytes, which may be empty if `end?` is true.
define function put-data-frames
    (buffer :: <byte-buffer>, id :: <integer>, data :: <bytes>, bpos :: <integer>,
     epos :: <integer>, end? :: <boolean>)
 => ()
  iterate loop (bpos :: <integer> = bpos)
    let next = min(epos, bpos + $maximum-payload);
    let last? = next == epos;
    put-frame-header(buffer, next - bpos, $data-frame,
                     if (end? & last?) $end-stream-flag else 0 end, id);
    put-bytes(buffer, data, bpos, next);
    if (~last?)
      loop(next);
    end;
  end;
end function;

// Add a header block, in as many frames as it needs.
define function put-header-frames
    (buffer :: <byte-buffer>, id :: <integer>, block-buffer :: <byte-buffer>, end? :: <boolean>)
 => ()
  let data = block-buffer.byte-buffer-bytes;
  let epos = block-buffer.byte-buffer-count;
  iterate loop (bpos :: <integer> = 0)
    let next = min(epos, bpos + $maximum-payload);
    let last? = next == epos;
    let first? = bpos == 0;
    put-frame-header(buffer, next - bpos,
                     if (first?) $headers-frame else $continuation-frame end,
                     logior(if (last?) $end-headers-flag else 0 end,
                            if (first? & end?) $end-stream-flag else 0 end),
                     id);
    put-bytes(buffer, data, bpos, next);
    if (~last?)
      loop(next);
    end;
  end;
end function;


// --------------------------------------------------------------------------------
// Header fields

// These would say how the message is sent, which isn't allowed (section 8.2.2).
define constant $connection-fields :: <simple-object-vector>
  = vector("connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade");

// Whether a field is allowed in a request or response. Pseudo-header fields aren't.
define function valid-http2-field?
    (name :: <byte-string>, value :: <byte-string>) => (valid? :: <boolean>)
  valid-header-name?(name)
    & ~any?(method (char) char >= 'A' & char <= 'Z' end, name)
    & ~member?(name, $connection-fields, test: \=)
    & valid-http2-value?(value)
end function;

define function valid-http2-value? (value :: <byte-string>) => (valid? :: <boolean>)
  local method blank? (char)
          char == ' ' | char == '\t'
        end;
  valid-header-value?(value)
    & (empty?(value) | ~(blank?(value.first) | blank?(value.last)))
end function;
