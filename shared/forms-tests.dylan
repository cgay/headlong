Module: http-shared-test-suite


define test test-parse-urlencoded-form ()
  for (item in #(#("", ""), #("a=b", "a=b,"), #("a=b&c=d&a=e", "a=b,c=d,a=e,"),
                 #("a", "a=,"), #("a=", "a=,"), #("=b", "=b,"), #("a=b=c", "a=b=c,"),
                 #("&&a=b&", "a=b,"), #("a+b=c%26d%3D+", "a b=c&d= ,")))
    assert-equal(item[1], describe-parameters(parse-urlencoded-form(item[0])), "%=", item[0]);
  end;
  assert-signals(<http-value-error>, parse-urlencoded-form("a=%zz"),
                 "invalid escape in a form is an error");
end test;

define test test-format-urlencoded-form ()
  let parameters = make(<parameters>);
  assert-equal("", format-urlencoded-form(parameters));
  add-parameter(parameters, "a b", "c&d=e+f");
  add-parameter(parameters, "", "%");
  add-parameter(parameters, "a b", "\<c3>\<a9>");
  let string = format-urlencoded-form(parameters);
  assert-equal("a%20b=c%26d%3De%2Bf&=%25&a%20b=%C3%A9", string);
  assert-equal(describe-parameters(parameters),
               describe-parameters(parse-urlencoded-form(string)));
end test;

// A message whose body arrives in pieces of a given size.
define class <test-message> (<object>)
  constant slot test-message-body :: <byte-vector>, required-init-keyword: body:;
  constant slot test-message-piece-size :: <integer>, required-init-keyword: piece-size:;
  slot test-message-bpos :: <integer> = 0;
end class;

define method read-body-bytes
    (message :: <test-message>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  let body = message.test-message-body;
  let bpos = message.test-message-bpos;
  let epos = min(bpos + message.test-message-piece-size, body.size);
  message.test-message-bpos := epos;
  // A copy, to detect any use of an earlier piece.
  let piece = make(<byte-vector>, size: epos - bpos + 2, fill: 0);
  copy-bytes(piece, 1, body, bpos, epos - bpos);
  values(piece, 1, epos - bpos + 1)
end method;

define constant $form-content-type = "multipart/form-data; boundary=\"AaB\"";

define function form-reader
    (body :: <string>, piece-size :: <integer>) => (reader :: <multipart-reader>)
  let bytes = make(<byte-vector>, size: body.size);
  copy-bytes(bytes, 0, as(<byte-string>, body), 0, body.size);
  make-multipart-reader(make(<test-message>, body: bytes, piece-size: piece-size),
                        $form-content-type)
end function;

define function part-contents (part :: <form-part>) => (contents :: <string>)
  let pieces = make(<stretchy-vector>);
  iterate loop ()
    let (data, bpos, epos) = read-body-bytes(part);
    if (bpos < epos)
      let piece = make(<byte-string>, size: epos - bpos);
      copy-bytes(piece, 0, data, bpos, epos - bpos);
      add!(pieces, piece);
      loop();
    end;
  end;
  apply(concatenate, "", pieces)
end function;

// Return a list of the name, file name, type and contents of each part.
define function parse-parts
    (body :: <string>, piece-size :: <integer>) => (parts :: <sequence>)
  let reader = form-reader(body, piece-size);
  let parts = make(<stretchy-vector>);
  iterate loop ()
    let part = next-form-part(reader);
    if (part)
      add!(parts, list(part.form-part-name, part.form-part-filename,
                       part.form-part-content-type, part.part-contents));
      loop();
    end;
  end;
  as(<list>, parts)
end function;

define constant $form-body
  = lines("preamble", "--AaB",
          "Content-Disposition: form-data; name=\"a\"", "",
          "one\r\n--Aa\r\n\r--AaB", "--AaB  ",
          "content-disposition: Form-Data; name=b; filename=\"c \\\"d.txt\"",
          "Content-Type: text/x", "",
          "", "--AaB",
          "Content-Disposition: form-data; name=\"\"", "",
          "\r\n", "--AaB--", "epilogue", "--AaB");

define test test-multipart-form ()
  let expected = list(list("a", #f, "text/plain", "one\r\n--Aa\r\n\r--AaB"),
                      list("b", "c \"d.txt", "text/x", ""),
                      list("", #f, "text/plain", "\r\n"));
  for (piece-size from 1 to $form-body.size)
    assert-equal(expected, parse-parts($form-body, piece-size),
                 "in pieces of %d bytes", piece-size);
  end;
  assert-equal(#(), parse-parts(lines("--AaB--"), 100), "form with no parts");
end test;

define test test-multipart-large-part ()
  let contents = make(<byte-string>, size: 100000);
  for (i from 0 below contents.size)
    contents[i] := "\r\n-AaB."[modulo(i * i + floor/(i, 5), 7)];
  end;
  let body = lines("--AaB", "Content-Disposition: form-data; name=a", "", contents, "--AaB--");
  for (piece-size in #(1000, 16384, 1000000))
    let parts = parse-parts(body, piece-size);
    assert-equal(1, parts.size);
    assert-true(contents = parts[0][3], "contents in pieces of %d bytes", piece-size);
  end;
end test;

define test test-multipart-skip-part ()
  let reader = form-reader($form-body, 10);
  let first = next-form-part(reader);
  let second = next-form-part(reader);
  assert-equal("b", second.form-part-name);
  assert-signals(<http-error>, read-body-bytes(first), "reading an earlier part is an error");
  assert-equal("", next-form-part(reader).form-part-name);
  assert-false(next-form-part(reader));
  assert-false(next-form-part(reader));
end test;

define test test-invalid-multipart ()
  let disposition = "Content-Disposition: form-data; name=a";
  for (item in list(list("empty body", ""),
                    list("no delimiter", "abc"),
                    list("missing end", lines("--AaB", disposition, "", "a")),
                    list("missing headers", lines("--AaB")),
                    list("no name", lines("--AaB", "", "a", "--AaB--")),
                    list("wrong disposition",
                         lines("--AaB", "Content-Disposition: file; name=a", "", "a", "--AaB--")),
                    list("longer delimiter", lines("--AaBc", disposition, "", "a", "--AaB--")),
                    list("invalid header", lines("--AaB", "a b", "", "a", "--AaB--")),
                    list("large headers",
                         lines("--AaB", disposition,
                               concatenate("A: ", make(<byte-string>, size: 20000, fill: 'a')),
                               "", "a", "--AaB--"))))
    assert-signals(<http-value-error>, parse-parts(item[1], 1000),
                   "%s in a multipart body is an error", item[0]);
  end;
  for (content-type in list("multipart/form-data", "multipart/form-data; boundary=",
                            concatenate("multipart/form-data; boundary=",
                                        make(<byte-string>, size: 71, fill: 'a'))))
    assert-signals(<http-value-error>, make-multipart-reader(#f, content-type),
                   "invalid boundary in %= is an error", content-type);
  end;
end test;
