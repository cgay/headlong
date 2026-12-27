Module: http-shared-internals
Synopsis: Limits on the size of received messages


define constant <limit?> = false-or(limited(<integer>, min: 0));

// Limits on what will be accepted from the peer. An instance is immutable and may be shared
// by any number of connections.
define sealed class <http-limits> (<object>)
  // The start line and header fields, including line ends. Also applies, separately, to the
  // trailer section. The default is the largest size to which a <socket-buffer> will grow.
  constant slot %head-bytes :: <integer> = 65536,
    init-keyword: head-bytes:;
  // RFC 9112, section 3, recommends supporting at least 8000.
  constant slot %target-bytes :: <integer> = 8192,
    init-keyword: target-bytes:;
  // One field line, excluding the line end.
  constant slot %field-bytes :: <integer> = 16384,
    init-keyword: field-bytes:;
  constant slot %field-count :: <integer> = 100,
    init-keyword: field-count:;
  // The total for one body, not for each chunk. Otherwise a peer could send a large
  // extension with each byte of data without ever reaching the limit on the body.
  constant slot %chunk-extension-bytes :: <integer> = 16384,
    init-keyword: chunk-extension-bytes:;
  // The body, excluding any chunk framing. #f means no limit.
  constant slot %body-bytes :: <limit?> = #f,
    init-keyword: body-bytes:;
end class;

define function http-limits-body-bytes
    (limits :: <http-limits>) => (nbytes :: <limit?>)
  limits.%body-bytes
end function;

define function http-limits-head-bytes
    (limits :: <http-limits>) => (nbytes :: <integer>)
  limits.%head-bytes
end function;

define constant $default-limits :: <http-limits> = make(<http-limits>);

define function check-body-size
    (nbytes :: <integer>, limits :: <http-limits>) => ()
  let limit = limits.%body-bytes;
  if (limit & nbytes > limit)
    parse-error($status-content-too-large, "message body is larger than %d bytes", limit);
  end;
end function;
