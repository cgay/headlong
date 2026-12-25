Module: dylan-user

define library http-server-test-suite
  use common-dylan;
  use http-shared;
  use io;
  use sockets;
  use strings;
  use testworks;
  use time;

  use http-server;
end library;

define module http-server-test-suite
  use byte-vector,
    import: { copy-bytes };
  use common-dylan;
  use format,
    import: { format, format-to-string };
  use http-shared;
  use sockets;
  use streams;
  use strings,
    import: { ends-with?, starts-with? };
  use testworks;
  use threads;
  use time;

  use http-server;
  use http-server-internals;
end module;
