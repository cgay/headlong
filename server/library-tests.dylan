Module: http-server-test-suite

// Testworks reports failure for a suite that has no tests, so this shows only that the
// library can be built and loaded. Delete it when there are real tests.
define test test-library-loads ()
  assert-true(#t);
end test;
