Module: toml-internals
Synopsis: Parsing numbers, dates and times


// Each of these functions parses a whole string, and returns #f if it isn't in the right format.
// They signal <value-range-error> if the format is right but the value isn't. The parser turns
// that into a <toml-error>.
define sealed class <value-range-error> (<simple-error>)
end class;

define function range-error
    (format-string :: <string>, #rest format-arguments) => (will-never-return :: <bottom>)
  error(make(<value-range-error>,
             format-string: format-string, format-arguments: format-arguments))
end function;

define function digit-value
    (char :: <character>, base :: <integer>) => (value :: false-or(<integer>))
  let value = select (char)
                '0', '1', '2', '3', '4', '5', '6', '7', '8', '9' =>
                  as(<integer>, char) - as(<integer>, '0');
                'a', 'b', 'c', 'd', 'e', 'f' =>
                  as(<integer>, char) - as(<integer>, 'a') + 10;
                'A', 'B', 'C', 'D', 'E', 'F' =>
                  as(<integer>, char) - as(<integer>, 'A') + 10;
                otherwise => base;
              end;
  value < base & value
end function;

// Return the index after the digits that start at `bpos`, which may have an underscore between any
// two, or #f if there isn't a digit first or an underscore isn't followed by one.
define function skip-digits
    (string :: <byte-string>, bpos :: <integer>, base :: <integer>)
 => (epos :: false-or(<integer>))
  local method digit? (i :: <integer>)
          i < string.size & digit-value(string[i], base)
        end;
  iterate loop (i :: <integer> = bpos)
    if (digit?(i))
      if (i + 1 < string.size & string[i + 1] == '_')
        digit?(i + 2) & loop(i + 2)
      else
        loop(i + 1)
      end
    else
      i > bpos & i
    end
  end
end function;

// Skip a sign, if there is one, and an integer without extra leading zeros.
define function skip-decimal-integer
    (string :: <byte-string>) => (epos :: false-or(<integer>))
  let bpos = if (sign-at?(string, 0)) 1 else 0 end;
  let epos = skip-digits(string, bpos, 10);
  epos & (string[bpos] ~== '0' | epos == bpos + 1) & epos
end function;

define function sign-at? (string :: <byte-string>, pos :: <integer>) => (sign? :: <boolean>)
  pos < string.size & (string[pos] == '-' | string[pos] == '+')
end function;

define function parse-toml-integer
    (string :: <byte-string>) => (n :: false-or(<integer>))
  let base = if (string.size > 2 & string[0] == '0')
               select (string[1])
                 'x' => 16;
                 'o' => 8;
                 'b' => 2;
                 otherwise => #f;
               end
             end;
  if (base)
    skip-digits(string, 2, base) == string.size
      & digits-to-integer(string, 2, base, #f)
  else
    skip-decimal-integer(string) == string.size
      & digits-to-integer(string, if (sign-at?(string, 0)) 1 else 0 end, 10, string[0] == '-')
  end
end function;

// TOML says that 64-bit integers should be accepted if possible, and that one that can't be
// represented must be an error. An <integer> has only 62 bits.
define function digits-to-integer
    (string :: <byte-string>, bpos :: <integer>, base :: <integer>, negative? :: <boolean>)
 => (n :: <integer>)
  // Accumulate a negative number, because $minimum-integer has no positive equivalent.
  let n :: <integer> = 0;
  let (limit, largest-digit) = truncate/($minimum-integer, base);
  for (i :: <integer> from bpos below string.size)
    let char = string[i];
    if (char ~== '_')
      let digit = digit-value(char, base);
      if (n < limit | (n == limit & digit > -largest-digit))
        range-error("integer is out of range");
      end;
      n := n * base - digit;
    end;
  end;
  if (negative?)
    n
  elseif (n == $minimum-integer)
    range-error("integer is out of range")
  else
    -n
  end
end function;

define function parse-toml-float
    (string :: <byte-string>) => (float :: false-or(<double-float>))
  let negative? = char-at?(string, 0, '-');
  let unsigned = if (sign-at?(string, 0)) copy-sequence(string, start: 1) else string end;
  if (unsigned = "inf")
    if (negative?) $negative-infinity else $infinity end
  elseif (unsigned = "nan")
    $nan
  else
    parse-decimal-float(string, negative?)
  end
end function;

define function parse-decimal-float
    (string :: <byte-string>, negative? :: <boolean>) => (float :: false-or(<double-float>))
  let integer-end = skip-decimal-integer(string);
  if (integer-end & integer-end < string.size)
    let fraction? = string[integer-end] == '.';
    let fraction-end = if (fraction?)
                         skip-digits(string, integer-end + 1, 10)
                       else
                         integer-end
                       end;
    if (~fraction-end)
      #f
    elseif (fraction-end == string.size)
      make-float(string, negative?, integer-end, fraction-end, 0)
    elseif (as-lowercase(string[fraction-end]) == 'e')
      let bpos = fraction-end + 1;
      let digits-start = if (sign-at?(string, bpos)) bpos + 1 else bpos end;
      skip-digits(string, digits-start, 10) == string.size
        & make-float(string, negative?, integer-end, fraction-end,
                     parse-exponent(string, digits-start, char-at?(string, bpos, '-')))
    end
  end
end function;

// Enough for any result to be either 0 or out of range, unless there are very many digits.
define constant $maximum-decimal-exponent :: <integer> = 1000000;

define function parse-exponent
    (string :: <byte-string>, bpos :: <integer>, negative? :: <boolean>)
 => (exponent :: <integer>)
  let n :: <integer> = 0;
  for (i :: <integer> from bpos below string.size)
    let digit = digit-value(string[i], 10); // It may be an underscore.
    if (digit)
      n := min(n * 10 + digit, $maximum-decimal-exponent);
    end;
  end;
  if (negative?) -n else n end
end function;

define function make-float
    (string :: <byte-string>, negative? :: <boolean>, integer-end :: <integer>,
     fraction-end :: <integer>, exponent :: <integer>)
 => (float :: <double-float>)
  let fraction-digit-count :: <integer> = 0;
  for (i :: <integer> from integer-end below fraction-end)
    if (digit-value(string[i], 10))
      fraction-digit-count := fraction-digit-count + 1;
    end;
  end;
  decimal-to-float(negative?, copy-sequence(string, end: fraction-end),
                   exponent - fraction-digit-count)
    | range-error("floating point number is out of range")
end function;

// Dates and times. TOML's are a subset of those in RFC 3339, except that the seconds may be left
// out.

define function parse-toml-time
    (string :: <byte-string>)
 => (time :: type-union(<local>, <time>, singleton(#f)))
  let (date, date-end) = parse-date(string);
  if (~date)
    let (time, time-end) = parse-local-time(string, 0);
    time & time-end == string.size & time
  elseif (date-end == string.size)
    date
  elseif (member?(string[date-end], "Tt "))
    let (time, time-end) = parse-local-time(string, date-end + 1);
    if (~time)
      #f
    elseif (time-end == string.size)
      make(<local-date-time>, date: date, time: time)
    else
      let offset = parse-offset(string, time-end);
      offset
        & compose-time(date.%year, as(<month>, date.%month), date.%day,
                       time.%hour, time.%minute, time.%second, time.%microsecond,
                       zone: make(<fixed-zone>, offset-seconds: offset * 60))
    end
  end
end function;

// Parse a number with a fixed number of digits.
define function parse-digits
    (string :: <byte-string>, bpos :: <integer>, count :: <integer>)
 => (n :: false-or(<integer>))
  bpos + count <= string.size
    & iterate loop (i :: <integer> = bpos, n :: <integer> = 0)
        if (i == bpos + count)
          n
        else
          let digit = digit-value(string[i], 10);
          digit & loop(i + 1, n * 10 + digit)
        end
      end
end function;

define function char-at?
    (string :: <byte-string>, pos :: <integer>, char :: <character>) => (match? :: <boolean>)
  pos < string.size & string[pos] == char
end function;

define function parse-date
    (string :: <byte-string>) => (date :: false-or(<local-date>), epos :: false-or(<integer>))
  let year = parse-digits(string, 0, 4);
  let month = year & char-at?(string, 4, '-') & parse-digits(string, 5, 2);
  let day = month & char-at?(string, 7, '-') & parse-digits(string, 8, 2);
  if (day)
    if (month < 1 | month > 12)
      range-error("month is out of range");
    end;
    if (day < 1 | day > days-in-month(year, month))
      range-error("day of the month is out of range");
    end;
    values(make(<local-date>, year: year, month: month, day: day), 10)
  else
    values(#f, #f)
  end
end function;

define function days-in-month (year :: <integer>, month :: <integer>) => (days :: <integer>)
  select (month)
    4, 6, 9, 11 => 30;
    2 =>
      if (modulo(year, 4) == 0 & (modulo(year, 100) ~== 0 | modulo(year, 400) == 0))
        29
      else
        28
      end;
    otherwise => 31;
  end
end function;

define function parse-local-time
    (string :: <byte-string>, bpos :: <integer>)
 => (time :: false-or(<local-time>), epos :: false-or(<integer>))
  let hour = parse-digits(string, bpos, 2);
  let minute = hour & char-at?(string, bpos + 2, ':') & parse-digits(string, bpos + 3, 2);
  let second? = char-at?(string, bpos + 5, ':');
  let second = if (second?) parse-digits(string, bpos + 6, 2) else 0 end;
  if (minute & second)
    if (hour > 23)
      range-error("hour is out of range");
    end;
    if (minute > 59)
      range-error("minute is out of range");
    end;
    if (second > 60)            // It's 60 for a leap second.
      range-error("second is out of range");
    end;
    let (microsecond, epos)
      = if (~second?)
          values(0, bpos + 5)
        elseif (char-at?(string, bpos + 8, '.'))
          parse-fraction(string, bpos + 9)
        else
          values(0, bpos + 8)
        end;
    if (microsecond)
      values(make(<local-time>,
                  hour: hour, minute: minute, second: second, microsecond: microsecond),
             epos)
    else
      values(#f, #f)
    end
  else
    values(#f, #f)
  end
end function;

// Return the number of microseconds, ignoring any more digits, as TOML requires.
define function parse-fraction
    (string :: <byte-string>, bpos :: <integer>)
 => (microseconds :: false-or(<integer>), epos :: <integer>)
  iterate loop (i :: <integer> = bpos, n :: <integer> = 0, unit :: <integer> = 100000)
    let digit = i < string.size & digit-value(string[i], 10);
    if (digit)
      loop(i + 1, n + digit * unit, floor/(unit, 10))
    else
      values(i > bpos & n, i)
    end
  end
end function;

// Parse "Z", or something like "-05:00", as a number of minutes.
define function parse-offset
    (string :: <byte-string>, bpos :: <integer>) => (minutes :: false-or(<integer>))
  if (bpos == string.size - 1)
    as-uppercase(string[bpos]) == 'Z' & 0
  elseif (bpos == string.size - 6 & sign-at?(string, bpos) & string[bpos + 3] == ':')
    let hours = parse-digits(string, bpos + 1, 2);
    let minutes = parse-digits(string, bpos + 4, 2);
    if (hours & minutes)
      if (hours > 23 | minutes > 59)
        range-error("time zone offset is out of range");
      end;
      let offset = hours * 60 + minutes;
      if (string[bpos] == '-') -offset else offset end
    end
  end
end function;
