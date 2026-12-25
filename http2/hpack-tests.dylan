Module: http2-test-suite


define constant $hex-digits :: <string> = "0123456789abcdef";

define function to-hex (buffer :: <byte-buffer>) => (hex :: <string>)
  let hex = make(<byte-string>, size: buffer.byte-buffer-count * 2);
  for (i from 0 below buffer.byte-buffer-count)
    let byte = buffer.byte-buffer-bytes[i];
    hex[i * 2] := $hex-digits[ash(byte, -4)];
    hex[i * 2 + 1] := $hex-digits[logand(byte, 15)];
  end;
  hex
end function;

define function from-hex (hex :: <string>) => (bytes :: <byte-vector>)
  let bytes = make(<byte-vector>, size: floor/(hex.size, 2), fill: 0);
  for (i from 0 below bytes.size)
    bytes[i] := string-to-integer(hex, base: 16, start: i * 2, end: i * 2 + 2);
  end;
  bytes
end function;

// Return a list of the fields, each a list of its name and value, with #t too if it's sensitive.
define function decode
    (decoder :: <hpack-decoder>, hex :: <string>, #rest options)
 => (fields :: <sequence>, complete? :: <boolean>)
  let fields = make(<stretchy-vector>);
  let bytes = from-hex(hex);
  let complete?
    = apply(decode-header-block, decoder, bytes, 0, bytes.size,
            method (name, value, sensitive?)
              add!(fields, if (sensitive?) list(name, value, #t) else list(name, value) end);
            end,
            options);
  values(as(<list>, fields), complete?)
end function;

define function encode (encoder :: <hpack-encoder>, fields :: <sequence>) => (hex :: <string>)
  let buffer = make(<byte-buffer>);
  start-header-block(encoder, buffer);
  for (field in fields)
    put-header-field(encoder, buffer, field[0], field[1], sensitive?: field.size > 2);
  end;
  to-hex(buffer)
end function;

define constant $request-1
  = #(#(":method", "GET"), #(":scheme", "http"), #(":path", "/"),
      #(":authority", "www.example.com"));
define constant $request-2
  = concatenate($request-1, #(#("cache-control", "no-cache")));
define constant $request-3
  = #(#(":method", "GET"), #(":scheme", "https"), #(":path", "/index.html"),
      #(":authority", "www.example.com"), #("custom-key", "custom-value"));

// The examples in RFC 7541, appendices C.3 and C.4: three requests on one connection, without and
// with Huffman coding.
define test test-hpack-examples ()
  let plain = #("828684410f7777772e6578616d706c652e636f6d",
                "828684be58086e6f2d6361636865",
                "828785bf400a637573746f6d2d6b65790c637573746f6d2d76616c7565");
  let huffman = #("828684418cf1e3c2e5f23a6ba0ab90f4ff",
                  "828684be5886a8eb10649cbf",
                  "828785bf408825a849e95ba97d7f8925a849e95bb8e8b4bf");
  let requests = list($request-1, $request-2, $request-3);
  for (examples in list(plain, huffman))
    let decoder = make(<hpack-decoder>);
    for (encoded in examples, request in requests)
      assert-equal(request, decode(decoder, encoded));
    end;
  end;
  let encoder = make(<hpack-encoder>);
  for (encoded in huffman, request in requests)
    assert-equal(encoded, encode(encoder, request));
  end;
end test;

// The examples in appendix C.1.
define test test-hpack-integers ()
  for (item in #(#(10, 5, "0a"), #(1337, 5, "1f9a0a"), #(42, 8, "2a"), #(30, 5, "1e"),
                 #(31, 5, "1f00"), #(158, 5, "1f7f"), #(159, 5, "1f8001"),
                 #(#x7fffffff, 7, "7f80ffffff07")))
    let (n, prefix-bits, hex) = apply(values, item);
    let buffer = make(<byte-buffer>);
    put-hpack-integer(buffer, n, 0, prefix-bits);
    assert-equal(hex, to-hex(buffer));
    let bytes = from-hex(hex);
    let (decoded, next) = decode-integer(bytes, 0, bytes.size, prefix-bits);
    assert-equal(n, decoded);
    assert-equal(bytes.size, next);
  end;
end test;

// Every byte in order, encoded by another implementation, nghttp2.
define constant $all-bytes :: <string>
  = concatenate("ffc7fffd8fffffe2fffffe3fffffe4fffffe5fffffe6fffffe7fffffe8ffffeafffffff3",
                "fffffa7fffffabffffffdfffffebfffffecfffffedfffffeefffffefffffff0ffffff1ff",
                "ffff2fffffffbfffffcffffffd3fffffd7fffffdbfffffdffffffe3fffffe7fffffebfff",
                "ffed4fe3f9ffaffcabf1febfafefe7fdfd2cbb00089969b71d79fb9f7fff20ffbff3ff50",
                "ddbd7f061c58f265cd9f469d5af66dddbf871e5f9cff7ff7fffc3ff9ffe45fff4719242c",
                "b34e6e9d68a6a3d7dac426defe3cfaf7fffbfe7ffbffdffffffcfffe6ffff4bfff9ffffa",
                "3fffd3ffff53fffd5ffffb3fffeb7fffdaffffb7ffff73fffeeffffdeffffebffffbffff",
                "fd9ffffdbfffebffffe0ffffeeffffc3ffff8bffff1ffffe4fffee7fffb1ffff97fffd9f",
                "fffcdffff9fffffbffffdafffeeffff4ffffb7fffee7fffe8ffffd3fffdeffffd5fffeef",
                "fffbdffffe1fffdfffff7fffff5ffffecffff07fff87fffe0ffff17fffedffff87ffff77",
                "fffeffffeaffff8bfffe3ffff93ffff87fffcbffff37ffff1fffff83ffffe1fffebfffe3",
                "ffff3fffff2ffffa3ffffd9fffff17ffffc7fffff27ffffdefffffbffffff2fffff8ffff",
                "fb7fff97fff8fffffe6fffffc1fffff87ffffe7fffffc5ffffe5fffe4ffff2fffffd1fff",
                "ff4ffffffefffffe3fffffc9fffff97fffb3ffffcffffb7fffcdffff4ffff9ffffd1ffff",
                "cffffeaffffafffffddffffeffffff4fffff5fffffabffffa7ffffd7fffff9bffffecfff",
                "ffb7fffff3fffffe8fffffd3fffffabfffff5fffffff7ffffecfffffdbfffffbbfffff7f",
                "fffff0fffffbbf");

define test test-huffman ()
  let string = make(<byte-string>, size: 256);
  for (i from 0 below 256)
    string[i] := as(<character>, i);
  end;
  let buffer = make(<byte-buffer>);
  put-huffman(buffer, string);
  assert-equal($all-bytes, to-hex(buffer));
  assert-equal(buffer.byte-buffer-count, huffman-size(string));
  let bytes = from-hex($all-bytes);
  assert-equal(string, decode-huffman(bytes, 0, bytes.size));
  assert-equal("", decode-huffman(bytes, 0, 0));
  for (hex in #("ff",                   // A whole byte of padding
                "1fff",
                "18",                   // Padding that isn't ones
                "fffffffc",             // The end of a string
                "fffffc"))              // Part of a code
    assert-signals(<hpack-error>,
                   begin
                     let bytes = from-hex(hex);
                     decode-huffman(bytes, 0, bytes.size)
                   end,
                   "invalid Huffman code %s is an error", hex);
  end;
end test;

define test test-invalid-header-blocks ()
  for (item in #(#("80", "index 0"),
                 #("be", "index after the end of an empty dynamic table"),
                 #("7e00", "index of a name after the end of the table"),
                 #("ff", "integer without its end"),
                 #("ffffffffffff0f", "integer that is too large"),
                 #("ff808080808000", "integer that is too long"),
                 #("40", "field without a name"),
                 #("400161", "field without a value"),
                 #("40016105", "value without its contents"),
                 #("8220", "table size after a field"),
                 #("3fe21f", "table size of more than the limit")))
    assert-signals(<hpack-error>, decode(make(<hpack-decoder>), item[0]),
                   "%s is an error", item[1]);
  end;
  // The largest size that's allowed.
  assert-equal(#(#(":method", "GET")), decode(make(<hpack-decoder>), "3fe11f82"));
end test;

define test test-sensitive-fields ()
  let fields = #(#("authorization", "secret", #t), #("x", "y", #t), #(":path", "/a"));
  let encoder = make(<hpack-encoder>);
  let encoded = encode(encoder, fields);
  assert-equal(fields, decode(make(<hpack-decoder>), encoded));
  // Nothing was added to the table, so it's the same again.
  assert-equal(encoded, encode(encoder, fields));
  // This one is known to be sensitive.
  assert-equal(#(#("authorization", "secret", #t)),
               decode(make(<hpack-decoder>), encode(encoder, #(#("authorization", "secret")))));
end test;

define test test-maximum-size ()
  let decoder = make(<hpack-decoder>);
  let encoded = encode(make(<hpack-encoder>), #(#("a", "1"), #("b", "2")));
  // Each field counts as 34 bytes.
  let (fields, complete?) = decode(decoder, encoded, maximum-size: 67);
  assert-equal(#(#("a", "1")), fields);
  assert-false(complete?);
  // Both were added to the table.
  assert-equal(#(#("b", "2"), #("a", "1")), decode(decoder, "bebf"));
  let (fields, complete?) = decode(make(<hpack-decoder>), encoded, maximum-size: 68);
  assert-equal(2, fields.size);
  assert-true(complete?);
end test;

define test test-table-size ()
  let encoder = make(<hpack-encoder>);
  let decoder = make(<hpack-decoder>);
  let fields = #(#("a", "1"), #("b", "2"));
  assert-equal(fields, decode(decoder, encode(encoder, fields)));
  assert-equal("bfbe", encode(encoder, fields));
  // Without the change of size at the start this is an error.
  decoder.hpack-decoder-table-size := 34;
  assert-signals(<hpack-error>, decode(decoder, "be"), "keeping a larger table is an error");
  // There is only space for one field now.
  encoder.hpack-encoder-table-size := 34;
  let encoded = encode(encoder, fields);
  assert-equal("3f03", copy-sequence(encoded, end: 4));
  assert-equal(fields, decode(decoder, encoded));
  assert-equal("be", encode(encoder, #(#("b", "2"))));
  // Both sizes must be sent, so that the decoder empties its table too.
  encoder.hpack-encoder-table-size := 0;
  encoder.hpack-encoder-table-size := 34;
  let encoded = encode(encoder, #(#("b", "2")));
  assert-equal("203f03", copy-sequence(encoded, end: 6));
  assert-equal(#(#("b", "2")), decode(decoder, encoded));
end test;

// Encode and decode random fields with one encoder and decoder, with sizes that change.
define test test-hpack-round-trip ()
  let encoder = make(<hpack-encoder>);
  let decoder = make(<hpack-decoder>);
  local
    method random-string (nchars :: <integer>) => (string :: <byte-string>)
      let string = make(<byte-string>, size: nchars);
      for (i from 0 below nchars)
        string[i] := as(<character>, if (random(4) == 0) random(256) else 97 + random(26) end);
      end;
      string
    end,
    method random-field () => (field :: <list>)
      if (random(3) == 0)
        let entry = $static-table[random($static-table.size)];
        list(entry.head, if (random(2) == 0) entry.tail else random-string(random(20)) end)
      else
        // Often the same as an earlier one.
        list(format-to-string("name-%d", random(20)), format-to-string("%d", random(3)))
      end
    end;
  let failures = 0;
  for (i from 0 below 1000)
    if (random(20) == 0)
      let size = random(4097);
      encoder.hpack-encoder-table-size := size;
      decoder.hpack-decoder-table-size := size;
    end;
    let fields = map(method (_) random-field() end, make(<list>, size: random(12)));
    let encoded = encode(encoder, fields);
    let decoded = map(method (field) list(field[0], field[1]) end, decode(decoder, encoded));
    if (decoded ~= fields)
      failures := failures + 1;
    end;
  end;
  assert-equal(0, failures);
end test;
