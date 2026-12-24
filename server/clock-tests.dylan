Module: http-server-test-suite


define test test-http-date ()
  // The example in RFC 9110, section 5.6.7.
  assert-equal("Sun, 06 Nov 1994 08:49:37 GMT",
               http-date(compose-time(1994, $november, 6, 8, 49, 37, 0)));
end test;

define test test-monotonic-milliseconds ()
  let start = monotonic-milliseconds();
  sleep(0.05);
  let elapsed = monotonic-milliseconds() - start;
  assert-true(elapsed >= 49 & elapsed < 5000, "%d ms elapsed in a sleep of 50", elapsed);
end test;
