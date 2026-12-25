Module: toml-test-suite


// Return the element of nested tables and arrays that `keys` leads to.
define function lookup (table :: <string-table>, #rest keys) => (value :: <object>)
  reduce(element, table, keys)
end function;

define test test-tables ()
  let table = parse-toml("top = 1\n"
                         "[a.b.c]\n"
                         "d.e = 2\n"
                         "d.f = 3\n"
                         "[a]\n"
                         "x = 4\n"
                         "b.y = 5\n"
                         "[ g . 'h' .\"i\" ] # comment\n"
                         "[a.b.c.d.g]\n"
                         "z = {j.k = 6, j.l = 7,\n # comment\n}\n");
  assert-equal(3, table.size);
  assert-equal(1, lookup(table, "top"));
  assert-equal(2, lookup(table, "a", "b", "c", "d", "e"));
  assert-equal(3, lookup(table, "a", "b", "c", "d", "f"));
  assert-equal(4, lookup(table, "a", "x"));
  assert-equal(5, lookup(table, "a", "b", "y"));
  assert-equal(0, lookup(table, "g", "h", "i").size);
  assert-equal(6, lookup(table, "a", "b", "c", "d", "g", "z", "j", "k"));
  assert-equal(7, lookup(table, "a", "b", "c", "d", "g", "z", "j", "l"));
end test;

define test test-table-arrays ()
  let table = parse-toml("[[a]]\n"
                         "b = 1\n"
                         "[a.c]\n"
                         "d = 2\n"
                         "[[a.e]]\n"
                         "[[a.e]]\n"
                         "f = 3\n"
                         "[[a]]\n"
                         "[a.c]\n"
                         "d = 4\n");
  assert-equal(2, lookup(table, "a").size);
  assert-equal(1, lookup(table, "a", 0, "b"));
  assert-equal(2, lookup(table, "a", 0, "c", "d"));
  assert-equal(2, lookup(table, "a", 0, "e").size);
  assert-equal(3, lookup(table, "a", 0, "e", 1, "f"));
  assert-equal(4, lookup(table, "a", 1, "c", "d"));
end test;

define test test-duplicate-keys ()
  // The error is always on the last line.
  for (lines in list(#("a = 1", "a = 2"),
                     #("a = 1", "'a' = 2"),
                     #("a = 1", "a.b = 2"),
                     #("a.b = 1", "a = 2"),
                     #("a.b = 1", "a.b.c = 2"),
                     #("a = {b = 1}", "a.c = 2"),
                     #("a = {b.c = 1}", "[a.b.d]"),
                     #("a = {b = 1}", "[a]"),
                     #("a = {b = 1, b = 2}"),
                     #("a = {b = 1, b.c = 2}"),
                     #("a = {b = {c = 1}, b.d = 2}"),
                     #("[a]", "[a]"),
                     #("[a]", "[b]", "[a]"),
                     #("[a]", "b = 1", "[a.b]"),
                     #("a.b = 1", "[a]"),
                     #("[a.b]", "[a]", "b.c = 1"),
                     #("[a.b.c]", "[a]", "b.c.d = 1"),
                     #("[a]", "[[a]]"),
                     #("[a.b]", "[[a]]"),
                     #("[[a]]", "[a]"),
                     #("a = []", "[[a]]"),
                     #("a = [{b = 1}]", "[a.c]"),
                     #("[[a]]", "b = 1", "[a.b]"),
                     #("[[a.b]]", "[a]", "b.c = 1")))
    let text = join(lines, "\n");
    let err = block ()
                parse-toml(text);
                #f
              exception (err :: <toml-error>)
                err
              end;
    assert-true(err, "%= defines something twice", text);
    assert-equal(lines.size, err.toml-error-line, "line of the error in %=", text);
  end;
end test;

define test test-key-position ()
  let (table, positions)
    = parse-toml("a = 1\n"
                 "[b.c]\n"
                 "  d.e = {f = 1,\n g = 2}\n"
                 "[[h]]\n"
                 "'\<c3>\<a9>' = 'x'\n");
  local method check-position (line, column, table, key)
          let (actual-line, actual-column) = toml-key-position(positions, table, key);
          assert-equal(line, actual-line, "line of %s", key);
          assert-equal(column, actual-column, "column of %s", key);
        end;
  check-position(1, 1, table, "a");
  check-position(2, 2, table, "b");
  check-position(2, 4, lookup(table, "b"), "c");
  check-position(3, 3, lookup(table, "b", "c"), "d");
  check-position(3, 5, lookup(table, "b", "c", "d"), "e");
  check-position(3, 10, lookup(table, "b", "c", "d", "e"), "f");
  check-position(4, 2, lookup(table, "b", "c", "d", "e"), "g");
  check-position(5, 3, table, "h");
  check-position(6, 1, lookup(table, "h", 0), "\<c3>\<a9>");
  check-position(#f, #f, table, "x");
  check-position(#f, #f, make(<string-table>), "a");
end test;
