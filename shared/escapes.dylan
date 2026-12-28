Module: http-shared-internals
Synopsis: Percent-encoding (RFC 3986, section 2)


// Return part of a string with each "%XX" replaced by the byte it stands for, and if `plus?` is
// true each '+' replaced by a space, as in a form. Signals <http-value-error> if there is a '%'
// without two hexadecimal digits after it.
define function percent-decode
    (string :: <byte-string>,
     #key start: bpos :: <integer> = 0, end: epos :: <integer> = string.size,
          plus? :: <boolean>)
 => (decoded :: <byte-string>)
  let escape-count = 0;
  let plus-count = 0;
  for (i :: <integer> from bpos below epos)
    select (string[i])
      '%' =>
        escaped-byte(string, i, epos); // Check that it's valid.
        escape-count := escape-count + 1;
      '+' => plus-count := plus-count + 1;
      otherwise => #f;
    end;
  end;
  if (escape-count == 0 & (~plus? | plus-count == 0))
    copy-sequence(string, start: bpos, end: epos)
  else
    let decoded :: <byte-string>
      = make(<byte-string>, size: epos - bpos - 2 * escape-count, fill: ' ');
    iterate loop (from :: <integer> = bpos, to :: <integer> = 0)
      if (from < epos)
        let char = string[from];
        if (char == '%')
          let byte = escaped-byte(string, from, epos);
          decoded[to] := as(<byte-character>, byte);
          loop(from + 3, to + 1)
        else
          decoded[to] := if (plus? & char == '+') ' ' else char end;
          loop(from + 1, to + 1)
        end
      end
    end;
    decoded
  end
end function;

define function escaped-byte
    (string :: <byte-string>, bpos :: <integer>, epos :: <integer>) => (byte :: <integer>)
  if (bpos + 2 < epos)
    let high = char-code(string, bpos + 1);
    let low = char-code(string, bpos + 2);
    if (char-in-class?(high, $hex-char) & char-in-class?(low, $hex-char))
      hex-digit-value(high) * 16 + hex-digit-value(low)
    else
      value-error("invalid percent escape")
    end
  else
    value-error("incomplete percent escape")
  end
end function;

define constant $upper-hex-digits :: <byte-string> = "0123456789ABCDEF";

// Replace every byte with "%XX", except those that never need it (letters, digits and "-._~")
// and any that are in `safe`. The default is right for one segment of a path, or for a name or
// value in a query.
define function percent-encode
    (string :: <byte-string>, #key safe :: <byte-string> = "") => (encoded :: <byte-string>)
  local method safe? (char :: <byte-character>) => (safe? :: <boolean>)
          let code = as(<integer>, char);
          char-in-class?(code, $alpha-char)
            | char-in-class?(code, $digit-char)
            | member?(char, "-._~")
            | member?(char, safe)
        end;
  if (every?(safe?, string))
    string
  else
    let encoded = make(<stretchy-vector>);
    for (char in string)
      if (safe?(char))
        add!(encoded, char);
      else
        let (high, low) = floor/(as(<integer>, char), 16);
        add!(encoded, '%');
        add!(encoded, $upper-hex-digits[high]);
        add!(encoded, $upper-hex-digits[low]);
      end;
    end;
    as(<byte-string>, encoded)
  end
end function;
