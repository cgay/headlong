Module: http-shared-test-suite


define test test-parse-cookies ()
  for (item in #(#("", ""), #("a=b", "a=b,"), #("a=b; c=d", "a=b,c=d,"), #("a=b;c=d;", "a=b,c=d,"),
                 #("a=; b=c=d", "a=,b=c=d,"), #("a; =b; c=d", "c=d,"),
                 #("a=\"b\"; a=c", "a=\"b\",a=c,")))
    assert-equal(item[1], describe-parameters(parse-cookies(item[0])), "%=", item[0]);
  end;
end test;

define test test-format-cookie ()
  assert-equal("a=b; HttpOnly; SameSite=Lax", format-cookie("a", "b"));
  assert-equal("a=; Path=/; Domain=example.com; Max-Age=0; Secure; SameSite=None",
               format-cookie("a", "", path: "/", domain: "example.com", max-age: 0,
                             secure?: #t, http-only?: #f, same-site: #"none"));
  assert-equal("a=b; Expires=Sun, 06 Nov 1994 08:49:37 GMT",
               format-cookie("a", "b", http-only?: #f, same-site: #f,
                             expires: compose-time(1994, $november, 6, 8, 49, 37, 0)));
  for (value in #("a b", "a;b", "a,b", "a\"", "a\\b", "a\r\nb", "a\<e9>"))
    assert-signals(<http-error>, format-cookie("a", value),
                   "cookie value %= is an error", value);
  end;
  for (name in #("", "a b", "a=b", "a;b"))
    assert-signals(<http-error>, format-cookie(name, "a"),
                   "cookie name %= is an error", name);
  end;
  assert-signals(<http-error>, format-cookie("a", "b", path: "/; Secure"),
                 "path with a semicolon is an error");
  assert-signals(<http-error>, format-cookie("a", "b", same-site: #"none"),
                 "SameSite=None without Secure is an error");
end test;
