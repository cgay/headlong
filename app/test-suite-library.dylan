Module: dylan-user

define library headlong-app-test-suite
  use common-dylan;
  use http-client;
  use http-server;
  use http-shared;
  use http-test-certificates;
  use io;
  use logging;
  use sockets;
  use strings;
  use system;
  use testworks;
  use tls-sockets;

  use headlong-app;
end library;

define module headlong-app-test-suite
  use common-dylan;
  use file-system,
    import: { file-exists?, with-open-file };
  use format,
    import: { format-to-string };
  use http-client;
  use http-server,
    import: { http-server-ports };
  use http-shared,
    import: { $status-not-found, $status-ok };
  use http-test-certificates;
  use locators,
    import: { <file-locator>, file-locator, locator-directory, merge-locators };
  use logging,
    import: { $info-level, $warn-level };
  use sockets;
  use standard-io,
    import: { *standard-error*, *standard-output* };
  use streams,
    import: { <byte-string-stream>, force-output, read-to-end, stream-contents, write };
  use strings,
    import: { ends-with?, find-substring, starts-with? };
  use testworks;
  use threads,
    import: { dynamic-bind };
  use tls-sockets;

  use headlong-app;
  use headlong-app-internals;
end module;
