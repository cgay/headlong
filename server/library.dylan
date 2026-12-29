Module: dylan-user

define library http-server
  use c-ffi;
  use collections;
  use common-dylan;
  use http-shared;
  use http2;
  use io;
  use logging;
  use sockets;
  use strings;
  use system;
  use time;
  use tls-sockets;

  export
    http-server,
    http-server-internals;      // For use by http-server-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-server.rst.
define module http-server
  use http-shared,
    import: { <form-part>,
                form-part-content-type,
                form-part-filename,
                form-part-name,
              <parameters>,
                do-parameters,
                parameter-value,
                parameter-values,
              read-body-bytes },
    export: all;

  create
    <http-server>,
      http-server-ports,
    <http-server-error>,
    start-server,
    stop-server,
    <tls-listener>,
    wait-for-server,

    // Routes
    <router>,
    <virtual-host>,
    add-route,
    add-virtual-host,
    route-url,

    // Resources
    <resource>,
    respond-to-delete,
    respond-to-get,
    respond-to-head,
    respond-to-options,
    respond-to-patch,
    respond-to-post,
    respond-to-put,
    respond-to-query,

    // Requests
    <request>,
      request-client-address,
      request-cookies,
      request-header,
      request-host,
      request-method,
      request-path,
      request-query,
      request-query-parameters,
      request-secure?,
      request-target,
    <http-status-error>,
      http-status-error-status,
    http-status-error,
    <incomplete-body-error>,

    // Forms
    do-form-parts,
    <form-file>,
      form-file-content-type,
      form-file-contents,
      form-file-filename,
      form-file-name,
    request-form,

    // Responses
    <response>,
      response-header, response-header-setter,
      response-status, response-status-setter,
    add-response-cookie,
    add-response-header,
    send-redirect,
    send-response,

    // Files
    <static-files>,
    send-file,

    // Logging
    <access-log>;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-server-internals
  use byte-storage,
    import: { byte-storage-address, \with-object-byte-storage };
  use byte-vector,
    import: { <byte>, copy-bytes };
  use c-ffi;
  use common-dylan;
  use date,
    import: { date-day, date-hours, date-microseconds, date-minutes, date-month, date-seconds,
              date-time-zone-offset, date-year };
  use file-system,
    import: { <file-stream>, <file-system-error>, do-directory, file-property, file-type,
              resolve-file, with-open-file };
  use format,
    import: { format-to-string };
  use http-shared;
  use http2;
  use locators,
    import: { <file-locator>, <locator> };
  use logging,
    import: { $debug-level, $error-level, *log*, <log>, <log-level>, log-message };
  use sockets;
  use streams;
  use strings;
  use threads;
  use time;
  use tls-sockets;

  use http-server;

  export
    $shard-byte-limit,
    content-type-for-file,
    html-escape,
    log-date,
    monotonic-milliseconds,
    parse-listener,
    put-escaped;
end module;
