Module: http-shared-internals
Synopsis: The syntax of particular header fields


// --------------------------------------------------------------------------------
// Lists and parameters

// Call `fn(bpos, epos)` for each piece of `string` between separators, without the blanks around
// it. A separator in a quoted string doesn't count.
define function do-pieces
    (fn :: <function>, string :: <byte-string>, separator :: <byte-character>) => ()
  local
    method blank-at? (i :: <integer>)
      string[i] == ' ' | string[i] == '\t'
    end,
    method skip-left (bpos :: <integer>, epos :: <integer>)
      if (bpos < epos & blank-at?(bpos)) skip-left(bpos + 1, epos) else bpos end
    end,
    method skip-right (bpos :: <integer>, epos :: <integer>)
      if (bpos < epos & blank-at?(epos - 1)) skip-right(bpos, epos - 1) else epos end
    end;
  iterate loop (start :: <integer> = 0, pos :: <integer> = 0, quoted? :: <boolean> = #f)
    if (pos >= string.size | (string[pos] == separator & ~quoted?))
      let epos = min(pos, string.size);
      let bpos = skip-left(start, epos);
      fn(bpos, skip-right(bpos, epos));
      if (pos < string.size)
        loop(pos + 1, pos + 1, #f);
      end;
    elseif (string[pos] == '"')
      loop(start, pos + 1, ~quoted?)
    elseif (quoted? & string[pos] == '\\')
      loop(start, pos + 2, #t)
    else
      loop(start, pos + 1, quoted?)
    end
  end;
end function;

// Return the elements of a comma-separated list, except empty ones, which RFC 9110, section
// 5.6.1, says to ignore.
define function list-elements (string :: <byte-string>) => (elements :: <sequence>)
  let elements = make(<stretchy-vector>);
  do-pieces(method (bpos :: <integer>, epos :: <integer>)
              if (bpos < epos)
                add!(elements, copy-sequence(string, start: bpos, end: epos));
              end;
            end,
            string, ',');
  elements
end function;

define function find-char
    (string :: <byte-string>, char :: <byte-character>, bpos :: <integer>, epos :: <integer>)
 => (index :: false-or(<integer>))
  iterate loop (i :: <integer> = bpos)
    if (i < epos)
      if (string[i] == char) i else loop(i + 1) end
    end
  end
end function;

// If the range is a quoted string return its contents, and otherwise return it unchanged.
// Browsers send file names containing backslashes without escaping them, so a backslash is
// removed only if it's before a quote or another backslash.
define function unquote
    (string :: <byte-string>, bpos :: <integer>, epos :: <integer>)
 => (contents :: <byte-string>)
  if (epos - bpos >= 2 & string[bpos] == '"' & string[epos - 1] == '"')
    let chars = make(<stretchy-vector>);
    iterate loop (i :: <integer> = bpos + 1)
      if (i < epos - 1)
        let next = if (i + 1 < epos - 1) string[i + 1] end;
        if (string[i] == '\\' & (next == '"' | next == '\\'))
          add!(chars, next);
          loop(i + 2)
        else
          add!(chars, string[i]);
          loop(i + 1)
        end
      end
    end;
    as(<byte-string>, chars)
  else
    copy-sequence(string, start: bpos, end: epos)
  end
end function;

// Parse a value followed by parameters, such as "text/html; charset=utf-8" (RFC 9110, section
// 5.6.6). The value and the names of parameters are converted to lowercase. Anything that isn't
// a parameter is ignored.
define function parse-parameterized-value
    (string :: <byte-string>) => (value :: <byte-string>, parameters :: <parameters>)
  let value = #f;
  let parameters = make(<parameters>);
  do-pieces(method (bpos :: <integer>, epos :: <integer>)
              if (~value)
                value := as-lowercase(copy-sequence(string, start: bpos, end: epos));
              else
                let equals = find-char(string, '=', bpos, epos);
                if (equals)
                  add-parameter(parameters,
                                as-lowercase(copy-sequence(string, start: bpos, end: equals)),
                                unquote(string, equals + 1, epos));
                end;
              end;
            end,
            string, ';');
  values(value, parameters)
end function;


// --------------------------------------------------------------------------------
// Dates (RFC 9110, section 5.6.7)

define constant $http-date-format :: <time-format>
  = make(<time-format>, string: "{day}, {dd} {mon} {yyyy} {HH}:{MM}:{SS} GMT");

define function http-date (time :: <time>) => (date :: <byte-string>)
  as(<byte-string>,
     with-output-to-string (stream)
       format-time(stream, $http-date-format, time);
     end)
end function;

define constant $month-names :: <simple-object-vector>
  = vector("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec");

// Parse a date in the current format or either of the obsolete ones. Returns #f if it isn't
// valid, because the fields that have dates must then be ignored.
//
//   Sun, 06 Nov 1994 08:49:37 GMT
//   Sunday, 06-Nov-94 08:49:37 GMT
//   Sun Nov  6 08:49:37 1994
define function parse-http-date (string :: <byte-string>) => (time :: false-or(<time>))
  let count = string.size;
  block (return)
    local
      method check (ok?)
        if (~ok?)
          return(#f);
        end;
      end,
      method expect (index :: <integer>, expected :: <byte-string>)
        check(index + expected.size <= count);
        for (char in expected, i from index)
          check(string[i] == char);
        end;
      end,
      method number (bpos :: <integer>, digit-count :: <integer>) => (n :: <integer>)
        check(bpos + digit-count <= count);
        let n = 0;
        for (i from bpos below bpos + digit-count)
          check(decimal-digit?(string[i]));
          n := n * 10 + as(<integer>, string[i]) - as(<integer>, '0');
        end;
        n
      end,
      method month (bpos :: <integer>) => (month :: <integer>)
        check(bpos + 3 <= count);
        let name = copy-sequence(string, start: bpos, end: bpos + 3);
        let index = position($month-names, name, test: \=);
        check(index);
        index + 1
      end,
      method compose (year, month, day, time-bpos) => (time :: <time>)
        let hour = number(time-bpos, 2);
        expect(time-bpos + 2, ":");
        let minute = number(time-bpos + 3, 2);
        expect(time-bpos + 5, ":");
        let second = number(time-bpos + 6, 2);
        // 60 is for a leap second.
        check(day >= 1 & hour < 24 & minute < 60 & second <= 60);
        let time = compose-time(year, as(<month>, month), day, hour, minute, min(second, 59), 0);
        let (_, _, actual-day) = time-components(time);
        check(day == actual-day); // Otherwise it's past the end of the month.
        time
      end;
    let comma = find-char(string, ',', 0, count);
    if (~comma)
      check(count == 24);
      expect(3, " ");
      expect(7, " ");
      expect(10, " ");
      expect(19, " ");
      let day = if (string[8] == ' ') number(9, 1) else number(8, 2) end;
      compose(number(20, 4), month(4), day, 11)
    elseif (comma == 3)
      check(count == 29);
      expect(4, " ");
      expect(7, " ");
      expect(11, " ");
      expect(16, " ");
      expect(25, " GMT");
      compose(number(12, 4), month(8), number(5, 2), 17)
    else
      check(count == comma + 24);
      expect(comma + 1, " ");
      expect(comma + 4, "-");
      expect(comma + 8, "-");
      expect(comma + 11, " ");
      expect(comma + 20, " GMT");
      let this-year = time-components(time-now());
      compose(full-year(number(comma + 9, 2), this-year),
              month(comma + 5), number(comma + 2, 2), comma + 12)
    end
  end block
end function;

// A two-digit year that appears to be more than 50 years in the future is in the past.
define function full-year
    (year :: <integer>, this-year :: <integer>) => (year :: <integer>)
  let year = this-year - modulo(this-year, 100) + year;
  if (year > this-year + 50) year - 100 else year end
end function;


// --------------------------------------------------------------------------------
// Entity tags and ranges

define function weak-etag? (etag :: <byte-string>) => (weak? :: <boolean>)
  starts-with?(etag, "W/")
end function;

// Whether the value of an If-Match, If-None-Match or If-Range field matches the current entity
// tag. In a weak comparison it doesn't matter whether either tag is weak, and in a strong one
// neither can be (RFC 9110, section 8.8.3.2).
define function etag-matches?
    (field-value :: <byte-string>, etag :: <byte-string>, #key weak? :: <boolean>)
 => (matches? :: <boolean>)
  local method opaque-tag (etag)
          if (weak-etag?(etag)) copy-sequence(etag, start: 2) else etag end
        end;
  if (field-value = "*")
    #t
  elseif (weak?)
    any?(method (tag) opaque-tag(tag) = opaque-tag(etag) end, list-elements(field-value))
  else
    ~weak-etag?(etag) & any?(curry(\=, etag), list-elements(field-value))
  end
end function;

define constant <range-kind> = one-of(#"whole", #"part", #"unsatisfiable");

// Interpret the value of a Range field for a representation of `total` bytes. If the result is
// #"part" then `bpos` and `epos` are its bounds. If it's #"whole" the field is to be ignored,
// because it's invalid, uses some other unit, or asks for more than one range, which a server
// may choose not to support (RFC 9110, section 14.2).
define function parse-byte-range
    (field-value :: <byte-string>, total :: <integer>)
 => (kind :: <range-kind>, bpos :: <integer>, epos :: <integer>)
  let count = field-value.size;
  let equals = find-char(field-value, '=', 0, count);
  let dash = equals & find-char(field-value, '-', equals, count);
  // Returns #f if there are no digits, and signals no error if there are too many.
  local
    method number (bpos :: <integer>, epos :: <integer>) => (n :: false-or(<integer>))
      if (bpos < epos)
        let n = 0;
        for (i from bpos below epos)
          n := min(n * 10 + as(<integer>, field-value[i]) - as(<integer>, '0'),
                   $maximum-position);
        end;
        n
      end
    end,
    method digits? (bpos :: <integer>, epos :: <integer>) => (digits? :: <boolean>)
      bpos == epos | (decimal-digit?(field-value[bpos]) & digits?(bpos + 1, epos))
    end;
  if (~dash
        | ~string-equal-ic?(copy-sequence(field-value, end: equals), "bytes")
        | ~digits?(equals + 1, dash)
        | ~digits?(dash + 1, count))
    values(#"whole", 0, total)
  else
    let first = number(equals + 1, dash);
    let last = number(dash + 1, count);
    if (first)
      if (last & last < first)
        values(#"whole", 0, total)
      elseif (first >= total)
        values(#"unsatisfiable", 0, 0)
      else
        values(#"part", first, if (last) min(last + 1, total) else total end)
      end
    elseif (~last | total == 0)
      values(#"whole", 0, total)
    elseif (last == 0)
      values(#"unsatisfiable", 0, 0)
    else
      values(#"part", max(0, total - last), total)
    end
  end
end function;

// Larger than any real size, but small enough that arithmetic can't overflow.
define constant $maximum-position :: <integer> = ash(1, 56);


// --------------------------------------------------------------------------------
// Content negotiation (RFC 9110, section 12)

// Parse a weight, such as "0.5", as a number of thousandths. Returns #f if it isn't valid.
define function parse-quality (string :: <byte-string>) => (quality :: false-or(<integer>))
  let count = string.size;
  if (count >= 1 & count <= 5
        & (string[0] == '0' | string[0] == '1')
        & (count == 1 | string[1] == '.')
        & every?(decimal-digit?, copy-sequence(string, start: min(2, count))))
    let quality = 0;
    for (i from 0 below 5)
      if (i ~== 1)
        let digit = if (i < count) as(<integer>, string[i]) - as(<integer>, '0') else 0 end;
        quality := quality * 10 + digit;
      end;
    end;
    quality <= 1000 & quality
  end
end function;

// Call `fn(value, quality)` for each element of an Accept, Accept-Encoding or similar field.
// Elements with an invalid weight are ignored.
define function do-quality-list (fn :: <function>, field-value :: <byte-string>) => ()
  for (element in list-elements(field-value))
    let (value, parameters) = parse-parameterized-value(element);
    let weight = parameter-value(parameters, "q");
    let quality = if (weight) parse-quality(weight) else 1000 end;
    if (quality)
      fn(value, quality);
    end;
  end;
end function;

// Return how much a client wants a media type, from 0 (not at all) to 1000, given the value of
// its Accept field. The most specific range that includes the type is the one that counts.
// Parameters other than the weight are ignored.
define function media-type-quality
    (accept :: <byte-string>, media-type :: <byte-string>) => (quality :: <integer>)
  let media-type = parse-parameterized-value(media-type);
  let slash = find-char(media-type, '/', 0, media-type.size) | media-type.size;
  let type-range = concatenate(copy-sequence(media-type, end: slash), "/*");
  let best-quality = 0;
  let best-precedence = 0;
  do-quality-list(method (range, quality)
                    let precedence = case
                                       range = media-type => 3;
                                       range = type-range => 2;
                                       range = "*/*"      => 1;
                                       otherwise          => 0;
                                     end;
                    if (precedence > best-precedence)
                      best-precedence := precedence;
                      best-quality := quality;
                    end;
                  end,
                  accept);
  best-quality
end function;

// Return the member of `available` that a client wants most, or the first of them if there's
// more than one. Returns #f if it wants none of them. If there is no Accept field, any will do.
define function best-media-type
    (accept :: false-or(<byte-string>), available :: <sequence>)
 => (media-type :: false-or(<byte-string>))
  if (~accept)
    ~empty?(available) & available[0]
  else
    let best = #f;
    let best-quality = 0;
    for (media-type in available)
      let quality = media-type-quality(accept, media-type);
      if (quality > best-quality)
        best := media-type;
        best-quality := quality;
      end;
    end;
    best
  end
end function;
