Module: http-shared-internals
Synopsis: Parser for the head of an HTTP/1.x message (RFC 9112)

// The parser does no I/O. It is given a range of bytes and does nothing until that has the
// whole head, up to and including the empty line. Then it parses it all at once and records
// positions, not strings.
//
// It is strict, because lenience in what ends a line or separates a name from its value is
// what makes request smuggling possible. Every line must end with CRLF, and there must be no
// whitespace before the colon in a field line.


define constant <request-target-form>
  = one-of(#"origin", #"absolute", #"authority", #"asterisk");

define constant <body-framing>
  = one-of(#"none", #"length", #"chunked", #"until-close");

// An instance can be reused for any number of messages, one after another.
define sealed abstract class <message-head> (<object>)
  constant slot %limits :: <http-limits> = $default-limits,
    init-keyword: limits:;
  // The number of bytes already searched for the end of an incomplete head, so that they
  // aren't searched again each time more data arrives. It's relative to the start of the
  // message because the caller may move the data.
  slot %scanned :: <integer> = 0;
  constant slot %fields :: <header-fields> = make(<header-fields>);
  slot %minor-version :: <integer> = 1;
end class;

define sealed class <request-head> (<message-head>)
  slot %method :: <byte-string> = "";
  slot %target-bpos :: <integer> = 0;
  slot %target-epos :: <integer> = 0;
  slot %target-form :: <request-target-form> = #"origin";
  slot %framing :: <body-framing> = #"none";
  slot %content-length :: false-or(<integer>) = #f;
end class;

define sealed class <response-head> (<message-head>)
  slot %status :: <integer> = 0;
  slot %reason-bpos :: <integer> = 0;
  slot %reason-epos :: <integer> = 0;
end class;

define function message-head-fields
    (head :: <message-head>) => (fields :: <header-fields>)
  head.%fields
end function;

define function message-head-minor-version
    (head :: <message-head>) => (version :: <integer>)
  head.%minor-version
end function;

define function request-head-method
    (head :: <request-head>) => (method-name :: <byte-string>)
  head.%method
end function;

define function request-head-target
    (head :: <request-head>) => (target :: <byte-string>)
  copy-to-string(head.%fields.%data, head.%target-bpos, head.%target-epos)
end function;

define function request-head-target-form
    (head :: <request-head>) => (form :: <request-target-form>)
  head.%target-form
end function;

define function response-head-status
    (head :: <response-head>) => (status :: <integer>)
  head.%status
end function;

define function response-head-reason
    (head :: <response-head>) => (reason :: <byte-string>)
  copy-to-string(head.%fields.%data, head.%reason-bpos, head.%reason-epos)
end function;


// --------------------------------------------------------------------------------
// Finding the end of a section

// Return the index after the first empty line, or #f if there isn't one yet. `section-bpos`
// is the start of the first line, and bytes before `bpos` have been searched already.
// Signals an error for a line that ends with only LF.
define function find-section-end
    (data :: <byte-vector>, section-bpos :: <integer>, bpos :: <integer>,
     epos :: <integer>)
 => (section-epos :: false-or(<integer>))
  iterate loop (pos :: <integer> = bpos)
    if (pos < epos)
      if (data[pos] ~== $lf)
        loop(pos + 1)
      elseif (pos == section-bpos | data[pos - 1] ~== $cr)
        parse-error($status-bad-request, "line does not end with CRLF");
      elseif (pos - 1 == section-bpos | data[pos - 2] == $lf)
        pos + 1
      else
        loop(pos + 1)
      end
    end
  end
end function;

// Parse the message head that starts at `bpos`. Returns the index after its end, or #f if
// it isn't all there. In that case call this again when there is more data, with `bpos` at
// the start of the same message, though that may have moved.
define generic parse-head
    (head :: <message-head>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (next :: false-or(<integer>));

define sealed method parse-head
    (head :: <message-head>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (next :: false-or(<integer>))
  let scanned = head.%scanned;
  head.%scanned := 0;           // In case of an error.
  let start = find-head-start(head, data, bpos, epos);
  let next = find-section-end(data, start, max(start, bpos + scanned), epos);
  let limit = head.%limits.%head-bytes;
  if (next)
    if (next - bpos > limit)
      head-too-large(head, data, start, bpos + limit);
    end;
    head.%minor-version := 1;
    clear-fields(head.%fields, data);
    let fields-bpos = parse-start-line(head, data, start);
    parse-field-lines(head.%fields, data, fields-bpos, head.%limits,
                      instance?(head, <response-head>));
    finish-head(head);
    next
  elseif (epos - bpos >= limit)
    head-too-large(head, data, start, bpos + limit);
  else
    head.%scanned := epos - bpos;
    #f
  end
end method;

define generic find-head-start
    (head :: <message-head>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (start :: <integer>);

// Some old clients send an extra CRLF after the body of a request, so ignore empty lines
// before the request line (RFC 9112, section 2.2). They count towards the limit.
define method find-head-start
    (head :: <request-head>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (start :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    if (pos + 1 < epos & data[pos] == $cr & data[pos + 1] == $lf)
      loop(pos + 2)
    else
      pos
    end
  end
end method;

define method find-head-start
    (head :: <response-head>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (start :: <integer>)
  bpos
end method;

// `epos` is the limit, so that the error doesn't depend on how much data has arrived.
define function head-too-large
    (head :: <message-head>, data :: <byte-vector>, start :: <integer>, epos :: <integer>)
 => (will-never-return :: <bottom>)
  let in-start-line?
    = iterate loop (pos :: <integer> = start)
        pos >= epos | (data[pos] ~== $lf & loop(pos + 1))
      end;
  if (in-start-line? & instance?(head, <request-head>))
    parse-error($status-uri-too-long, "request target is too long")
  else
    parse-error($status-request-header-fields-too-large,
                "message head is larger than %d bytes", head.%limits.%head-bytes)
  end
end function;


// --------------------------------------------------------------------------------
// Start lines
//
// These functions are called only when the data has a whole section, so it's safe to look at
// the next byte as long as no line end has been passed.

define generic parse-start-line
    (head :: <message-head>, data :: <byte-vector>, bpos :: <integer>)
 => (next :: <integer>);

define method parse-start-line
    (head :: <request-head>, data :: <byte-vector>, bpos :: <integer>)
 => (next :: <integer>)
  let method-epos = skip-class(data, bpos, $token-char);
  if (method-epos == bpos | data[method-epos] ~== $space)
    parse-error($status-bad-request, "invalid method in request line");
  end;
  let target-bpos = method-epos + 1;
  let target-epos = skip-class(data, target-bpos, $target-char);
  if (target-epos == target-bpos | data[target-epos] ~== $space)
    parse-error($status-bad-request, "invalid target in request line");
  end;
  if (target-epos - target-bpos > head.%limits.%target-bytes)
    parse-error($status-uri-too-long,
                "request target is longer than %d bytes", head.%limits.%target-bytes);
  end;
  let version-epos = parse-version(head, data, target-epos + 1);
  let next = skip-line-end(data, version-epos);
  head.%method := intern-method(data, bpos, method-epos);
  head.%target-bpos := target-bpos;
  head.%target-epos := target-epos;
  head.%target-form := parse-target-form(head.%method, data, target-bpos, target-epos);
  next
end method;

define method parse-start-line
    (head :: <response-head>, data :: <byte-vector>, bpos :: <integer>)
 => (next :: <integer>)
  let version-epos = parse-version(head, data, bpos);
  if (data[version-epos] ~== $space)
    parse-error($status-bad-request, "invalid status line");
  end;
  let status-bpos = version-epos + 1;
  let status-epos = skip-class(data, status-bpos, $digit-char);
  if (status-epos - status-bpos ~== 3)
    parse-error($status-bad-request, "invalid status code");
  end;
  let status = parse-digits(data, status-bpos, status-epos);
  if (status < 100)
    parse-error($status-bad-request, "invalid status code");
  end;
  // The space after the status is required even if there's no reason, but many servers omit
  // both, and that can't be mistaken for anything else.
  let reason-bpos
    = if (data[status-epos] == $space) status-epos + 1 else status-epos end;
  let reason-epos
    = if (reason-bpos == status-epos)
        status-epos
      else
        skip-class(data, reason-bpos, $field-char)
      end;
  let next = skip-line-end(data, reason-epos);
  head.%status := status;
  head.%reason-bpos := reason-bpos;
  head.%reason-epos := reason-epos;
  next
end method;

define function skip-line-end
    (data :: <byte-vector>, bpos :: <integer>) => (next :: <integer>)
  if (data[bpos] == $cr & data[bpos + 1] == $lf)
    bpos + 2
  else
    parse-error($status-bad-request, "invalid character in message head")
  end
end function;

// Parse the version at `bpos`, store it in `head`, and return the index after it.
define function parse-version
    (head :: <message-head>, data :: <byte-vector>, bpos :: <integer>)
 => (epos :: <integer>)
  let name :: <byte-string> = "HTTP/";
  // This stops at the first difference, so it can't pass the end of the line.
  let valid?
    = iterate loop (i :: <integer> = 0)
        if (i == name.size)
          char-in-class?(data[bpos + 5], $digit-char)
            & data[bpos + 6] == as(<integer>, '.')
            & char-in-class?(data[bpos + 7], $digit-char)
        else
          data[bpos + i] == char-code(name, i) & loop(i + 1)
        end
      end;
  if (~valid?)
    parse-error($status-bad-request, "invalid HTTP version");
  end;
  if (data[bpos + 5] ~== as(<integer>, '1'))
    parse-error($status-http-version-not-supported, "unsupported HTTP version");
  end;
  // A later minor version is treated as 1.1, the latest there is (RFC 9110, section 2.5).
  head.%minor-version := if (data[bpos + 7] == as(<integer>, '0')) 0 else 1 end;
  bpos + 8
end function;

// Determine the form of the target (RFC 9112, section 3.2) and check that it is allowed with
// the method. This is not a complete check of the URI in an absolute-form target.
define function parse-target-form
    (method-name :: <byte-string>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => (form :: <request-target-form>)
  let first = data[bpos];
  if (method-name = "CONNECT")
    if (~valid-authority?(data, bpos, epos, #t))
      parse-error($status-bad-request,
                  "the target of a CONNECT request must be a host and port");
    end;
    #"authority"
  elseif (first == as(<integer>, '/'))
    #"origin"
  elseif (first == as(<integer>, '*') & epos - bpos == 1)
    if (method-name ~= "OPTIONS")
      parse-error($status-bad-request, "the target \"*\" is only for OPTIONS requests");
    end;
    #"asterisk"
  else
    let scheme-epos
      = iterate loop (pos :: <integer> = bpos)
          let byte = data[pos];
          if (char-in-class?(byte, logior($alpha-char, $digit-char))
                | byte == as(<integer>, '+')
                | byte == as(<integer>, '-')
                | byte == as(<integer>, '.'))
            loop(pos + 1)
          else
            pos
          end
        end;
    if (~char-in-class?(first, $alpha-char) | data[scheme-epos] ~== $colon)
      parse-error($status-bad-request, "invalid target in request line");
    end;
    #"absolute"
  end
end function;

// Whether the bytes are a valid host and optional port: the value of a Host field, or the
// target of a CONNECT request, for which both must be present.
define function valid-authority?
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>, all? :: <boolean>)
 => (valid? :: <boolean>)
  local
    method in-class? (pos :: <integer>, class :: <integer>) => (in-class? :: <boolean>)
      pos < epos & char-in-class?(data[pos], class)
    end,
    // Return the end of an address in brackets, or #f if it's invalid. This checks only the
    // characters, not that it's a valid IPv6 address.
    method skip-ip-literal (pos :: <integer>) => (pos :: false-or(<integer>))
      if (in-class?(pos, $hex-char)
            | (pos < epos & (data[pos] == $colon | data[pos] == as(<integer>, '.'))))
        skip-ip-literal(pos + 1)
      elseif (pos < epos & data[pos] == as(<integer>, ']') & pos > bpos + 1)
        pos + 1
      end
    end,
    method skip-name (pos :: <integer>) => (pos :: false-or(<integer>))
      if (~in-class?(pos, $host-char))
        pos
      elseif (data[pos] ~== as(<integer>, '%'))
        skip-name(pos + 1)
      elseif (in-class?(pos + 1, $hex-char) & in-class?(pos + 2, $hex-char))
        skip-name(pos + 3)
      end
    end,
    method skip-digits (pos :: <integer>) => (pos :: <integer>)
      if (in-class?(pos, $digit-char)) skip-digits(pos + 1) else pos end
    end;
  let host-epos
    = if (bpos < epos & data[bpos] == as(<integer>, '['))
        skip-ip-literal(bpos + 1)
      else
        skip-name(bpos)
      end;
  if (~host-epos)
    #f
  elseif (host-epos == epos)
    ~all?
  else
    data[host-epos] == $colon
      & skip-digits(host-epos + 1) == epos
      & (~all? | (host-epos > bpos & host-epos + 1 < epos))
  end
end function;

// The caller must ensure that these are all digits, and not too many.
define function parse-digits
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (n :: <integer>)
  iterate loop (pos :: <integer> = bpos, n :: <integer> = 0)
    if (pos == epos)
      n
    else
      loop(pos + 1, n * 10 + data[pos] - as(<integer>, '0'))
    end
  end
end function;


// --------------------------------------------------------------------------------
// Field lines

// Parse the field lines that start at `bpos`, up to and including the empty line after them,
// which must be present. Adds the fields to `fields`.
//
// A value may be continued on the next line if that starts with whitespace. This is obsolete,
// and an error unless `unfold?` is true. In that case the line end is overwritten with spaces
// in `data`. RFC 9112, section 5.2, lets a server reject these but requires a client to
// accept them.
define function parse-field-lines
    (fields :: <header-fields>, data :: <byte-vector>, bpos :: <integer>,
     limits :: <http-limits>, unfold? :: <boolean>)
 => (next :: <integer>)
  iterate loop (line-bpos :: <integer> = bpos)
    let byte = data[line-bpos];
    if (byte == $cr)
      skip-line-end(data, line-bpos)
    elseif (blank?(byte))
      if (~unfold? | fields.%count == 0)
        parse-error($status-bad-request, "header line starts with whitespace");
      end;
      loop(parse-continuation-line(fields, data, line-bpos, limits))
    else
      let name-epos = skip-class(data, line-bpos, $token-char);
      if (name-epos == line-bpos | data[name-epos] ~== $colon)
        parse-error($status-bad-request, "invalid header field name");
      end;
      let (value-bpos, value-epos, next) = parse-field-value(data, name-epos + 1);
      check-field-size(line-bpos, value-epos, limits);
      if (fields.%count >= limits.%field-count)
        parse-error($status-request-header-fields-too-large,
                    "message has more than %d header fields", limits.%field-count);
      end;
      add-field(fields, line-bpos, name-epos, value-bpos, value-epos);
      loop(next)
    end
  end
end function;

define function parse-field-value
    (data :: <byte-vector>, bpos :: <integer>)
 => (value-bpos :: <integer>, value-epos :: <integer>, next :: <integer>)
  let line-epos = skip-class(data, bpos, $field-char);
  let next = skip-line-end(data, line-epos);
  let value-bpos = skip-blanks(data, bpos, line-epos);
  values(value-bpos, trim-blanks(data, value-bpos, line-epos), next)
end function;

define function parse-continuation-line
    (fields :: <header-fields>, data :: <byte-vector>, bpos :: <integer>,
     limits :: <http-limits>)
 => (next :: <integer>)
  let (more-bpos, more-epos, next) = parse-field-value(data, bpos);
  if (more-bpos < more-epos)
    let index = fields.%count - 1;
    let (value-bpos, value-epos) = field-value-bounds(fields, index);
    if (value-bpos == value-epos)
      set-field-value-bounds(fields, index, more-bpos, more-epos);
    else
      for (pos :: <integer> from value-epos below more-bpos)
        data[pos] := $space;
      end;
      set-field-value-bounds(fields, index, value-bpos, more-epos);
    end;
    check-field-size(field-name-bounds(fields, index), more-epos, limits);
  end;
  next
end function;

define function check-field-size
    (bpos :: <integer>, epos :: <integer>, limits :: <http-limits>) => ()
  if (epos - bpos > limits.%field-bytes)
    parse-error($status-request-header-fields-too-large,
                "header field is longer than %d bytes", limits.%field-bytes);
  end;
end function;


// --------------------------------------------------------------------------------
// Checks that need the whole head

define generic finish-head (head :: <message-head>) => ();

// Requests are checked here, and not when the body is read, so that nothing can act on a
// request whose end is ambiguous.
define method finish-head (head :: <request-head>) => ()
  check-host(head);
  let (framing, content-length) = field-framing(head);
  head.%framing := framing | #"none";
  head.%content-length := content-length;
end method;

// How a response is framed depends on the request. See response-body-framing.
define method finish-head (head :: <response-head>) => ()
end method;

// RFC 9112, section 3.2.
define function check-host (head :: <request-head>) => ()
  let fields = head.%fields;
  let index = find-known-field(fields, $host-id, 0);
  if (index)
    if (find-known-field(fields, $host-id, index + 1))
      parse-error($status-bad-request, "request has more than one Host field");
    end;
    let (bpos, epos) = field-value-bounds(fields, index);
    if (~valid-authority?(fields.%data, bpos, epos, #f))
      parse-error($status-bad-request, "invalid Host field");
    end;
  elseif (head.%minor-version > 0)
    parse-error($status-bad-request, "request has no Host field");
  end;
end function;
