Module: dylan-user

define library http-client-test-suite
  use common-dylan;
  use http-server;
  use http-shared;
  use io;
  use sockets;
  use system;
  use testworks;

  use http-client;
end library;

define module http-client-test-suite
  use common-dylan;
  use file-system,
    import: { with-open-file };
  use format,
    import: { format, format-to-string };
  use http-server;
  use http-shared;
  use sockets;
  use streams;
  use testworks;
  use threads;

  use http-client;
  use http-client-internals;
end module;
