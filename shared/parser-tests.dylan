Module: http-shared-test-suite


// Describe everything about a parsed head, so that two can be compared.
define function describe-head (head :: <message-head>) => (description :: <string>)
  let fields = head.message-head-fields;
  let start
    = select (head by instance?)
        <request-head> =>
          let (framing, length) = request-body-framing(head);
          format-to-string("%s %s %s %s %s",
                           head.request-head-method, head.request-head-target,
                           as(<string>, head.request-head-target-form),
                           as(<string>, framing), length);
        <response-head> =>
          format-to-string("%d %s", head.response-head-status, head.response-head-reason);
      end;
  let parts = list(format-to-string("1.%d", head.message-head-minor-version), start);
  for (i from 0 below fields.size)
    parts := add(parts, format-to-string("%s=%s", header-field-name(fields, i),
                                         header-field-value(fields, i)));
  end;
  join(reverse!(parts), "|")
end function;

// Parse a head given `counts`, the number of bytes to have available on each call. The data is
// in a different place each time, as it can be in a socket's buffer. Returns a description of
// the head and the number of bytes consumed, or the status if there is an error.
define function parse-in-steps
    (class :: <class>, string :: <string>, counts :: <sequence>, #rest limits)
 => (result, consumed :: false-or(<integer>))
  let head = make(class, limits: apply(make, <http-limits>, limits));
  block (return)
    for (count in counts, i from 0)
      let offset = modulo(i * 7, 5);
      let data = bytes-at(copy-sequence(string, end: count), offset);
      let next = parse-head(head, data, offset, offset + count);
      if (next)
        return(describe-head(head), next - offset);
      end;
    end;
    values(#f, #f)
  exception (err :: <http-parse-error>)
    values(err.http-parse-error-status, #f)
  end
end function;

// Check that a head is parsed the same way when it arrives all at once, in two pieces divided
// at any byte, and one byte at a time.
define function check-all-splits
    (class :: <class>, string :: <string>, expected, consumed :: false-or(<integer>)) => ()
  let total = string.size;
  let (result, count) = parse-in-steps(class, string, list(total));
  assert-equal(expected, result, "%= all at once", string);
  assert-equal(consumed, count, "%= all at once", string);
  for (i from 0 below total)
    let (result, count) = parse-in-steps(class, string, list(i, total));
    // Avoid millions of assertions in the log.
    if (result ~= expected | count ~= consumed)
      assert-equal(expected, result, "%= split at %d", string, i);
      assert-equal(consumed, count, "%= split at %d", string, i);
    end;
  end;
  let (result, count) = parse-in-steps(class, string, range(from: 0, to: total));
  assert-equal(expected, result, "%= one byte at a time", string);
  assert-equal(consumed, count, "%= one byte at a time", string);
end function;

define function check-request (string :: <string>, expected :: <string>) => ()
  check-all-splits(<request-head>, string, expected, string.size);
end function;

define function check-response (string :: <string>, expected :: <string>) => ()
  check-all-splits(<response-head>, string, expected, string.size);
end function;

define function check-bad-request (status :: <integer>, #rest head-lines) => ()
  check-all-splits(<request-head>, concatenate(apply(lines, head-lines), "\r\n"), status, #f);
end function;

define function check-bad-response (#rest head-lines) => ()
  check-all-splits(<response-head>, concatenate(apply(lines, head-lines), "\r\n"),
                   $status-bad-request, #f);
end function;

define test test-parse-request ()
  check-request("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n",
                "GET / origin none #f|1.1|Host=example.com");
  check-request("POST /a/b%20c?q=1&r={x|y} HTTP/1.1\r\nhost:a:80\r\nContent-Length: 5\r\n\r\n",
                "POST /a/b%20c?q=1&r={x|y} origin length 5|1.1|host=a:80|Content-Length=5");
  check-request("GET / HTTP/1.0\r\n\r\n", "GET / origin none #f|1.0");
  check-request("PROPFIND / HTTP/1.1\r\nHost:\r\n\r\n",
                "PROPFIND / origin none #f|1.1|Host=");
  check-request("GET / HTTP/1.9\r\nHost: a\r\n\r\n", "GET / origin none #f|1.1|Host=a");
end test;

define test test-parse-leaves-following-data ()
  let head = "GET / HTTP/1.1\r\nHost: a\r\n\r\n";
  for (rest in #("body", "\r\n", "GET /2 HTTP/1.1\r\n", "\n"))
    check-all-splits(<request-head>, concatenate(head, rest),
                     "GET / origin none #f|1.1|Host=a", head.size);
  end;
end test;

define test test-reuse-head ()
  let first = "POST /one HTTP/1.0\r\nContent-Length: 3\r\nX: y\r\n\r\n";
  let second = "GET /two HTTP/1.1\r\nHost: b\r\n\r\n";
  let data = to-bytes(concatenate(first, second));
  let epos = first.size + second.size;
  let head = make(<request-head>);
  let next = parse-head(head, data, 0, epos);
  assert-equal(first.size, next);
  assert-equal("POST /one origin length 3|1.0|Content-Length=3|X=y", describe-head(head));
  assert-false(parse-head(head, data, next, epos - 1));
  assert-equal(epos, parse-head(head, data, next, epos));
  assert-equal("GET /two origin none #f|1.1|Host=b", describe-head(head));
end test;

define test test-empty-lines-before-request ()
  let request = "GET / HTTP/1.1\r\nHost: a\r\n\r\n";
  check-request(concatenate("\r\n", request), "GET / origin none #f|1.1|Host=a");
  check-request(concatenate("\r\n\r\n", request), "GET / origin none #f|1.1|Host=a");
  check-all-splits(<request-head>, concatenate("\n", request), $status-bad-request, #f);
  check-all-splits(<request-head>, concatenate("\r", request), $status-bad-request, #f);
  check-bad-response("", "HTTP/1.1 200 OK");
end test;

define test test-target-forms ()
  local method form (method-name, target)
          let string = concatenate(method-name, " ", target,
                                   " HTTP/1.1\r\nHost: a\r\n\r\n");
          let head = make(<request-head>);
          let status = parse-error-status(method ()
                                            parse-head(head, to-bytes(string), 0, string.size)
                                          end);
          status | head.request-head-target-form
        end;
  assert-equal(#"origin", form("GET", "/"));
  assert-equal(#"origin", form("OPTIONS", "/*"));
  assert-equal(#"asterisk", form("OPTIONS", "*"));
  assert-equal($status-bad-request,
               form("GET", "*"),
               "asterisk target without OPTIONS gives 400 error");
  assert-equal($status-bad-request,
               form("OPTIONS", "**"),
               "target starting with an asterisk gives 400 error");
  assert-equal(#"absolute", form("GET", "http://example.com/"));
  assert-equal($status-bad-request,
               form("GET", "example.com/"),
               "absolute target without a scheme gives 400 error");
  assert-equal($status-bad-request,
               form("GET", "://example.com/"),
               "absolute target with an empty scheme gives 400 error");
  assert-equal($status-bad-request,
               form("GET", "?q=1"),
               "target with only a query gives 400 error");
  assert-equal(#"authority", form("CONNECT", "example.com:443"));
  assert-equal(#"authority", form("CONNECT", "[::1]:443"));
  for (target in #("example.com", "example.com:", ":443", "/", "*", "http://example.com:443",
                   "user@example.com:443", "[::1]", "[]:443", "a:443x"))
    assert-equal($status-bad-request, form("CONNECT", target), target);
  end;
end test;

define test test-bad-request-line ()
  for (line in #("GET", "GET /", "GET / ", "GET  / HTTP/1.1", "GET /  HTTP/1.1",
                 "GET / HTTP/1.1 ", " GET / HTTP/1.1", "GET\t/ HTTP/1.1", " / HTTP/1.1",
                 "GET / HTTP/1.1x", "GET / http/1.1", "GET / HTTP/1", "GET / HTTP/1.",
                 "GET / HTTP/11", "GET / HTTP/1.10", "GET / HTTP/x.1", "GET / HTTPS/1.1",
                 "G(T / HTTP/1.1", "GET /a b HTTP/1.1", "GET /# HTTP/1.1",
                 "GET /\<0> HTTP/1.1", "GET /\<7f> HTTP/1.1", "GET /\<e9> HTTP/1.1",
                 "GET /\r HTTP/1.1", "GET / HTTP/1.1\r"))
    check-bad-request($status-bad-request, line, "Host: a");
  end;
  check-bad-request($status-http-version-not-supported, "GET / HTTP/2.0", "Host: a");
  check-bad-request($status-http-version-not-supported, "GET / HTTP/0.9", "Host: a");
  check-bad-request($status-http-version-not-supported, "PRI * HTTP/2.0");
end test;

define test test-parse-response ()
  check-response("HTTP/1.1 200 OK\r\nServer: x\r\n\r\n", "200 OK|1.1|Server=x");
  check-response("HTTP/1.0 404 Not Found\r\n\r\n", "404 Not Found|1.0");
  check-response("HTTP/1.1 200 \r\n\r\n", "200 |1.1");
  check-response("HTTP/1.1 200\r\n\r\n", "200 |1.1");
  check-response("HTTP/1.1 599 \<e9>t\<e9> \tx\r\n\r\n", "599 \<e9>t\<e9> \tx|1.1");
end test;

define test test-bad-status-line ()
  for (line in #("HTTP/1.1", "HTTP/1.1 ", "HTTP/1.1 20", "HTTP/1.1 2000 OK",
                 "HTTP/1.1  200 OK", "HTTP/1.1 099 OK", "HTTP/1.1 -20 OK", "HTTP/1.1\t200 OK",
                 "HTTP/1.1 200\tOK", "HTTP/1.1 200OK", "HTTP/1.1 200 O\<0>K",
                 "HTTP/1.1 200 O\rK", "ICY 200 OK", " HTTP/1.1 200 OK"))
    check-bad-response(line, "Server: x");
  end;
end test;

define test test-field-whitespace ()
  check-request("GET / HTTP/1.1\r\nHost:a\r\nA: \t b \tc\t \r\nD:   \r\n\r\n",
                "GET / origin none #f|1.1|Host=a|A=b \tc|D=");
  check-request("GET / HTTP/1.1\r\nHost:a\r\nA:: \<80>\<ff>:\r\n\r\n",
                "GET / origin none #f|1.1|Host=a|A=: \<80>\<ff>:");
end test;

define test test-bad-field-lines ()
  for (line in #("A : b", "A\t: b", " A: b", "\tA: b", ": b", "A", "A b: c", "A(: b",
                 "\<e9>: b", "A: b\<0>c", "A: b\<1>c", "A: b\<7f>c", "A: b\rc", "\rA: b",
                 "A\r: b", "A: b\r", " ", "\r"))
    check-bad-request($status-bad-request, "GET / HTTP/1.1", "Host: a", line);
    check-bad-request($status-bad-request, "GET / HTTP/1.1", "Host: a", line, "B: c");
  end;
  // As the first line, where there is no field for it to continue.
  check-bad-request($status-bad-request, "GET / HTTP/1.1", " Host: a");
  check-bad-response("HTTP/1.1 200 OK", " A: b");
  check-bad-response("HTTP/1.1 200 OK", "A : b");
end test;

define test test-bare-lf ()
  check-all-splits(<request-head>, "GET / HTTP/1.1\nHost: a\r\n\r\n", $status-bad-request, #f);
  check-all-splits(<request-head>, "GET / HTTP/1.1\r\nHost: a\n\r\n", $status-bad-request, #f);
  check-all-splits(<request-head>, "GET / HTTP/1.1\r\nHost: a\r\n\n", $status-bad-request, #f);
  check-all-splits(<request-head>, "GET / HTTP/1.0\n\n", $status-bad-request, #f);
  check-all-splits(<response-head>, "HTTP/1.1 200 OK\nA: b\n\n", $status-bad-request, #f);
end test;

define test test-continuation-lines ()
  check-bad-request($status-bad-request, "GET / HTTP/1.1", "Host: a", "A: b", " c");
  check-response("HTTP/1.1 200 OK\r\nA: b \r\n\t c\r\n d \r\nE: f\r\n\r\n",
                 "200 OK|1.1|A=b     c   d|E=f");
  check-response("HTTP/1.1 200 OK\r\nA:\r\n b\r\n\r\n", "200 OK|1.1|A=b");
  check-response("HTTP/1.1 200 OK\r\nA: b\r\n \t \r\nC: d\r\n\r\n", "200 OK|1.1|A=b|C=d");
  check-response("HTTP/1.1 200 OK\r\nA: b\r\n \r\n c\r\n\r\n", "200 OK|1.1|A=b      c");
end test;

define test test-host ()
  check-bad-request($status-bad-request, "GET / HTTP/1.1");
  check-bad-request($status-bad-request, "GET / HTTP/1.1", "Host: a", "Host: a");
  check-bad-request($status-bad-request, "GET / HTTP/1.0", "Host: a", "hOST: b");
  for (host in #("a b", "a/b", "user@a", "a:b", "a:80:80", "a:-1", "[::1", "::1", "[]",
                 "[::g]", "[::1]x", "a%2", "a%zz", "a\\b", "\<e9>", "http://a", "a?b", "a#b"))
    check-bad-request($status-bad-request, "GET / HTTP/1.1", concatenate("Host: ", host));
  end;
  for (host in #("", "a", "a:", "a:80", "1.2.3.4", "[::1]", "[::ffff:1.2.3.4]:8080", "a%2Fb",
                 "a_b.example."))
    check-request(concatenate("GET / HTTP/1.1\r\nHost: ", host, "\r\n\r\n"),
                  concatenate("GET / origin none #f|1.1|Host=", host));
  end;
end test;

define test test-head-limits ()
  let request = "GET /abc HTTP/1.1\r\nHost: a\r\nB: cdefghi\r\n\r\n";
  let expected = "GET /abc origin none #f|1.1|Host=a|B=cdefghi";
  local method verify (expected, #rest limits)
          for (counts in list(list(request.size), range(from: 0, to: request.size)))
            assert-equal(expected,
                         apply(parse-in-steps, <request-head>, request, counts, limits),
                         "with limits %=", limits);
          end;
        end;
  verify(expected, head-bytes: request.size);
  verify($status-request-header-fields-too-large, head-bytes: request.size - 1);
  verify($status-request-header-fields-too-large, head-bytes: 25);
  verify($status-uri-too-long, head-bytes: 10);
  verify(expected, target-bytes: 4);
  verify($status-uri-too-long, target-bytes: 3);
  verify(expected, field-bytes: 10);
  verify($status-request-header-fields-too-large, field-bytes: 9);
  verify(expected, field-count: 2);
  verify($status-request-header-fields-too-large, field-count: 1);
  // Empty lines and continuation lines count too.
  assert-equal($status-uri-too-long,
               parse-in-steps(<request-head>, "\r\n\r\n\r\n\r\n", #(8), head-bytes: 8),
               "empty lines exceeding head-bytes limit give 414 error");
  assert-equal($status-request-header-fields-too-large,
               parse-in-steps(<response-head>, "HTTP/1.1 200 \r\nA: b\r\n cdef\r\n\r\n",
                              #(30), field-bytes: 9),
               "continuation line exceeding field-bytes limit gives 431 error");
end test;

// Change random bytes of valid messages. Whatever the result, it must be the same no matter
// how the data is divided, and the only error can be <http-parse-error>.
define test test-parse-mutated-heads ()
  let random-source = make(<random>, seed: 20261224);
  local method pick (n) random(n, random: random-source) end;
  let samples
    = vector(pair(<request-head>,
                  "POST http://a.b/c?d HTTP/1.1\r\nHost: a.b:80\r\nContent-Length: 12\r\n\r\n"),
             pair(<request-head>,
                  "\r\nPUT /c HTTP/1.1\r\nHost: [::1]\r\nTransfer-Encoding: chunked\r\n\r\n"),
             pair(<response-head>,
                  "HTTP/1.1 200 OK\r\nServer: x\r\n y\r\nContent-Length: 1, 1\r\n\r\n"));
  let interesting = "\r\n\t :,;%[]/*0159az\<0>\<7f>\<ff>";
  let failures = 0;
  for (i from 0 below 5000)
    let sample = samples[modulo(i, samples.size)];
    let string = copy-sequence(sample.tail);
    for (_ from 0 to pick(3))
      let index = pick(string.size);
      select (pick(3))
        0 => string[index] := interesting[pick(interesting.size)];
        1 => string := concatenate(copy-sequence(string, end: index),
                                   copy-sequence(string, start: index + 1));
        2 => string := concatenate(copy-sequence(string, end: index),
                                   copy-sequence(interesting, end: pick(4)),
                                   copy-sequence(string, start: index));
      end;
    end;
    let total = string.size;
    let (whole, whole-count) = parse-in-steps(sample.head, string, list(total));
    let (split, split-count)
      = parse-in-steps(sample.head, string, list(pick(total), total));
    let (bytes, bytes-count)
      = parse-in-steps(sample.head, string, range(from: 0, to: total));
    if (whole ~= split | whole ~= bytes
          | whole-count ~= split-count | whole-count ~= bytes-count)
      failures := failures + 1;
      assert-equal(whole, split, "%= in two pieces", string);
      assert-equal(whole, bytes, "%= one byte at a time", string);
    end;
  end;
  assert-equal(0, failures);
end test;
