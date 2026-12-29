Module: dylan-user

define library headlong-app-test-suite
  use common-dylan;
  use http-client;
  use http-server;
  use http-shared;
  use io;
  use logging;
  use strings;
  use system;
  use testworks;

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
  use locators,
    import: { <file-locator>, file-locator, locator-directory, merge-locators };
  use logging,
    import: { $info-level, $warn-level };
  use standard-io,
    import: { *standard-error*, *standard-output* };
  use streams,
    import: { <byte-string-stream>, stream-contents, write };
  use strings,
    import: { find-substring, starts-with? };
  use testworks;
  use threads,
    import: { dynamic-bind };

  use headlong-app;
  use headlong-app-internals;
end module;
