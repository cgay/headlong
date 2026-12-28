Module: http-shared-test-suite


define test test-http-date ()
  let time = compose-time(1994, $november, 6, 8, 49, 37, 0);
  assert-equal("Sun, 06 Nov 1994 08:49:37 GMT", http-date(time));
  for (string in #("Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT",
                   "Sun Nov  6 08:49:37 1994"))
    assert-equal(time, parse-http-date(string), "%=", string);
  end;
  assert-equal(compose-time(2024, $february, 29, 0, 0, 0, 0),
               parse-http-date("Thu Feb 29 00:00:00 2024"));
  for (string in #("", "x", "0", "Sun, 06 Nov 1994 08:49:37", "Sun, 06 Nov 1994 08:49:37 EST",
                   "Sun, 06 nov 1994 08:49:37 GMT", "Sun, 31 Nov 1994 08:49:37 GMT",
                   "Sun, 29 Feb 2023 08:49:37 GMT", "Sun, 00 Nov 1994 08:49:37 GMT",
                   "Sun, 06 Nov 1994 24:49:37 GMT", "Sun, 06 Nov 1994 08:60:37 GMT",
                   "Sun, 6 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-1994 08:49:37 GMT",
                   "Sun Nov 06 08:49:37 199x", "Sun Nov  6 08-49-37 1994", ",", "Sun,"))
    assert-false(parse-http-date(string), "%= is invalid", string);
  end;
end test;

define test test-full-year ()
  for (item in #(#(26, 2026, 2026), #(76, 2026, 2076), #(77, 2026, 1977), #(94, 2026, 1994),
                 #(0, 2026, 2000)))
    let (year, this-year, expected) = apply(values, item);
    assert-equal(expected, full-year(year, this-year));
  end;
end test;

define test test-parse-parameterized-value ()
  for (item in #(#("Text/HTML", "text/html", ""),
                 #("text/html; Charset=UTF-8", "text/html", "charset=UTF-8,"),
                 #("a;b=\"c;d\" ; e=\"\\\"f\\\\\";g", "a", "b=c;d,e=\"f\\,"),
                 #("a; b=\"c:\\d\"", "a", "b=c:\\d,"),
                 #("", "", ""),
                 #("a; b=\"c", "a", "b=\"c,")))
    let (value, parameters) = parse-parameterized-value(item[0]);
    assert-equal(item[1], value, "%=", item[0]);
    assert-equal(item[2], describe-parameters(parameters), "%=", item[0]);
  end;
end test;

define test test-etag-matches ()
  for (item in #(#("\"a\"", "\"a\"", #t, #t),
                 #("\"a\"", "\"b\"", #f, #f),
                 #("W/\"a\"", "\"a\"", #f, #t),
                 #("\"a\"", "W/\"a\"", #f, #t),
                 #("W/\"a\"", "W/\"a\"", #f, #t),
                 #("\"x\", ,\"a,b\" , W/\"c\"", "\"a,b\"", #t, #t),
                 #("\"x,\"", "\"x\"", #f, #f),
                 #("*", "W/\"a\"", #t, #t)))
    let (field-value, etag, strong?, weak?) = apply(values, item);
    assert-equal(strong?, etag-matches?(field-value, etag), "strong: %= %=", field-value, etag);
    assert-equal(weak?, etag-matches?(field-value, etag, weak?: #t),
                 "weak: %= %=", field-value, etag);
  end;
end test;

define test test-parse-byte-range ()
  for (item in #(#("bytes=0-4", 10, #"part", 0, 5),
                 #("BYTES=5-", 10, #"part", 5, 10),
                 #("bytes=5-100", 10, #"part", 5, 10),
                 #("bytes=-3", 10, #"part", 7, 10),
                 #("bytes=-30", 10, #"part", 0, 10),
                 #("bytes=9-9", 10, #"part", 9, 10),
                 #("bytes=0-99999999999999999999999999", 10, #"part", 0, 10),
                 #("bytes=10-", 10, #"unsatisfiable", 0, 0),
                 #("bytes=99999999999999999999999999-", 10, #"unsatisfiable", 0, 0),
                 #("bytes=-0", 10, #"unsatisfiable", 0, 0),
                 #("bytes=0-", 0, #"unsatisfiable", 0, 0),
                 #("bytes=-5", 0, #"whole", 0, 0),
                 #("bytes=5-4", 10, #"whole", 0, 10),
                 #("bytes=-", 10, #"whole", 0, 10),
                 #("bytes=", 10, #"whole", 0, 10),
                 #("", 10, #"whole", 0, 10),
                 #("lines=0-4", 10, #"whole", 0, 10),
                 #("bytes=0-1,3-4", 10, #"whole", 0, 10),
                 #("bytes=a-4", 10, #"whole", 0, 10),
                 #("bytes=0-4x", 10, #"whole", 0, 10),
                 #("0-4", 10, #"whole", 0, 10)))
    let (field-value, size, kind, bpos, epos) = apply(values, item);
    let (actual-kind, actual-bpos, actual-epos) = parse-byte-range(field-value, size);
    assert-equal(list(kind, bpos, epos), list(actual-kind, actual-bpos, actual-epos),
                 "%= of %d bytes", field-value, size);
  end;
end test;

define test test-parse-quality ()
  for (item in #(#("0", 0), #("1", 1000), #("0.5", 500), #("0.123", 123), #("1.000", 1000),
                 #("0.", 0), #("1.001", #f), #("2", #f), #("0.1234", #f), #("", #f),
                 #(".5", #f), #("-1", #f), #("0,5", #f)))
    assert-equal(item[1], parse-quality(item[0]), "%=", item[0]);
  end;
end test;

define test test-best-media-type ()
  let available = #("text/html", "application/json", "text/plain");
  for (item in #(#(#f, "text/html"),
                 #("*/*", "text/html"),
                 #("application/json", "application/json"),
                 #("Application/JSON; charset=utf-8", "application/json"),
                 #("text/*;q=0.5, application/json;q=0.4", "text/html"),
                 #("text/*;q=0.5, text/html;q=0.1", "text/plain"),
                 #("text/html;q=0, */*;q=0.1", "application/json"),
                 #("text/html;q=x, text/plain;q=0.1", "text/plain"),
                 #("image/png", #f),
                 #("*/*;q=0", #f),
                 #("", #f)))
    assert-equal(item[1], best-media-type(item[0], available), "Accept: %=", item[0]);
  end;
  assert-false(best-media-type(#f, #()));
  assert-equal(300, media-type-quality("text/html;q=0.3", "text/html; charset=utf-8"));
end test;
