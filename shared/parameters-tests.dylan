Module: http-shared-test-suite


define test test-parameters ()
  let parameters = make(<parameters>);
  assert-true(parameters.empty?);
  assert-false(parameter-value(parameters, "a"));
  add-parameter(parameters, "a", "1");
  add-parameter(parameters, "b", "2");
  add-parameter(parameters, "a", "3");
  assert-equal(3, parameters.size);
  assert-false(parameters.empty?);
  assert-equal("1", parameter-value(parameters, "a"));
  assert-equal(#["1", "3"], as(<vector>, parameter-values(parameters, "a")));
  assert-false(parameter-value(parameters, "A"), "names are case-sensitive");
  assert-true(empty?(parameter-values(parameters, "c")));
  assert-equal("a=1,b=2,a=3,", describe-parameters(parameters));
end test;

define function describe-parameters (parameters :: <parameters>) => (string :: <string>)
  let parts = make(<stretchy-vector>);
  do-parameters(method (name, value)
                  add!(parts, concatenate(name, "=", value, ","));
                end,
                parameters);
  apply(concatenate, "", parts)
end function;
