Module: http-server-internals
Synopsis: Where a response is assembled before it's sent


// A vector of bytes that grows as needed. Each connection reuses one for all its responses.
define sealed class <byte-buffer> (<object>)
  slot %bytes :: <byte-vector> = make(<byte-vector>, size: 1024, fill: 0);
  slot %count :: <integer> = 0;
end class;

define function ensure-space (buffer :: <byte-buffer>, nbytes :: <integer>) => ()
  let old = buffer.%bytes;
  let count = buffer.%count;
  if (old.size - count < nbytes)
    let new = make(<byte-vector>, size: max(old.size * 2, count + nbytes), fill: 0);
    copy-bytes(new, 0, old, 0, count);
    buffer.%bytes := new;
  end;
end function;

define function put-bytes
    (buffer :: <byte-buffer>, bytes :: <bytes>, bpos :: <integer>, epos :: <integer>) => ()
  let nbytes = epos - bpos;
  ensure-space(buffer, nbytes);
  copy-bytes(buffer.%bytes, buffer.%count, bytes, bpos, nbytes);
  buffer.%count := buffer.%count + nbytes;
end function;

define inline function put-string
    (buffer :: <byte-buffer>, string :: <byte-string>) => ()
  put-bytes(buffer, string, 0, string.size)
end function;

// Write a non-negative integer in the given radix, without making a string.
define function put-integer
    (buffer :: <byte-buffer>, n :: <integer>, radix :: <integer>) => ()
  let ndigits
    = iterate loop (rest :: <integer> = floor/(n, radix), count :: <integer> = 1)
        if (rest == 0) count else loop(floor/(rest, radix), count + 1) end
      end;
  ensure-space(buffer, ndigits);
  let bytes = buffer.%bytes;
  let epos :: <integer> = buffer.%count + ndigits;
  iterate loop (rest :: <integer> = n, pos :: <integer> = epos - 1)
    let (quotient :: <integer>, digit :: <integer>) = floor/(rest, radix);
    bytes[pos] := if (digit < 10)
                    as(<integer>, '0') + digit
                  else
                    as(<integer>, 'a') + digit - 10
                  end;
    if (quotient > 0)
      loop(quotient, pos - 1);
    end;
  end;
  buffer.%count := epos;
end function;
