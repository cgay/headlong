Module: dylan-user

define library http-client-test-suite
  use common-dylan;
  use http-server;
  use http-shared;
  use http-test-certificates;
  use http2;
  use io;
  use sockets;
  use system;
  use testworks;
  use tls-sockets;

  use http-client;
end library;

define module http-client-test-suite
  use common-dylan;
  use file-system,
    import: { file-exists?, with-open-file };
  use format,
    import: { format, format-to-string };
  use http-server;
  use http-shared;
  use http-test-certificates;
  use http2;
  use locators,
    import: { <file-locator>, file-locator };
  use operating-system,
    import: { environment-variable };
  use sockets;
  use streams;
  use testworks;
  use threads;
  use tls-sockets;

  use http-client;
  use http-client-internals;
end module;
