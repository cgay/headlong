Module: dylan-user

define library http-shared-test-suite
  use common-dylan;
  use testworks;
  use time;

  use http-shared;
end library;

define module http-shared-test-suite
  use byte-vector,
    import: { copy-bytes };
  use common-dylan;
  use simple-format,
    import: { format-to-string };
  use simple-random;
  use testworks;
  use time;

  use http-shared;
  use http-shared-internals;
end module;
