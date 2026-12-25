Module: toml-test-suite


// Parse the text of a value.
define function parse-one (text :: <string>) => (value :: <object>)
  parse-toml(concatenate("a = ", text))["a"]
end function;

define test test-strings ()
  for (item in list(#("''", ""),
                    #("\"\"", ""),
                    #("'a\\n\"'", "a\\n\""),
                    #("\"a'\\\"\\\\\\b\\e\\f\\n\\r\\t\"", "a'\"\\\b\e\f\n\r\t"),
                    #("\"\\x41\\xe9\\u20ac\\U0001F600\"",
                      "A\<c3>\<a9>\<e2>\<82>\<ac>\<f0>\<9f>\<98>\<80>"),
                    #("\"\<e2>\<82>\<ac>\t\"", "\<e2>\<82>\<ac>\t"),
                    #("\"\"\"\"\"\"", ""),
                    #("\"\"\"\r\na\r\nb\n\"\"\"", "a\nb\n"),
                    #("\"\"\"a \\  \n\n  \t b\\\r\n\"\"\"", "a b"),
                    #("\"\"\"\"a\"\"b\"\"\"\"\"", "\"a\"\"b\"\""),
                    #("\"\"\"\\\"\"\"\\\"\"\"\"", "\"\"\"\""),
                    #("'''\na\\\n''b'''''", "a\\\n''b''")))
    assert-equal(item[1], parse-one(item[0]), "string %s", item[0]);
  end;
  for (text in #("'", "\"", "'a\n'", "\"a\n\"", "\"\\a\"", "\"\\x4\"", "\"\\xg0\"", "\"\\uD800\"",
                 "\"\\U00110000\"", "\"\<01>\"", "'\<7f>'", "'\r'", "'''\r'''", "'''a", "'''a''",
                 "''''''a", "\"\"\"\\ a\"\"\"", "'a' 'b'", "\"\<ff>\""))
    assert-signals(<toml-error>, parse-one(text), "string %= is an error", text);
  end;
end test;

define test test-arrays ()
  assert-equal(#[], parse-one("[]"));
  assert-equal(#[1, "a", #t, #[2, #[]]], parse-one("[1, 'a', true, [2, []]]"));
  assert-equal(#[1, 2], parse-one("[ # comment\n\r\n 1 # comment\n , 2\n,\n]"));
  assert-equal(1, parse-one("[{b = 1}]")[0]["b"]);
  for (text in #("[", "[1", "[1,", "[,]", "[1,,2]", "[1 2]", "[1]]", "{", "{b}", "{b=1", "{,}",
                 "{b=1 c=2}", "{b=1,,c=2}", "{b=}", "{b\n=1}"))
    assert-signals(<toml-error>, parse-one(text), "%= is an error", text);
  end;
end test;

define test test-booleans ()
  assert-equal(#t, parse-one("true"));
  assert-equal(#f, parse-one("false"));
  for (text in #("True", "truex", "t", ""))
    assert-signals(<toml-error>, parse-one(text), "%= is an error", text);
  end;
end test;

define test test-nesting-limit ()
  local method nested (depth)
          concatenate(make(<string>, size: depth, fill: '['),
                      make(<string>, size: depth, fill: ']'))
        end;
  assert-true(parse-one(nested(200)));
  assert-signals(<toml-error>, parse-one(nested(201)), "too much nesting is an error");
end test;

define test test-sources ()
  let text = "a = '\<c3>\<a9>'";
  for (source in list(text,
                      make(<string-stream>, contents: text),
                      make(<sequence-stream>,
                           contents: map-as(<byte-vector>, curry(as, <integer>), text)),
                      // With a byte order mark
                      concatenate("\<ef>\<bb>\<bf>", text)))
    assert-equal("\<c3>\<a9>", parse-toml(source)["a"]);
  end;
  assert-equal(0, parse-toml("").size);
end test;

define test test-invalid-utf-8 ()
  for (bytes in #("\<80>", "\<c0>\<80>", "\<c1>\<bf>", "\<c3>", "\<c3>a", "\<e0>\<9f>\<bf>",
                  "\<ed>\<a0>\<80>", "\<e2>\<82>", "\<f0>\<8f>\<bf>\<bf>", "\<f4>\<90>\<80>\<80>",
                  "\<f5>\<80>\<80>\<80>", "\<f0>\<9f>\<98>"))
    let err = block ()
                parse-toml(concatenate("a = 1\n# \<c3>\<a9>", bytes));
                #f
              exception (err :: <toml-error>)
                err
              end;
    assert-true(err, "%= is an error", bytes);
    assert-equal(2, err.toml-error-line);
    assert-equal(4, err.toml-error-column);
  end;
  for (bytes in #("\<c2>\<80>", "\<e0>\<a0>\<80>", "\<ed>\<9f>\<bf>", "\<ee>\<80>\<80>",
                  "\<f0>\<90>\<80>\<80>", "\<f4>\<8f>\<bf>\<bf>"))
    assert-equal(bytes, parse-one(concatenate("'", bytes, "'")));
  end;
end test;

define test test-error-messages ()
  for (item in #(#("a = 1 b", "line 1, column 7: expected the end of the line but found 'b'"),
                 #("\n= 1", "line 2, column 1: expected a key but found '='"),
                 #("a.", "line 1, column 3: expected a key but found the end of the document"),
                 #("a", "line 1, column 2: expected '=' but found the end of the document"),
                 #("a\n", "line 1, column 2: expected '=' but found the end of the line"),
                 #("a =", "line 1, column 4: expected a value but found the end of the document"),
                 #("[a", "line 1, column 3: expected ']' but found the end of the document"),
                 #("[[a]", "line 1, column 4: expected ']]' but found ']'"),
                 #("a = 1x", "line 1, column 5: invalid value: 1x"),
                 #("a = 25:00", "line 1, column 5: hour is out of range: 25:00"),
                 #("a = 1\r", "line 1, column 6: expected the end of the line but found a carriage"
                     " return"),
                 #("a = 1\n\na = 2", "line 3, column 1: \"a\" is already defined on line 1"),
                 #("a = '''\n\n", "line 1, column 5: this string has no closing quotes"),
                 #("# \<00>", "line 1, column 3: control characters are not allowed in comments")))
    let message = block ()
                    parse-toml(item[0]);
                    #f
                  exception (err :: <toml-error>)
                    format-to-string("%s", err)
                  end;
    assert-equal(item[1], message);
  end;
end test;

// Any part of a document either is valid or signals the right kind of error.
define test test-truncated-documents ()
  let text = "a.'b' = [1, 2.5e1, {c = \"\\u00e9\"},]\n"
             "d = 1979-05-27 07:32:00.5-07:00 # \<c3>\<a9>\n"
             "[[e.\"f\"]]\r\n"
             "g = \"\"\"\nh\\\n \"\"\"\n"
             "i = '''j'''\n";
  assert-equal(3, parse-toml(text).size);
  for (epos from 0 to text.size)
    for (bpos from 0 below min(epos, 60))
      block ()
        parse-toml(copy-sequence(text, start: bpos, end: epos));
      exception (<toml-error>)
        #f
      end;
    end;
  end;
end test;
