Module: http-shared-internals
Synopsis: Cookies (RFC 6265, and draft-ietf-httpbis-rfc6265bis where it differs)


// Parse the value of a Cookie field, adding to `parameters`. Values are returned as they were
// sent, including any quotes. Anything that doesn't have a name is ignored.
define function parse-cookies
    (field-value :: <byte-string>, #key parameters :: <parameters> = make(<parameters>))
 => (parameters :: <parameters>)
  // Quotes have no special meaning here, so do-pieces wouldn't be right.
  for (piece in split(field-value, ';'))
    let piece = strip(piece);
    let equals = find-char(piece, '=', 0, piece.size);
    if (equals & equals > 0)
      add-parameter(parameters,
                    copy-sequence(piece, end: equals),
                    copy-sequence(piece, start: equals + 1));
    end;
  end;
  parameters
end function;

define constant <same-site> = one-of(#"strict", #"lax", #"none", #f);

// Return the value for a Set-Cookie field. The arguments are checked, because a cookie often has
// something that came from a client.
define function format-cookie
    (name :: <byte-string>, value :: <byte-string>,
     #key path :: false-or(<byte-string>),
          domain :: false-or(<byte-string>),
          max-age :: false-or(<integer>),
          expires :: false-or(<time>),
          secure? :: <boolean>,
          http-only? :: <boolean> = #t,
          same-site :: <same-site> = #"lax")
 => (field-value :: <byte-string>)
  local
    method invalid (format-string, #rest arguments)
      error(make(<http-error>, format-string: format-string, format-arguments: arguments))
    end,
    method cookie-char? (char)
      char > ' ' & char < '\<7f>' & ~member?(char, "\",;\\")
    end,
    method attribute-char? (char)
      char >= ' ' & char ~== ';' & char ~== '\<7f>'
    end;
  if (empty?(name) | ~every?(token-character?, name))
    invalid("invalid cookie name: %=", name);
  end;
  if (~every?(cookie-char?, value))
    invalid("the value of the cookie %s has a character that isn't allowed: %=", name, value);
  end;
  for (attribute in list(path, domain))
    if (attribute & ~every?(attribute-char?, attribute))
      invalid("invalid path or domain for the cookie %s: %=", name, attribute);
    end;
  end;
  if (same-site == #"none" & ~secure?)
    invalid("the cookie %s must be secure if same-site is none", name);
  end;
  let parts = make(<stretchy-vector>);
  local method add (#rest strings)
          do(curry(add!, parts), strings);
        end;
  add(name, "=", value);
  path & add("; Path=", path);
  domain & add("; Domain=", domain);
  max-age & add("; Max-Age=", integer-to-string(max-age));
  expires & add("; Expires=", http-date(expires));
  secure? & add("; Secure");
  http-only? & add("; HttpOnly");
  select (same-site)
    #"strict" => add("; SameSite=Strict");
    #"lax"    => add("; SameSite=Lax");
    #"none"   => add("; SameSite=None");
    #f        => #f;
  end;
  apply(concatenate, "", parts)
end function;
