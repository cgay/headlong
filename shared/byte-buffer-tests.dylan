Module: http-shared-test-suite


define test test-put-integer ()
  for (item in #(#(0, 10, "0"), #(9, 10, "9"), #(10, 10, "10"), #(1234567890, 10, "1234567890"),
                 #(0, 16, "0"), #(15, 16, "f"), #(16, 16, "10"), #(48879, 16, "beef")))
    let (n, radix, expected) = apply(values, item);
    let buffer = make(<byte-buffer>);
    put-integer(buffer, n, radix);
    assert-equal(expected, byte-buffer-string(buffer), "%d in base %d", n, radix);
  end;
end test;
