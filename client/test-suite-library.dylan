Module: dylan-user

define library http-client-test-suite
  use common-dylan;
  use testworks;

  use http-client;
end library;

define module http-client-test-suite
  use common-dylan;
  use testworks;

  use http-client;
  use http-client-internals;
end module;
