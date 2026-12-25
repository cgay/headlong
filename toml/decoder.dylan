Module: toml-decoder
Synopsis: Reads TOML from standard input and writes JSON in the format that toml-test expects

// See https://github.com/toml-lang/toml-test. This is run by tools/run-toml-test.py.


define generic write-json (value :: <object>, stream :: <stream>) => ();

define method write-json (table :: <string-table>, stream :: <stream>) => ()
  write(stream, "{");
  for (key in key-sequence(table), first? = #t then #f)
    if (~first?)
      write(stream, ",");
    end;
    write-json-string(key, stream);
    write(stream, ":");
    write-json(table[key], stream);
  end;
  write(stream, "}");
end method;

define method write-json (array :: <vector>, stream :: <stream>) => ()
  write(stream, "[");
  for (value in array, first? = #t then #f)
    if (~first?)
      write(stream, ",");
    end;
    write-json(value, stream);
  end;
  write(stream, "]");
end method;

define method write-json (value :: <string>, stream :: <stream>) => ()
  write-tagged("string", value, stream);
end method;

define method write-json (value :: <integer>, stream :: <stream>) => ()
  write-tagged("integer", integer-to-string(value), stream);
end method;

// Write the exact value in hexadecimal, like "0x1.8p1" in C, because float-to-string rounds it.
define method write-json (value :: <double-float>, stream :: <stream>) => ()
  let (low, high) = decode-double-float(value);
  let high = as(<integer>, high);
  let sign = if (logbit?(31, high)) "-" else "" end;
  let biased-exponent = logand(ash(high, -20), #x7FF);
  let fraction = ash(logand(high, #xFFFFF), 32) + as(<integer>, low);
  let text
    = if (biased-exponent == #x7FF)
        if (fraction == 0) concatenate(sign, "inf") else "nan" end
      else
        let normal? = biased-exponent > 0;
        format-to-string("%s0x%sp%d", sign,
                         integer-to-string(if (normal?) fraction + ash(1, 52) else fraction end,
                                           base: 16),
                         max(biased-exponent, 1) - 1075)
      end;
  write-tagged("float", text, stream);
end method;

define method write-json (value :: <boolean>, stream :: <stream>) => ()
  write-tagged("bool", if (value) "true" else "false" end, stream);
end method;

define method write-json (value :: <time>, stream :: <stream>) => ()
  write-tagged("datetime", format-to-string("%s", value), stream);
end method;

define method write-json (value :: <local-date-time>, stream :: <stream>) => ()
  write-tagged("datetime-local", format-to-string("%s", value), stream);
end method;

define method write-json (value :: <local-date>, stream :: <stream>) => ()
  write-tagged("date-local", format-to-string("%s", value), stream);
end method;

define method write-json (value :: <local-time>, stream :: <stream>) => ()
  write-tagged("time-local", format-to-string("%s", value), stream);
end method;

define function write-tagged (type :: <string>, value :: <string>, stream :: <stream>) => ()
  format(stream, "{\"type\":\"%s\",\"value\":", type);
  write-json-string(value, stream);
  write(stream, "}");
end function;

define function write-json-string (string :: <string>, stream :: <stream>) => ()
  write(stream, "\"");
  for (char in string)
    if (char == '"' | char == '\\')
      write-element(stream, '\\');
      write-element(stream, char);
    elseif (char < ' ')
      format(stream, "\\u%s", integer-to-string(as(<integer>, char), base: 16, size: 4));
    else
      write-element(stream, char);
    end;
  end;
  write(stream, "\"");
end function;

define function main () => ()
  block ()
    write-json(parse-toml(*standard-input*), *standard-output*);
    write(*standard-output*, "\n");
  exception (err :: <toml-error>)
    format(*standard-error*, "%s\n", err);
    exit-application(1);
  end;
end function;

main();
