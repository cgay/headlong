Module: dylan-user

define library toml-test-suite
  use common-dylan;
  use testworks;

  use toml;
end library;

define module toml-test-suite
  use common-dylan;
  use testworks;

  use toml;
  use toml-internals;
end module;
