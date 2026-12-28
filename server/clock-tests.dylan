Module: http-server-test-suite


define test test-log-date ()
  let time = compose-time(2000, $october, 10, 20, 55, 36, 0);
  assert-equal("10/Oct/2000:20:55:36 +0000", log-date(time, zone: $utc));
  assert-equal("10/Oct/2000:13:55:36 -0700",
               log-date(time, zone: make(<fixed-zone>, offset-seconds: -7 * 3600)));
end test;

define test test-monotonic-milliseconds ()
  let start = monotonic-milliseconds();
  sleep(0.05);
  let elapsed = monotonic-milliseconds() - start;
  assert-true(elapsed >= 49 & elapsed < 5000, "%d ms elapsed in a sleep of 50", elapsed);
end test;
