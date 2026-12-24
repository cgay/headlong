Module: http-shared-test-suite


define test test-intern-method ()
  local method intern (name)
          intern-method(bytes-at(name, 3), 3, 3 + name.size)
        end;
  for (name in #("GET", "HEAD", "POST", "PUT", "DELETE", "OPTIONS", "PATCH", "CONNECT",
                 "TRACE", "QUERY"))
    assert-equal(name, intern(name));
    assert-true(intern(name) == intern(name), "%s is not copied", name);
  end;
  assert-equal("PROPFIND", intern("PROPFIND"));
  assert-equal("get", intern("get"), "methods are case-sensitive");
  assert-equal("GETS", intern("GETS"));
end test;
