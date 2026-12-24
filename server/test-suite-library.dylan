Module: dylan-user

define library http-server-test-suite
  use common-dylan;
  use testworks;

  use http-server;
end library;

define module http-server-test-suite
  use common-dylan;
  use testworks;

  use http-server;
  use http-server-internals;
end module;
