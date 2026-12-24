Module: http-shared-test-suite
Synopsis: Functions shared by the tests


define function to-bytes (string :: <string>) => (bytes :: <byte-vector>)
  bytes-at(string, 0)
end function;

// Return a new vector with the string's bytes starting at index `offset`. The rest is filled
// with a byte that isn't valid anywhere, in case something looks outside the range.
define function bytes-at
    (string :: <string>, offset :: <integer>) => (bytes :: <byte-vector>)
  let bytes = make(<byte-vector>, size: string.size + offset + 1, fill: 0);
  copy-bytes(bytes, offset, as(<byte-string>, string), 0, string.size);
  bytes
end function;

define function lines (#rest lines) => (string :: <string>)
  join(map(method (line) concatenate(line, "\r\n") end, lines), "")
end function;

// Call `fn` and return the status of the <http-parse-error> it signals, or #f if it returns.
define function parse-error-status (fn :: <function>) => (status :: false-or(<integer>))
  block ()
    fn();
    #f
  exception (err :: <http-parse-error>)
    err.http-parse-error-status
  end
end function;
