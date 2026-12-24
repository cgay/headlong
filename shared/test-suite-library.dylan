Module: dylan-user

define library http-shared-test-suite
  use common-dylan;
  use testworks;

  use http-shared;
end library;

define module http-shared-test-suite
  use common-dylan;
  use testworks;

  use http-shared;
  use http-shared-internals;
end module;
