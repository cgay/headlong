Module: toml-test-suite

// The conformance tests run by tools/run-toml-test.py cover the syntax more thoroughly.


define test test-parse-integer ()
  for (item in list(#("0", 0), #("+0", 0), #("-0", 0), #("42", 42), #("-17", -17), #("+99", 99),
                    #("1_000_0", 10000), #("0xdead_BEEF", #xdeadbeef), #("0o0755", #o755),
                    #("0b1101", #b1101),
                    list("2305843009213693951", $maximum-integer),
                    list("-2305843009213693952", $minimum-integer),
                    list("0x1fffffffffffffff", $maximum-integer)))
    assert-equal(item[1], parse-toml-integer(item[0]), "integer %=", item[0]);
  end;
  for (string in #("", "+", "-", "00", "01", "-01", "1_", "_1", "1__0", "0x", "0x_1", "0xg", "0X1",
                   "+0x1", "-0b1", "0b2", "0o8", "1a", "1.0", "1e5", " 1", "1 "))
    assert-false(parse-toml-integer(string), "%= isn't an integer", string);
  end;
  for (string in #("2305843009213693952", "-2305843009213693953", "0x2000000000000000",
                   "9223372036854775807", "99999999999999999999999999"))
    assert-signals(<toml-error>, parse-toml(concatenate("a = ", string)),
                   "integer %s is out of range", string);
  end;
end test;

define test test-parse-float ()
  for (item in list(#("0.0", 0.0d0), #("1.0", 1.0d0), #("+1.5", 1.5d0), #("-0.25", -0.25d0),
                    #("5e+2", 500.0d0), #("5E-1", 0.5d0), #("1_0.2_5", 10.25d0),
                    #("6.25e0_2", 625.0d0), #("9007199254740993.0", 9007199254740992.0d0),
                    list("inf", $infinity), list("+inf", $infinity),
                    list("-inf", $negative-infinity)))
    assert-true(item[1] = parse-toml-float(item[0]), "float %=", item[0]);
  end;
  assert-true(parse-toml-float("nan") ~= parse-toml-float("nan"));
  assert-equal(<double-float>, object-class(parse-toml-float("-nan")));
  for (string in #("", ".", "1", "1.", ".5", "1.e5", "1e", "1e+", "1e5.0", "01.5", "1_.5", "1._5",
                   "1.5_", "1e_5", "Inf", "infinity", "+-1.0", "1.5f"))
    assert-false(parse-toml-float(string), "%= isn't a float", string);
  end;
end test;

// The halves of the results are from Python.
define test test-float-accuracy ()
  for (item in list(#("0.1", #x3fb99999, #x9999999a),
                    #("3.141592653589793", #x400921fb, #x54442d18),
                    #("-1e23", #xc4b52d02, #xc7e14af6),
                    #("9007199254740991.5", #x43400000, #x00000000),
                    #("1.7976931348623157e308", #x7fefffff, #xffffffff),
                    // Around the smallest normal number
                    #("2.2250738585072014e-308", #x00100000, #x00000000),
                    #("2.2250738585072011e-308", #x000fffff, #xffffffff),
                    #("2.22507385850720125e-308", #x00100000, #x00000000),
                    #("5e-324", #x00000000, #x00000001),
                    #("2.5e-324", #x00000000, #x00000001),
                    #("2.4e-324", #x00000000, #x00000000),
                    #("-1e-400", #x80000000, #x00000000),
                    #("0e999999999999999999999", #x00000000, #x00000000),
                    #("1e-999999999999999999999", #x00000000, #x00000000)))
    let (low, high) = decode-double-float(parse-toml-float(item[0]));
    assert-equal(item[1], as(<integer>, high), "high half of %s", item[0]);
    assert-equal(item[2], as(<integer>, low), "low half of %s", item[0]);
  end;
  for (string in #("1.8e308", "-1.7976931348623159e308", "1e309", "1e999999999999999999999"))
    assert-signals(<toml-error>, parse-toml(concatenate("a = ", string)),
                   "float %s is out of range", string);
  end;
end test;

define test test-parse-time ()
  for (item in list(#("1979-05-27", "1979-05-27"),
                    #("07:32", "07:32:00"),
                    #("07:32:59.5", "07:32:59.500000"),
                    #("00:00:00.1234569", "00:00:00.123456"),
                    #("2024-02-29T23:59:60", "2024-02-29T23:59:60"),
                    #("1979-05-27 07:32", "1979-05-27T07:32:00"),
                    #("1979-05-27t07:32:00.000001", "1979-05-27T07:32:00.000001"),
                    #("1979-05-27T07:32:00Z", "1979-05-27T07:32:00.0Z"),
                    #("1979-05-27 07:32z", "1979-05-27T07:32:00.0Z"),
                    #("1979-05-27T00:32:00-07:00", "1979-05-27T07:32:00.0Z"),
                    #("1979-05-27T00:32+05:30", "1979-05-26T19:02:00.0Z")))
    assert-equal(item[1], format-to-string("%s", parse-toml-time(item[0])), "time %=", item[0]);
  end;
  for (string in #("", "1979", "1979-5-27", "1979-05-27T", "1979-05-27T07", "7:32", "07:32:0",
                   "07:32:00.", "07:32:00Z", "1979-05-27Z", "1979-05-27T07:32:00+0700",
                   "1979-05-27T07:32:00+07", "1979-05-27X07:32:00"))
    assert-false(parse-toml-time(string), "%= isn't a time", string);
  end;
  for (string in #("1979-00-01", "1979-13-01", "1979-01-00", "1979-04-31", "2023-02-29",
                   "1900-02-29", "24:00", "12:60", "12:00:61", "1979-05-27T07:32:00+24:00",
                   "1979-05-27T07:32:00-07:60"))
    assert-signals(<toml-error>, parse-toml(concatenate("a = ", string)),
                   "%s is out of range", string);
  end;
end test;

define test test-local-time-accessors ()
  let date-time = parse-toml-time("1979-05-27T07:32:15.25");
  assert-instance?(<local-date-time>, date-time);
  let date = date-time.local-date-time-date;
  assert-equal(1979, date.local-date-year);
  assert-equal(5, date.local-date-month);
  assert-equal(27, date.local-date-day);
  let time = date-time.local-date-time-time;
  assert-equal(7, time.local-time-hour);
  assert-equal(32, time.local-time-minute);
  assert-equal(15, time.local-time-second);
  assert-equal(250000, time.local-time-microsecond);
  assert-equal(date-time, parse-toml-time("1979-05-27 07:32:15.250"));
  assert-not-equal(date-time, parse-toml-time("1979-05-28 07:32:15.250"));
  assert-equal(date, parse-toml-time("1979-05-27"));
  assert-equal(time, parse-toml-time("07:32:15.25"));
  assert-not-equal(time, parse-toml-time("07:32:15"));
  assert-true(starts-with?(format-to-string("%=", date), "{<local-date> 1979-05-27"));
end test;
