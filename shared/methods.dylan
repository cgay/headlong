Module: http-shared-internals
Synopsis: Request methods


define constant $standard-methods :: <simple-object-vector>
  = vector("GET", "HEAD", "POST", "PUT", "DELETE", "OPTIONS", "PATCH", "CONNECT", "TRACE",
           "QUERY");

// Return a method name as a string. Methods are case-sensitive. Doesn't allocate if the
// method is a standard one.
define function intern-method
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (name :: <byte-string>)
  let count :: <integer> = $standard-methods.size;
  iterate loop (i :: <integer> = 0)
    if (i == count)
      copy-to-string(data, bpos, epos)
    else
      let name :: <byte-string> = $standard-methods[i];
      if (bytes-equal?(data, bpos, epos, name))
        name
      else
        loop(i + 1)
      end
    end
  end
end function;
