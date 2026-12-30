Module: dylan-user

define library http-client
  use common-dylan;
  use http-shared;
  use http2;
  use io;
  use sockets;
  use strings;
  use time;
  use tls-sockets;

  export
    http-client,
    http-client-internals;      // For use by http-client-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-client.rst.
define module http-client
  use http-shared,
    import: { <parameters>,
                add-parameter,
              read-body-bytes },
    export: all;

  create
    <http-client>,

    // Requests
    http-delete,
    http-get,
    http-head,
    http-patch,
    http-post,
    http-put,
    http-query,
    http-request,
    open-http-response,
    \with-http-response,

    // Responses
    <client-response>,
      client-response-body,
      client-response-header,
      client-response-headers,
      client-response-reason,
      client-response-status,
      client-response-text,
      client-response-trailers,
      client-response-url,

    // Errors
    <http-client-error>,
    <http-response-error>,
      http-response-error-response,
    <incomplete-response-error>,
    <too-many-redirects-error>;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-client-internals
  use byte-vector,
    import: { copy-bytes };
  use common-dylan;
  use http-shared;
  use http2;
  use sockets;
  use streams;
  use strings;
  use threads;
  use time,
    import: { monotonic-nanoseconds };
  use tls-sockets;

  use http-client;

  export
    <url>,
    client-connection-counts,
    parse-url,
    resolve-url,
    url-authority,
    url-origin,
    url-string;
end module;
