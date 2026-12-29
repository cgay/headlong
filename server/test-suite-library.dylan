Module: dylan-user

define library http-server-test-suite
  use common-dylan;
  use http-shared;
  use http-test-certificates;
  use http2;
  use io;
  use logging;
  use sockets;
  use strings;
  use system;
  use testworks;
  use time;
  use tls-sockets;

  use http-server;
end library;

define module http-server-test-suite
  use byte-vector,
    import: { copy-bytes };
  use common-dylan;
  use file-system,
    import: { create-symbolic-link, file-exists?, with-open-file };
  use format,
    import: { format, format-to-string };
  use http-shared;
  use http-test-certificates;
  use http2;
  use locators,
    import: { <file-locator>, file-locator, subdirectory-locator };
  use logging,
    import: { <log>, <stream-log-target>, target-stream };
  use operating-system,
    import: { environment-variable };
  use sockets;
  use streams;
  use strings,
    import: { ends-with?, find-substring, starts-with? };
  use testworks;
  use threads;
  use time;
  use tls-sockets;

  use http-server;
  use http-server-internals;
end module;
