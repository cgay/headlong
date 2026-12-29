Module: dylan-user

define library headlong-app
  use c-ffi;
  use command-line-parser;
  use common-dylan;
  use io;
  use logging;
  use strings;
  use system;
  use tls-sockets;

  use http-server;
  use http-shared;
  use toml;

  export
    headlong-app,
    headlong-app-internals;     // For use by headlong-app-test-suite only.
end library;

// This is only for the headlong program, so it isn't documented as a library.
define module headlong-app
  create
    run-headlong;
end module;

define module headlong-app-internals
  use c-ffi;
  use command-line-parser;
  use common-dylan;
  use file-system,
    import: { <file-system-error>, with-open-file };
  use format,
    import: { format, format-to-string };
  use http-server;
  use http-shared,
    import: { <http-limits> };
  use locators,
    import: { <directory-locator>, <file-locator>, <locator>, locator-directory,
              merge-locators };
  use logging,
    import: { *log*, <log>, <log-level>, $debug-level, $error-level, $info-level, $trace-level,
              $warn-level, log-info, log-level, log-level-setter };
  use standard-io,
    import: { *standard-error*, *standard-output* };
  use strings;
  use tls-sockets,
    import: { <tls-error>, <tls-server-context>, add-server-name };
  use toml;

  use headlong-app;

  export
    <config-error>,
    <config>,
      config-listeners,
      config-log-level,
    load-config,
    make-server;
end module;
