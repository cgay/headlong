Module: http2-internals
Synopsis: The Huffman code for strings in header blocks (RFC 7541, section 5.2 and appendix B)


// The number of bits in the code for each byte, and last for the end of a string. That is all the
// table needs, because the code is canonical: shorter codes come first, and those of the same
// length are in the order of the bytes.
define constant $code-lengths :: <simple-object-vector>
  = #[13, 23, 28, 28, 28, 28, 28, 28, 28, 24, 30, 28, 28, 30, 28, 28,
       28, 28, 28, 28, 28, 28, 30, 28, 28, 28, 28, 28, 28, 28, 28, 28,
       6, 10, 10, 12, 13, 6, 8, 11, 10, 10, 8, 11, 8, 6, 6, 6,
       5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 7, 8, 15, 6, 12, 10,
       13, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,
       7, 7, 7, 7, 7, 7, 7, 7, 8, 7, 8, 13, 19, 13, 14, 6,
       15, 5, 6, 5, 6, 5, 6, 6, 6, 5, 7, 7, 6, 6, 6, 5,
       6, 7, 6, 5, 5, 6, 7, 7, 7, 7, 7, 15, 11, 14, 13, 28,
       20, 22, 20, 20, 22, 22, 22, 23, 22, 23, 23, 23, 23, 23, 24, 23,
       24, 24, 22, 23, 24, 23, 23, 23, 23, 21, 22, 23, 22, 23, 23, 24,
       22, 21, 20, 22, 22, 23, 23, 21, 23, 22, 22, 24, 21, 22, 23, 23,
       21, 21, 22, 21, 23, 22, 23, 23, 20, 22, 22, 22, 23, 22, 22, 23,
       26, 26, 20, 19, 22, 23, 22, 25, 26, 26, 26, 27, 27, 26, 24, 25,
       19, 21, 26, 27, 27, 26, 27, 24, 21, 21, 26, 26, 28, 27, 27, 27,
       20, 24, 20, 21, 22, 21, 21, 23, 22, 22, 25, 25, 24, 24, 26, 23,
       26, 27, 26, 26, 27, 27, 27, 27, 27, 28, 27, 27, 27, 27, 27, 26,
       30];

define constant $end-of-string :: <integer> = 256;

define constant $maximum-code-length :: <integer> = 30;

// The code for each byte.
define constant $codes :: <simple-object-vector> = make(<vector>, size: 257, fill: 0);

// All the bytes in the order of their codes.
define constant $symbols :: <simple-object-vector> = make(<vector>, size: 257, fill: 0);

// For each length: a number more than all codes of that length or less, when they are extended
// with zeros to the maximum length; and what to add to a code to get its index in $symbols.
define constant $code-limits :: <simple-object-vector>
  = make(<vector>, size: $maximum-code-length + 1, fill: 0);
define constant $symbol-offsets :: <simple-object-vector>
  = make(<vector>, size: $maximum-code-length + 1, fill: 0);

define function initialize-codes () => ()
  let code :: <integer> = 0;
  let index :: <integer> = 0;
  for (nbits :: <integer> from 1 to $maximum-code-length)
    code := ash(code, 1);
    $symbol-offsets[nbits] := index - code;
    for (symbol :: <integer> from 0 to $end-of-string)
      if ($code-lengths[symbol] == nbits)
        $codes[symbol] := code;
        $symbols[index] := symbol;
        code := code + 1;
        index := index + 1;
      end;
    end;
    $code-limits[nbits] := ash(code, $maximum-code-length - nbits);
  end;
end function;

initialize-codes();

// Return the number of bytes that a string takes when it's encoded.
define function huffman-size (string :: <byte-string>) => (nbytes :: <integer>)
  let nbits :: <integer> = 0;
  for (char :: <byte-character> in string)
    let length :: <integer> = $code-lengths[as(<integer>, char)];
    nbits := nbits + length;
  end;
  ash(nbits + 7, -3)
end function;

define function put-huffman (buffer :: <byte-buffer>, string :: <byte-string>) => ()
  // Bits that haven't been written yet, of which there are fewer than 8 after each character.
  let bits :: <integer> = 0;
  let nbits :: <integer> = 0;
  for (char :: <byte-character> in string)
    let symbol = as(<integer>, char);
    let length :: <integer> = $code-lengths[symbol];
    let code :: <integer> = $codes[symbol];
    bits := logior(ash(bits, length), code);
    nbits := nbits + length;
    while (nbits >= 8)
      nbits := nbits - 8;
      put-byte(buffer, ash(bits, -nbits));
      bits := logand(bits, ash(1, nbits) - 1);
    end;
  end;
  if (nbits > 0)
    // The rest is filled with the start of the code for the end of a string, which is all ones.
    let unused = 8 - nbits;
    put-byte(buffer, logior(ash(bits, unused), ash(1, unused) - 1));
  end;
end function;

// Decode the bytes from `bpos` to `epos`. Signals <hpack-error> if they are invalid.
define function decode-huffman
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (string :: <byte-string>)
  // The shortest code has 5 bits.
  let string :: <byte-string> = make(<byte-string>, size: floor/((epos - bpos) * 8, 5));
  local
    method finish (count :: <integer>, bits :: <integer>, nbits :: <integer>)
      // What remains must be less than a byte of the code for the end of a string.
      if (nbits >= 8 | bits ~== ash(1, nbits) - 1)
        hpack-error("invalid end of a Huffman-coded string");
      end;
      copy-sequence(string, end: count)
    end,
    method loop
        (pos :: <integer>, count :: <integer>, bits :: <integer>, nbits :: <integer>)
      if (nbits < $maximum-code-length & pos < epos)
        let byte :: <integer> = data[pos];
        loop(pos + 1, count, logior(ash(bits, 8), byte), nbits + 8)
      else
        // Extend the bits with zeros if there aren't enough.
        let window = ash(bits, $maximum-code-length - nbits);
        let length = iterate find-length (length :: <integer> = 5)
                       let limit :: <integer> = $code-limits[length];
                       if (window < limit | length == $maximum-code-length)
                         length
                       else
                         find-length(length + 1)
                       end
                     end;
        if (length > nbits)
          finish(count, bits, nbits)
        else
          let offset :: <integer> = $symbol-offsets[length];
          let rest = nbits - length;
          let symbol :: <integer> = $symbols[ash(bits, -rest) + offset];
          if (symbol == $end-of-string)
            hpack-error("end of string in a Huffman-coded string");
          end;
          string[count] := as(<character>, symbol);
          loop(pos, count + 1, logand(bits, ash(1, rest) - 1), rest)
        end
      end
    end;
  loop(bpos, 0, 0, 0)
end function;
