Module: http-shared-internals
Synopsis: Finding the end of a message body (RFC 9112, sections 6 and 7)


// --------------------------------------------------------------------------------
// Framing

// Return how the body of a request ends, and its length if that's #"length".
define function request-body-framing
    (head :: <request-head>)
 => (framing :: <body-framing>, content-length :: false-or(<integer>))
  values(head.%framing, head.%content-length)
end function;

// Return how the body of a response ends, and its length if that's #"length". This follows
// the order of the rules in RFC 9112, section 6.3.
define function response-body-framing
    (head :: <response-head>, request-method :: <byte-string>)
 => (framing :: <body-framing>, content-length :: false-or(<integer>))
  let status = head.%status;
  if (request-method = "HEAD"
        | status < 200
        | status == $status-no-content
        | status == $status-not-modified
        | (request-method = "CONNECT" & status < 300))
    // Fields that describe a body are ignored.
    values(#"none", #f)
  else
    let (framing, content-length) = field-framing(head);
    values(framing | #"until-close", content-length)
  end
end function;

// Return the framing given by the Transfer-Encoding and Content-Length fields, or #f if there
// is neither. Signals an error for anything that another recipient, such as a proxy, might
// understand differently.
define function field-framing
    (head :: <message-head>)
 => (framing :: false-or(<body-framing>), content-length :: false-or(<integer>))
  let fields = head.%fields;
  let transfer-encoding = find-known-field(fields, $transfer-encoding-id, 0);
  let content-length = find-known-field(fields, $content-length-id, 0);
  if (transfer-encoding)
    if (content-length)
      parse-error($status-bad-request,
                  "message has both Transfer-Encoding and Content-Length");
    end;
    if (head.%minor-version == 0)
      parse-error($status-bad-request, "HTTP/1.0 message has Transfer-Encoding");
    end;
    check-transfer-encoding(fields, transfer-encoding);
    values(#"chunked", #f)
  elseif (content-length)
    let length = parse-content-length(fields, content-length);
    check-body-size(length, head.%limits);
    values(#"length", length)
  else
    values(#f, #f)
  end
end function;

// Call `fn(bpos, epos)` for each element of the comma-separated lists in all the fields with
// the given id. `index` is that of the first.
define function do-field-elements
    (fn :: <function>, fields :: <header-fields>, id :: <integer>, index :: <integer>) => ()
  iterate loop (index :: false-or(<integer>) = index)
    if (index)
      let (bpos, epos) = field-value-bounds(fields, index);
      do-list-elements(fn, fields.%data, bpos, epos);
      loop(find-known-field(fields, id, index + 1));
    end;
  end;
end function;

// "chunked" is the only transfer coding supported, and it must be the last one.
define function check-transfer-encoding
    (fields :: <header-fields>, index :: <integer>) => ()
  let chunked? = #f;
  let other? = #f;
  do-field-elements(method (bpos :: <integer>, epos :: <integer>)
                      if (bpos == epos)
                        #f      // Empty list elements are to be ignored.
                      elseif (chunked?)
                        parse-error($status-bad-request,
                                    "chunked is not the last transfer coding");
                      elseif (bytes-equal-ic?(fields.%data, bpos, epos, "chunked"))
                        chunked? := #t;
                      else
                        other? := #t;
                      end;
                    end,
                    fields, $transfer-encoding-id, index);
  if (~chunked?)
    parse-error($status-bad-request, "chunked is not the last transfer coding");
  elseif (other?)
    parse-error($status-not-implemented, "unsupported transfer coding");
  end;
end function;

// Large enough for any real length, and small enough that arithmetic can't overflow.
define constant $maximum-length-digits :: <integer> = 17;

// The value may be repeated, whether in one field or several, if it's always the same.
define function parse-content-length
    (fields :: <header-fields>, index :: <integer>) => (length :: <integer>)
  let data = fields.%data;
  let length :: false-or(<integer>) = #f;
  do-field-elements(method (bpos :: <integer>, epos :: <integer>)
                      if (bpos == epos | skip-digits(data, bpos, epos) < epos)
                        parse-error($status-bad-request, "invalid Content-Length");
                      end;
                      if (epos - bpos > $maximum-length-digits)
                        parse-error($status-content-too-large,
                                    "Content-Length is too large");
                      end;
                      let n = parse-digits(data, bpos, epos);
                      if (length & length ~== n)
                        parse-error($status-bad-request,
                                    "message has conflicting Content-Length values");
                      end;
                      length := n;
                    end,
                    fields, $content-length-id, index);
  length
end function;

define function skip-digits
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (pos :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    if (pos < epos & char-in-class?(data[pos], $digit-char))
      loop(pos + 1)
    else
      pos
    end
  end
end function;


// --------------------------------------------------------------------------------
// Chunked bodies

define constant <chunked-state>
  = one-of(#"size",             // In the chunk size
           #"size-blanks",      // After whitespace that follows the chunk size
           #"extension",        // After a semicolon, before CR
           #"size-lf",          // Expecting the LF after the chunk size
           #"data",
           #"data-cr",          // Expecting the CR after the data
           #"data-lf",
           #"trailers",
           #"finished");

// Enough for any real size, and small enough that arithmetic can't overflow. Leading zeros
// count, so that there can't be an unlimited number of them.
define constant $maximum-size-digits :: <integer> = 14;

// Decodes one chunked body. Like the head parser, this does no I/O.
define sealed class <chunked-decoder> (<object>)
  constant slot %limits :: <http-limits> = $default-limits,
    init-keyword: limits:;
  slot %state :: <chunked-state> = #"size";
  // The chunk size while it is being parsed, then the number of bytes of data still to come.
  slot %size :: <integer> = 0;
  slot %size-digits :: <integer> = 0;
  slot %total-bytes :: <integer> = 0;
  slot %extension-bytes :: <integer> = 0;
  // As for <message-head>, but for the trailer section.
  slot %scanned :: <integer> = 0;
  constant slot %trailers :: <header-fields> = make(<header-fields>);
end class;

define function chunked-decoder-finished?
    (decoder :: <chunked-decoder>) => (finished? :: <boolean>)
  decoder.%state == #"finished"
end function;

define function chunked-decoder-trailers
    (decoder :: <chunked-decoder>) => (trailers :: <header-fields>)
  decoder.%trailers
end function;

// Decode bytes from `bpos` up to the end of the next piece of body data. Returns the bounds of
// that piece in `data`, and the index at which to continue. If the piece is empty then either
// the body is finished or more input is needed.
//
// Usually `next` is `epos` when more input is needed, but the trailer section isn't consumed
// until it is complete. Any bytes from `next` on must be passed again.
define function decode-chunked
    (decoder :: <chunked-decoder>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => (body-bpos :: <integer>, body-epos :: <integer>, next :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    let state = decoder.%state;
    if (state == #"finished")
      values(pos, pos, pos)
    elseif (state == #"trailers")
      let next = decode-trailers(decoder, data, pos, epos);
      values(next, next, next)
    elseif (pos >= epos)
      values(pos, pos, pos)
    elseif (state == #"data")
      let count = min(decoder.%size, epos - pos);
      decoder.%size := decoder.%size - count;
      if (decoder.%size == 0)
        decoder.%state := #"data-cr";
      end;
      values(pos, pos + count, pos + count)
    else
      decode-framing-byte(decoder, state, data[pos]);
      loop(pos + 1)
    end
  end
end function;

define function decode-framing-byte
    (decoder :: <chunked-decoder>, state :: <chunked-state>, byte :: <byte>) => ()
  select (state)
    #"size" =>
      if (char-in-class?(byte, $hex-char))
        if (decoder.%size-digits == $maximum-size-digits)
          parse-error($status-bad-request,
                      "chunk size has more than %d digits", $maximum-size-digits);
        end;
        decoder.%size := decoder.%size * 16 + hex-digit-value(byte);
        decoder.%size-digits := decoder.%size-digits + 1;
      elseif (decoder.%size-digits == 0)
        parse-error($status-bad-request, "invalid chunk size");
      elseif (byte == $cr)
        decoder.%state := #"size-lf";
      else
        start-extension(decoder, byte);
      end;
    #"size-blanks" =>
      start-extension(decoder, byte);
    #"extension" =>
      // Extensions are ignored. A CR or LF isn't allowed even in a quoted string, so there's
      // no need to parse them.
      if (byte == $cr)
        decoder.%state := #"size-lf";
      elseif (char-in-class?(byte, $field-char))
        count-extension-byte(decoder);
      else
        parse-error($status-bad-request, "invalid character in chunk extension");
      end;
    #"size-lf" =>
      expect-byte(byte, $lf);
      let size = decoder.%size;
      decoder.%size-digits := 0;
      if (size == 0)
        decoder.%state := #"trailers";
      else
        decoder.%total-bytes := decoder.%total-bytes + size;
        check-body-size(decoder.%total-bytes, decoder.%limits);
        decoder.%state := #"data";
      end;
    #"data-cr" =>
      expect-byte(byte, $cr);
      decoder.%state := #"data-lf";
    #"data-lf" =>
      expect-byte(byte, $lf);
      decoder.%state := #"size";
  end select;
end function;

// Handle a byte that follows the chunk size, or whitespace after it. The whitespace is allowed
// only before an extension.
define function start-extension (decoder :: <chunked-decoder>, byte :: <byte>) => ()
  if (byte == as(<integer>, ';'))
    decoder.%state := #"extension";
  elseif (blank?(byte))
    decoder.%state := #"size-blanks";
  else
    parse-error($status-bad-request, "invalid chunk size");
  end;
  count-extension-byte(decoder);
end function;

define function expect-byte (byte :: <byte>, expected :: <byte>) => ()
  if (byte ~== expected)
    parse-error($status-bad-request, "expected CRLF in chunked body");
  end;
end function;

define function count-extension-byte (decoder :: <chunked-decoder>) => ()
  let count = decoder.%extension-bytes + 1;
  let limit = decoder.%limits.%chunk-extension-bytes;
  if (count > limit)
    parse-error($status-bad-request, "chunk extensions are longer than %d bytes", limit);
  end;
  decoder.%extension-bytes := count;
end function;

define function hex-digit-value (byte :: <byte>) => (value :: <integer>)
  if (char-in-class?(byte, $digit-char))
    byte - as(<integer>, '0')
  else
    byte-lowercase(byte) - as(<integer>, 'a') + 10
  end
end function;

// Parse the trailer section at `bpos` if it's all there. Returns the index after its end, or
// `bpos` if more input is needed.
define function decode-trailers
    (decoder :: <chunked-decoder>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => (next :: <integer>)
  let section-epos = find-section-end(data, bpos, bpos + decoder.%scanned, epos);
  let nbytes = (section-epos | epos) - bpos;
  let limit = decoder.%limits.%head-bytes;
  if (nbytes > limit | (~section-epos & nbytes == limit))
    parse-error($status-request-header-fields-too-large,
                "trailer section is larger than %d bytes", limit);
  end;
  if (section-epos)
    clear-fields(decoder.%trailers, data);
    parse-field-lines(decoder.%trailers, data, bpos, decoder.%limits, #f);
    decoder.%state := #"finished";
    section-epos
  else
    decoder.%scanned := nbytes;
    bpos
  end
end function;


// --------------------------------------------------------------------------------
// Reading

// Return the bounds of the next piece of the body of a message that is being received, waiting
// for it if necessary. The range is empty only at the end of the body. It is valid only until
// the next call. The client and server each have a method for their own class of message.
define open generic read-body-bytes
    (message :: <object>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>);
