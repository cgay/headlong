Module: http-shared-test-suite


define test test-status-reason ()
  assert-equal("OK", status-reason($status-ok));
  assert-equal("Request Header Fields Too Large",
               status-reason($status-request-header-fields-too-large));
  assert-false(status-reason(299));
end test;
