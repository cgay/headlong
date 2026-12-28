Module: http-client-test-suite


define test test-parse-url ()
  for (item in #(#("http://a", "http://a/", "a"),
                 #("HTTP://Example.COM/Path?Q=1#frag", "http://example.com/Path?Q=1",
                   "example.com"),
                 #("http://a:80/", "http://a/", "a"),
                 #("http://a:/b", "http://a/b", "a"),
                 #("http://a:8080", "http://a:8080/", "a:8080"),
                 #("http://a?b/c", "http://a/?b/c", "a"),
                 #("http://a#b", "http://a/", "a"),
                 #("https://a:443/b", "https://a/b", "a"),
                 #("https://a:80/b", "https://a:80/b", "a:80"),
                 #("http://[::1]:81/b", "http://[::1]:81/b", "[::1]:81"),
                 #("http://[2001:DB8::1]", "http://[2001:db8::1]/", "[2001:db8::1]"),
                 #("http://a/b:c@d//e", "http://a/b:c@d//e", "a")))
    let url = parse-url(item[0]);
    assert-equal(item[1], url-string(url));
    assert-equal(item[2], url-authority(url));
  end;
end test;

define test test-invalid-url ()
  for (string in #("", "a", "/a", "ftp://a/", "mailto:a", "http:", "http:/a", "http:a", "http://",
                   "http:///a", "http://:80/", "http://a:b/", "http://a:0/", "http://a:65536/",
                   "http://a:123456/", "http://user@a/", "http://user:password@a/", "http://::1/",
                   "http://[::1/", "http://[]/", "http://[a]/", "http://[::1]a/", "http://a b/",
                   "http://a/b c", "http://a/b\r\nHost: c", "http://a/\<e9>", "http://a%20b/"))
    assert-signals(<http-client-error>, parse-url(string), "URL %= is an error", string);
  end;
end test;

// The examples in RFC 3986, section 5.4, without fragments.
define test test-resolve-url ()
  let base = parse-url("http://a/b/c/d;p?q");
  for (item in #(#("g", "http://a/b/c/g"),
                 #("./g", "http://a/b/c/g"),
                 #("g/", "http://a/b/c/g/"),
                 #("/g", "http://a/g"),
                 #("//g", "http://g/"),
                 #("?y", "http://a/b/c/d;p?y"),
                 #("g?y", "http://a/b/c/g?y"),
                 #("#s", "http://a/b/c/d;p?q"),
                 #("g#s", "http://a/b/c/g"),
                 #("g?y#s", "http://a/b/c/g?y"),
                 #(";x", "http://a/b/c/;x"),
                 #("g;x?y#s", "http://a/b/c/g;x?y"),
                 #("", "http://a/b/c/d;p?q"),
                 #(".", "http://a/b/c/"),
                 #("./", "http://a/b/c/"),
                 #("..", "http://a/b/"),
                 #("../g", "http://a/b/g"),
                 #("../..", "http://a/"),
                 #("../../g", "http://a/g"),
                 #("../../../g", "http://a/g"),
                 #("/./g", "http://a/g"),
                 #("/../g", "http://a/g"),
                 #("g.", "http://a/b/c/g."),
                 #("..g", "http://a/b/c/..g"),
                 #("./../g", "http://a/b/g"),
                 #("./g/.", "http://a/b/c/g/"),
                 #("g/../h", "http://a/b/c/h"),
                 #("g;x=1/../y", "http://a/b/c/y"),
                 #("g?y/../x", "http://a/b/c/g?y/../x"),
                 #("https://h/i", "https://h/i"),
                 #("/x:y", "http://a/x:y"),
                 // Characters that should have been encoded
                 #("/a b\<c3>\<a9>\"%20", "http://a/a%20b%C3%A9%22%20")))
    assert-equal(item[1], url-string(resolve-url(base, item[0])), "reference %=", item[0]);
  end;
  assert-equal("http://a/b", url-string(resolve-url(parse-url("http://a"), "b")));
  assert-signals(<http-client-error>, resolve-url(base, "ftp://g"),
                 "redirect to another scheme is an error");
end test;
