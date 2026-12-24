Module: dylan-user

define library http-shared
  use common-dylan;
  use io;
  use sockets;
  use strings;
  use time;

  export
    http-shared,
    http-shared-internals;      // For use by http-shared-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-shared.rst.
define module http-shared
  create
    // Errors
    <http-error>,
    <http-parse-error>,
      http-parse-error-status,

    // Limits
    <http-limits>,

    // Message heads
    <message-head>,
      message-head-fields,
      message-head-minor-version,
    <request-head>,
      request-head-method,
      request-head-target,
      request-head-target-form,
    <response-head>,
      response-head-reason,
      response-head-status,
    parse-head,

    // Header fields
    <header-fields>,
    find-header-field,
    header-field-name,
    header-field-value,
    header-value,
    header-values,

    // Bodies
    request-body-framing,
    response-body-framing,
    <chunked-decoder>,
      chunked-decoder-finished?,
      chunked-decoder-trailers,
    decode-chunked;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-shared-internals
  use byte-vector,
    import: { <byte>, copy-bytes };
  use common-dylan;

  use http-shared;

  export
    $field-names,
    find-field-id,
    intern-method;
end module;
