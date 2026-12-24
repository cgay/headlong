Module: http-shared-test-suite


// --------------------------------------------------------------------------------
// Framing

// Return the framing of a request with the given fields, or the status if it's an error. For
// #"length" return the length instead.
define function request-framing (version :: <string>, #rest field-lines) => (framing)
  let string = concatenate(lines(concatenate("POST / HTTP/", version), "Host: a"),
                           apply(lines, field-lines),
                           "\r\n");
  let head = make(<request-head>, limits: make(<http-limits>, body-bytes: 1000));
  parse-error-status(method ()
                       parse-head(head, to-bytes(string), 0, string.size)
                     end)
    | begin
        let (framing, length) = request-body-framing(head);
        length | framing
      end
end function;

define test test-request-framing ()
  assert-equal(#"none", request-framing("1.1"));
  assert-equal(0, request-framing("1.1", "Content-Length: 0"));
  assert-equal(12, request-framing("1.1", "Content-Length: 12"));
  assert-equal(12, request-framing("1.0", "Content-Length: 12"));
  assert-equal(1000, request-framing("1.1", "Content-Length: 1000"));
  assert-equal($status-content-too-large,
               request-framing("1.1", "Content-Length: 1001"),
               "content-length limit exceeded gives 413 error");
  assert-equal(#"chunked", request-framing("1.1", "Transfer-Encoding: chunked"));
  assert-equal(#"chunked", request-framing("1.1", "transfer-encoding: CHUNKED"));
  assert-equal(#"chunked", request-framing("1.1", "Transfer-Encoding: , chunked ,"));
end test;

define test test-content-length-smuggling ()
  for (value in #("", "+5", "-5", "5x", "0x5", "5 5", "5;", "5.0", "5,", ",5", "5,,5", "\"5\"",
                  "5, 6", "five"))
    assert-equal($status-bad-request,
                 request-framing("1.1", concatenate("Content-Length: ", value)),
                 "Content-Length: %s", value);
  end;
  assert-equal($status-bad-request,
               request-framing("1.1", "Content-Length: 5", "Content-Length: 6"),
               "conflicting content-length values give 400 error");
  assert-equal($status-bad-request,
               request-framing("1.1", "Content-Length: 5", "A: b", "content-length: 05x"),
               "invalid second content-length gives 400 error");
  assert-equal(5, request-framing("1.1", "Content-Length: 5", "Content-Length: 5"));
  assert-equal(5, request-framing("1.1", "Content-Length: 5, 5"));
  // 2^64 + 5
  assert-equal($status-content-too-large,
               request-framing("1.1", "Content-Length: 18446744073709551621"),
               "content-length that would overflow gives 413 error");
end test;

define test test-transfer-encoding-smuggling ()
  assert-equal($status-bad-request,
               request-framing("1.1", "Transfer-Encoding: chunked", "Content-Length: 5"),
               "transfer-encoding followed by content-length gives 400 error");
  assert-equal($status-bad-request,
               request-framing("1.1", "Content-Length: 5", "Transfer-Encoding: chunked"),
               "content-length followed by transfer-encoding gives 400 error");
  assert-equal($status-bad-request,
               request-framing("1.1", "Content-Length: 5", "Transfer-Encoding: x"),
               "content-length with unknown transfer-encoding gives 400 error");
  assert-equal($status-bad-request,
               request-framing("1.0", "Transfer-Encoding: chunked"),
               "transfer-encoding in HTTP/1.0 request gives 400 error");
  for (value in #("", ",", "xchunked", "chunkedx", "\"chunked\"", "identity", "gzip",
                  "chunked, chunked", "chunked, gzip", "chunked, identity", "chunked;a=b",
                  "chunked gzip", "\<0b>chunked"))
    assert-equal($status-bad-request,
                 request-framing("1.1", concatenate("Transfer-Encoding: ", value)),
                 "Transfer-Encoding: %s", value);
  end;
  assert-equal($status-bad-request,
               request-framing("1.1", "Transfer-Encoding: chunked",
                               "Transfer-Encoding: identity"),
               "transfer coding after chunked in a second field gives 400 error");
  assert-equal($status-bad-request,
               request-framing("1.1", "Transfer-Encoding : chunked"),
               "space before colon in transfer-encoding gives 400 error");
  assert-equal($status-bad-request,
               request-framing("1.1", "Transfer-Encoding:", " chunked"),
               "transfer-encoding on a continuation line gives 400 error");
  assert-equal($status-not-implemented,
               request-framing("1.1", "Transfer-Encoding: gzip, chunked"),
               "unsupported transfer coding gives 501 error");
  assert-equal($status-not-implemented,
               request-framing("1.1", "Transfer-Encoding: gzip",
                               "Transfer-Encoding: chunked"),
               "unsupported transfer coding in a separate field gives 501 error");
end test;

define function response-framing
    (method-name :: <string>, status :: <integer>, #rest field-lines) => (framing)
  let string = concatenate(lines(format-to-string("HTTP/1.1 %d x", status)),
                           apply(lines, field-lines),
                           "\r\n");
  let head = make(<response-head>);
  parse-head(head, to-bytes(string), 0, string.size);
  parse-error-status(curry(response-body-framing, head, method-name))
    | begin
        let (framing, length) = response-body-framing(head, method-name);
        length | framing
      end
end function;

define test test-response-framing ()
  assert-equal(#"until-close", response-framing("GET", $status-ok));
  assert-equal(5, response-framing("GET", $status-ok, "Content-Length: 5"));
  assert-equal(5, response-framing("POST", $status-not-found, "Content-Length: 5"));
  assert-equal(#"chunked", response-framing("GET", $status-ok, "Transfer-Encoding: chunked"));
  assert-equal($status-bad-request,
               response-framing("GET", $status-ok, "Transfer-Encoding: chunked",
                                "Content-Length: 5"),
               "response with transfer-encoding and content-length gives 400 error");
  assert-equal($status-bad-request,
               response-framing("GET", $status-ok, "Content-Length: 5", "Content-Length: 6"),
               "response with conflicting content-length values gives 400 error");
  // These never have a body, whatever the fields say.
  assert-equal(#"none", response-framing("HEAD", $status-ok, "Content-Length: 5"));
  assert-equal(#"none", response-framing("HEAD", $status-ok, "Transfer-Encoding: chunked"));
  assert-equal(#"none", response-framing("GET", $status-continue));
  assert-equal(#"none", response-framing("GET", $status-switching-protocols));
  assert-equal(#"none", response-framing("GET", $status-no-content, "Content-Length: 5"));
  assert-equal(#"none", response-framing("GET", $status-not-modified, "Content-Length: 5"));
  assert-equal(#"none", response-framing("CONNECT", $status-ok, "Content-Length: 5"));
  assert-equal(5, response-framing("CONNECT", $status-proxy-authentication-required,
                                   "Content-Length: 5"));
end test;


// --------------------------------------------------------------------------------
// Chunked bodies

// Decode a body given `counts`, the total number of bytes to have received at each step.
// Returns the decoded data, the number of bytes consumed and the trailers. If there is an error
// returns its status, and if the body is incomplete returns #f.
define function decode-in-steps
    (string :: <string>, counts :: <sequence>, #rest limits)
 => (body, consumed :: <integer>, trailers :: <string>)
  let decoder = make(<chunked-decoder>, limits: apply(make, <http-limits>, limits));
  let body = "";
  let consumed = 0;
  block (return)
    for (count in counts, i from 0)
      let offset = modulo(i * 7, 5);
      // As for a socket's buffer, only the unconsumed bytes are kept.
      let data = bytes-at(copy-sequence(string, start: consumed, end: count), offset);
      let epos = offset + count - consumed;
      iterate loop (pos = offset)
        let (body-bpos, body-epos, next) = decode-chunked(decoder, data, pos, epos);
        consumed := consumed + next - pos;
        if (body-bpos < body-epos)
          body := concatenate(body, map-as(<string>, curry(as, <character>),
                                           copy-sequence(data, start: body-bpos,
                                                         end: body-epos)));
          loop(next);
        elseif (decoder.chunked-decoder-finished?)
          let trailers = decoder.chunked-decoder-trailers;
          return(body, consumed,
                 join(map(method (i)
                            concatenate(header-field-name(trailers, i), "=",
                                        header-field-value(trailers, i))
                          end,
                          range(below: trailers.size)),
                      "|"));
        end;
      end;
    end for;
    values(#f, consumed, "")
  exception (err :: <http-parse-error>)
    values(err.http-parse-error-status, 0, "")
  end
end function;

define function check-chunked
    (string :: <string>, expected, #key trailers :: <string> = "",
     consumed :: <integer> = string.size)
 => ()
  let total = string.size;
  local method verify (counts, description)
          let (body, count, fields) = decode-in-steps(string, counts);
          assert-equal(expected, body, "%= %s", string, description);
          if (instance?(expected, <string>))
            assert-equal(consumed, count, "%= %s", string, description);
            assert-equal(trailers, fields, "%= %s", string, description);
          end;
        end;
  verify(list(total), "all at once");
  for (i from 0 below total)
    verify(list(i, total), format-to-string("split at %d", i));
  end;
  verify(range(from: 0, to: total), "one byte at a time");
end function;

define test test-decode-chunked ()
  check-chunked("0\r\n\r\n", "");
  check-chunked("5\r\nhello\r\n0\r\n\r\n", "hello");
  check-chunked("5\r\nhello\r\n7\r\n, world\r\n00\r\n\r\n", "hello, world");
  check-chunked("a\r\n0123456789\r\nB\r\n0123456789a\r\n010\r\n0123456789abcdef\r\n0\r\n\r\n",
                "01234567890123456789a0123456789abcdef");
  check-chunked("4\r\n\r\n\r\n\r\n0\r\n\r\n", "\r\n\r\n");
  // What follows the body is not consumed.
  check-chunked("1\r\nx\r\n0\r\n\r\nGET / HTTP/1.1\r\n", "x", consumed: 11);
end test;

define test test-incomplete-chunked ()
  let string = "5;a\r\nhello\r\n0\r\nA: b\r\n\r\n";
  for (i from 0 below string.size)
    assert-false(decode-in-steps(string, list(i)), "first %d bytes", i);
  end;
end test;

define test test-chunk-extensions ()
  check-chunked("1;a\r\nx\r\n0;b=c;d=\"e;\\\"f\"\r\n\r\n", "x");
  check-chunked("1 \t;a = b\r\nx\r\n0\r\n\r\n", "x");
  check-chunked("1;a\nx\r\n0\r\n\r\n", $status-bad-request);
  check-chunked("1;a\rb\r\nx\r\n0\r\n\r\n", $status-bad-request);
  check-chunked("1;\<0>\r\nx\r\n0\r\n\r\n", $status-bad-request);
end test;

define test test-chunked-trailers ()
  check-chunked("1\r\nx\r\n0\r\nA: b\r\nC:\r\n\r\n", "x", trailers: "A=b|C=");
  check-chunked("0\r\nA : b\r\n\r\n", $status-bad-request);
  check-chunked("0\r\nA: b\r\n c\r\n\r\n", $status-bad-request);
  check-chunked("0\r\nA: b\n\r\n", $status-bad-request);
  check-chunked("0\r\nA: b\r\n\n", $status-bad-request);
  check-chunked("0\r\n\n", $status-bad-request);
end test;

define test test-bad-chunked ()
  for (string in #("\r\n", "x\r\n", "-1\r\n", "+1\r\nx\r\n", "0x1\r\nx\r\n", " 1\r\nx\r\n",
                   "1 \r\nx\r\n", "1 1\r\nx\r\n", "1g\r\nx\r\n", ";a\r\n", "1\nx\r\n",
                   "1\r\r\nx\r\n", "1\rx\r\n", "1\r\nx\n", "1\r\nxy\r\n", "1\r\nx0\r\n",
                   "1\r\nx\r0", "2\r\nx\r\n0\r\n\r\n",
                   // 2^64 + 1, which must not be taken for 1.
                   "10000000000000001\r\nx\r\n",
                   "000000000000001\r\nx\r\n"))
    check-chunked(string, $status-bad-request);
  end;
end test;

define test test-chunked-limits ()
  let string = "3;ab\r\nxyz\r\n2;c\r\nxy\r\n0\r\nA: b\r\nC: d\r\n\r\n";
  local method verify (expected, #rest limits)
          for (counts in list(list(string.size), range(from: 0, to: string.size)))
            assert-equal(expected, apply(decode-in-steps, string, counts, limits),
                         "with limits %=", limits);
          end;
        end;
  verify("xyzxy", body-bytes: 5);
  verify($status-content-too-large, body-bytes: 4);
  verify("xyzxy", chunk-extension-bytes: 5);
  verify($status-bad-request, chunk-extension-bytes: 4);
  verify("xyzxy", head-bytes: 14);
  verify($status-request-header-fields-too-large, head-bytes: 13);
  verify("xyzxy", field-count: 2);
  verify($status-request-header-fields-too-large, field-count: 1);
end test;
