Module: http-shared-test-suite


define test test-percent-decode ()
  for (item in #(#("", ""), #("abc", "abc"), #("%41", "A"), #("a%2fb%2Fc", "a/b/c"),
                 #("%25%32%35", "%25"), #("a+b", "a+b"), #("%00", "\0"), #("caf%C3%A9", "caf\<c3>\<a9>")))
    assert-equal(item[1], percent-decode(item[0]), "%=", item[0]);
  end;
  assert-equal("a b+ c", percent-decode("a+b%2B%20c", plus?: #t));
  assert-equal("b/", percent-decode("%a%b%2F%", start: 3, end: 7),
               "only the given range is decoded");
  for (string in #("%", "%4", "%zz", "%4g", "abc%", "%%41", "%41%"))
    assert-signals(<http-value-error>, percent-decode(string),
                   "invalid escape in %= is an error", string);
  end;
  assert-signals(<http-value-error>, percent-decode("%41", end: 2),
                 "escape that crosses the end of the range is an error");
end test;

define test test-percent-encode ()
  assert-equal("", percent-encode(""));
  assert-equal("aZ09-._~", percent-encode("aZ09-._~"));
  assert-equal("a%20b%2Fc%3F%25%C3%A9%00", percent-encode("a b/c?%\<c3>\<a9>\0"));
  assert-equal("a/b%20c", percent-encode("a/b c", safe: "/"));
  let all = make(<byte-string>, size: 256);
  for (i from 0 below 256)
    all[i] := as(<character>, i);
  end;
  assert-equal(all, percent-decode(percent-encode(all)));
end test;
