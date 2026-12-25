Module: http-client-internals
Synopsis: URLs (RFC 3986, and RFC 9110, section 4.2)


define sealed class <url> (<object>)
  constant slot %scheme :: <byte-string>, required-init-keyword: scheme:; // In lowercase
  // In lowercase, and without brackets if it's an IPv6 address.
  constant slot %host :: <byte-string>, required-init-keyword: host:;
  constant slot %port :: <integer>, required-init-keyword: port:;
  // The path and query, which is what is sent to the server. There is always a path.
  constant slot %target :: <byte-string>, required-init-keyword: target:;
end class;

define function default-port (scheme :: <byte-string>) => (port :: <integer>)
  if (scheme = "https") 443 else 80 end
end function;

// Return the host, and the port unless it's the default one, as in a Host field.
define function url-authority (url :: <url>) => (authority :: <byte-string>)
  let host = if (member?(':', url.%host)) concatenate("[", url.%host, "]") else url.%host end;
  if (url.%port == default-port(url.%scheme))
    host
  else
    concatenate(host, ":", integer-to-string(url.%port))
  end
end function;

// Requests to two URLs can use the same connection if their origins are equal.
define function url-origin (url :: <url>) => (origin :: <byte-string>)
  concatenate(url.%scheme, "://", url.url-authority)
end function;

define function url-string (url :: <url>) => (string :: <byte-string>)
  concatenate(url.url-origin, url.%target)
end function;

// Return the index of the first character at or after `start` that's in `chars`, or the size of
// the string if there isn't one.
define function index-of-any
    (string :: <byte-string>, chars :: <byte-string>, start :: <integer>)
 => (index :: <integer>)
  iterate loop (i :: <integer> = start)
    if (i < string.size & ~member?(string[i], chars)) loop(i + 1) else i end
  end
end function;

// Return the index of the colon after the scheme, or #f if there is no scheme.
define function find-scheme-end (string :: <byte-string>) => (index :: false-or(<integer>))
  let colon = index-of-any(string, ":/?#", 0);
  colon > 0
    & colon < string.size
    & string[colon] == ':'
    & alphabetic?(string[0])
    & every?(method (char) alphanumeric?(char) | member?(char, "+-.") end,
             copy-sequence(string, end: colon))
    & colon
end function;

// A fragment is allowed, but isn't kept because it's never sent.
define function parse-url (string :: <string>) => (url :: <url>)
  local method invalid (reason :: <string>)
          client-error("invalid URL %=: %s", string, reason);
        end;
  if (~every?(method (char) char > ' ' & char < '\<7f>' end, string))
    invalid("it has a character that must be percent-encoded");
  end;
  let string = as(<byte-string>, string);
  let colon = find-scheme-end(string) | invalid("it has no scheme");
  let scheme = as-lowercase(copy-sequence(string, end: colon));
  if (scheme ~= "http" & scheme ~= "https")
    invalid("the scheme must be http or https");
  end;
  let bpos = colon + 3;
  if (bpos > string.size | string[colon + 1] ~== '/' | string[colon + 2] ~== '/')
    invalid("the scheme must be followed by \"//\"");
  end;
  let epos = index-of-any(string, "/?#", bpos);
  let authority = copy-sequence(string, start: bpos, end: epos);
  if (member?('@', authority))
    invalid("it has a user name");
  end;
  let ip-literal? = ~empty?(authority) & authority[0] == '[';
  let host-epos = if (ip-literal?)
                    index-of-any(authority, "]", 0) + 1
                  else
                    index-of-any(authority, ":", 0)
                  end;
  if (host-epos > authority.size)
    invalid("the host is invalid");
  end;
  let host = if (ip-literal?)
               copy-sequence(authority, start: 1, end: host-epos - 1)
             else
               copy-sequence(authority, end: host-epos)
             end;
  local method host-char? (char)
          if (ip-literal?)
            hexadecimal-digit?(char) | member?(char, ":.")
          else
            alphanumeric?(char) | member?(char, "-._~")
          end
        end;
  if (empty?(host) | ~every?(host-char?, host) | (ip-literal? & ~member?(':', host)))
    invalid("the host is invalid");
  end;
  let rest = copy-sequence(authority, start: host-epos);
  let port = if (rest = "" | rest = ":")
               default-port(scheme)
             elseif (rest[0] == ':' & rest.size <= 6
                       & every?(decimal-digit?, copy-sequence(rest, start: 1)))
               string-to-integer(rest, start: 1)
             else
               invalid("the port is invalid")
             end;
  if (port == 0 | port > 65535)
    invalid("the port is invalid");
  end;
  let target = copy-sequence(string, start: epos, end: index-of-any(string, "#", epos));
  make(<url>,
       scheme: scheme,
       host: as-lowercase(host),
       port: port,
       target: if (empty?(target) | target[0] ~== '/') concatenate("/", target) else target end)
end function;

// Return the URL that a relative or absolute reference stands for (RFC 3986, section 5.2). This is
// for references that come from a server, and those often have characters that should have been
// encoded.
define function resolve-url
    (base :: <url>, reference :: <byte-string>) => (url :: <url>)
  let reference = percent-encode(reference, safe: "!#$%&'()*+,/:;=?@[]");
  let reference = copy-sequence(reference, end: index-of-any(reference, "#", 0));
  let old = base.%target;
  let old-path-epos = index-of-any(old, "?", 0);
  let string
    = if (find-scheme-end(reference))
        reference
      elseif (starts-with?(reference, "//"))
        concatenate(base.%scheme, ":", reference)
      else
        concatenate(base.url-origin,
                    if (empty?(reference))
                      old
                    elseif (reference[0] == '/')
                      reference
                    elseif (reference[0] == '?')
                      concatenate(copy-sequence(old, end: old-path-epos), reference)
                    else
                      // Replace everything after the last slash of the path.
                      let slash = iterate loop (i :: <integer> = old-path-epos - 1)
                                    if (old[i] == '/') i else loop(i - 1) end
                                  end;
                      concatenate(copy-sequence(old, end: slash + 1), reference)
                    end)
      end;
  let url = parse-url(string);
  make(<url>,
       scheme: url.%scheme,
       host: url.%host,
       port: url.%port,
       target: remove-dot-segments(url.%target))
end function;

// Interpret the "." and ".." segments of the path in a target.
define function remove-dot-segments (target :: <byte-string>) => (target :: <byte-string>)
  let epos = index-of-any(target, "?", 0);
  let segments = split(copy-sequence(target, start: 1, end: epos), '/');
  let result = make(<stretchy-vector>);
  for (segment in segments, i from 1)
    let last? = i == segments.size;
    if (segment = "." | segment = "..")
      if (segment = ".." & ~empty?(result))
        result.size := result.size - 1;
      end;
      if (last?)
        add!(result, "");       // So that it still ends with a slash.
      end;
    else
      add!(result, segment);
    end;
  end;
  concatenate("/", join(result, "/"), copy-sequence(target, start: epos))
end function;
