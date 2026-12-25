Module: http-shared-test-suite


define function parse-fields (#rest field-lines) => (fields :: <header-fields>)
  let string = concatenate(lines("HTTP/1.1 200 OK"), apply(lines, field-lines), "\r\n");
  let head = make(<response-head>);
  assert-equal(string.size, parse-head(head, to-bytes(string), 0, string.size));
  head.message-head-fields
end function;

define test test-find-field-id ()
  local method id (name)
          find-field-id(bytes-at(name, 2), 2, 2 + name.size)
        end;
  for (id-expected from 1 below $field-names.size)
    let name = $field-names[id-expected];
    assert-equal(id-expected, id(name), name);
    assert-equal(id-expected, id(as-lowercase(name)), name);
    assert-equal(id-expected, id(as-uppercase(name)), name);
  end;
  assert-equal(0, id(""));
  assert-equal(0, id("X"));
  assert-equal(0, id("Hosts"));
  assert-equal(0, id("X-Unknown"));
end test;

define test test-header-fields-access ()
  let fields = parse-fields("Host: example.com", "X-Unknown:value", "empty:");
  assert-equal(3, fields.size);
  assert-false(fields.empty?);
  assert-equal("Host", header-field-name(fields, 0));
  assert-equal("example.com", header-field-value(fields, 0));
  assert-equal("X-Unknown", header-field-name(fields, 1));
  assert-equal("value", header-field-value(fields, 1));
  assert-equal("empty", header-field-name(fields, 2));
  assert-equal("", header-field-value(fields, 2));
  assert-signals(<error>, header-field-name(fields, 3),
                 "index past the last field signals an error");
  assert-signals(<error>, header-field-value(fields, -1),
                 "negative index signals an error");
  assert-true(parse-fields().empty?);
end test;

define test test-header-lookup ()
  let fields = parse-fields("Accept: a", "x-one: 1", "ACCEPT: b, c", "Accept-Language: en");
  assert-equal("a, b, c", header-value(fields, "accept"));
  assert-equal(#["a", "b, c"], as(<vector>, header-values(fields, "Accept")));
  assert-equal("1", header-value(fields, "X-One"));
  assert-equal("en", header-value(fields, "accept-language"));
  assert-false(header-value(fields, "Host"));
  assert-true(header-values(fields, "Host").empty?);
  assert-equal(0, find-header-field(fields, "Accept"));
  assert-equal(2, find-header-field(fields, "Accept", start: 1));
  assert-false(find-header-field(fields, "Accept", start: 3));
end test;

define test test-copy-header-fields ()
  let data = to-bytes(concatenate(lines("GET / HTTP/1.1", "Host: a", "X: 1", "Y:", "x: 2"),
                                  "\r\n"));
  let head = make(<request-head>);
  parse-head(head, data, 0, data.size - 1);
  let copy = copy-header-fields(head.message-head-fields);
  for (i from 0 below data.size)
    data[i] := 0;
  end;
  assert-equal(4, copy.size);
  assert-equal("a", header-value(copy, "Host"));
  assert-equal("1, 2", header-value(copy, "X"));
  assert-equal("", header-value(copy, "Y"));
  assert-equal("Host", header-field-name(copy, 0));
  assert-true(copy-header-fields(make(<header-fields>)).empty?);
end test;

define test test-valid-header ()
  assert-true(valid-header-name?("X-Test_1"));
  for (name in #("", "A B", "A:", "A\r\nB", "\<e9>"))
    assert-false(valid-header-name?(name), "%=", name);
  end;
  for (value in #("", "a b", "a\tb", "\<e9>"))
    assert-true(valid-header-value?(value), "%=", value);
  end;
  for (value in #("a\r\nB: c", "a\n", "a\r", "\0", "\<7f>"))
    assert-false(valid-header-value?(value), "%=", value);
  end;
end test;

define test test-header-has-token ()
  let fields = parse-fields("Connection: close , Upgrade", "A: closed", "connection: X", "B:");
  for (token in #("close", "CLOSE", "upgrade", "x"))
    assert-true(header-has-token?(fields, "Connection", token), token);
  end;
  assert-false(header-has-token?(fields, "Connection", "clos"));
  assert-false(header-has-token?(fields, "Connection", "close , Upgrade"));
  assert-false(header-has-token?(fields, "A", "close"));
  assert-false(header-has-token?(fields, "B", "close"));
  assert-false(header-has-token?(fields, "C", "close"));
end test;

// The storage has to grow for this many.
define test test-many-header-fields ()
  let names = map(method (i) format-to-string("X-Field-%d", i) end, range(below: 100));
  let fields = apply(parse-fields, map(method (name) concatenate(name, ": ", name) end,
                                       names));
  assert-equal(100, fields.size);
  for (name in names, i from 0)
    assert-equal(name, header-field-name(fields, i));
    assert-equal(name, header-value(fields, name));
  end;
end test;
