Module: http-shared-internals
Synopsis: Where a message is assembled before it's sent


// A vector of bytes that grows as needed. Each connection reuses one for all its messages.
define sealed class <byte-buffer> (<object>)
  slot %bytes :: <byte-vector>;
  slot %count :: <integer> = 0;
end class;

// `size` is how much there is space for at first.
define method initialize (buffer :: <byte-buffer>, #key size :: <integer> = 1024) => ()
  next-method();
  buffer.%bytes := make(<byte-vector>, size: size, fill: 0);
end method;

define inline function byte-buffer-bytes
    (buffer :: <byte-buffer>) => (bytes :: <byte-vector>)
  buffer.%bytes
end function;

define inline function byte-buffer-count
    (buffer :: <byte-buffer>) => (count :: <integer>)
  buffer.%count
end function;

define inline function byte-buffer-count-setter
    (count :: <integer>, buffer :: <byte-buffer>) => (count :: <integer>)
  buffer.%count := count
end function;

define function byte-buffer-string
    (buffer :: <byte-buffer>) => (string :: <byte-string>)
  copy-to-string(buffer.%bytes, 0, buffer.%count)
end function;

define function ensure-space (buffer :: <byte-buffer>, nbytes :: <integer>) => ()
  let old = buffer.%bytes;
  let count = buffer.%count;
  if (old.size - count < nbytes)
    let new = make(<byte-vector>, size: max(old.size * 2, count + nbytes), fill: 0);
    copy-bytes(new, 0, old, 0, count);
    buffer.%bytes := new;
  end;
end function;

define inline function put-byte (buffer :: <byte-buffer>, byte :: <integer>) => ()
  let count = buffer.%count;
  if (count == buffer.%bytes.size)
    ensure-space(buffer, 1);
  end;
  buffer.%bytes[count] := byte;
  buffer.%count := count + 1;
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
