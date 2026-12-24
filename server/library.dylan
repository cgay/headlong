Module: dylan-user

define library http-server
  use c-ffi;
  use collections;
  use common-dylan;
  use http-shared;
  use io;
  use sockets;
  use strings;
  use time;

  export
    http-server,
    http-server-internals;      // For use by http-server-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-server.rst.
define module http-server
  use http-shared,
    import: { read-body-bytes },
    export: all;

  create
    <http-server>,
      http-server-ports,
    <http-server-error>,
    add-route,
    start-server,
    stop-server,
    wait-for-server,

    // Requests
    <request>,
      request-header,
      request-method,
      request-path,
      request-query,
      request-target,
    <incomplete-body-error>,

    // Responses
    <response>,
      response-header, response-header-setter,
      response-status, response-status-setter,
    send-response;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-server-internals
  use byte-vector,
    import: { copy-bytes };
  use c-ffi;
  use common-dylan;
  use format,
    import: { format-to-string };
  use http-shared;
  use sockets;
  use standard-io,
    import: { *standard-error* };
  use streams;
  use strings;
  use threads;
  use time;

  use http-server;

  export
    http-date,
    monotonic-milliseconds,
    parse-listener,
    put-integer, <byte-buffer>, %bytes, %count;
end module;
