Module: dylan-user

define library http-shared
  use common-dylan;
  use io;
  use sockets;
  use strings;
  use time;
  use uncommon-dylan;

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
    <http-value-error>,

    // Status codes
    $status-continue,
    $status-switching-protocols,
    $status-processing,
    $status-early-hints,
    $status-ok,
    $status-created,
    $status-accepted,
    $status-non-authoritative-information,
    $status-no-content,
    $status-reset-content,
    $status-partial-content,
    $status-multi-status,
    $status-already-reported,
    $status-im-used,
    $status-multiple-choices,
    $status-moved-permanently,
    $status-found,
    $status-see-other,
    $status-not-modified,
    $status-use-proxy,
    $status-temporary-redirect,
    $status-permanent-redirect,
    $status-bad-request,
    $status-unauthorized,
    $status-payment-required,
    $status-forbidden,
    $status-not-found,
    $status-method-not-allowed,
    $status-not-acceptable,
    $status-proxy-authentication-required,
    $status-request-timeout,
    $status-conflict,
    $status-gone,
    $status-length-required,
    $status-precondition-failed,
    $status-content-too-large,
    $status-uri-too-long,
    $status-unsupported-media-type,
    $status-range-not-satisfiable,
    $status-expectation-failed,
    $status-misdirected-request,
    $status-unprocessable-content,
    $status-locked,
    $status-failed-dependency,
    $status-too-early,
    $status-upgrade-required,
    $status-precondition-required,
    $status-too-many-requests,
    $status-request-header-fields-too-large,
    $status-unavailable-for-legal-reasons,
    $status-internal-server-error,
    $status-not-implemented,
    $status-bad-gateway,
    $status-service-unavailable,
    $status-gateway-timeout,
    $status-http-version-not-supported,
    $status-variant-also-negotiates,
    $status-insufficient-storage,
    $status-loop-detected,
    $status-network-authentication-required,
    status-reason,

    // Limits
    <http-limits>,
      http-limits-body-bytes,
      http-limits-head-bytes,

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
    copy-header-fields,
    find-header-field,
    header-field-name,
    header-field-value,
    header-has-token?,
    header-value,
    header-values,
    valid-header-name?,
    valid-header-value?,

    // Bodies
    request-body-framing,
    response-body-framing,
    <chunked-decoder>,
      chunked-decoder-finished?,
      chunked-decoder-trailers,
    decode-chunked,
    read-body-bytes,

    // Percent-encoding
    percent-decode,
    percent-encode,

    // Values of particular header fields
    best-media-type,
    etag-matches?,
    http-date,
    media-type-quality,
    parse-byte-range,
    parse-http-date,
    parse-parameterized-value,
    token-character?,

    // Named strings
    <parameters>,
    add-parameter,
    do-parameters,
    parameter-value,
    parameter-values,

    // Cookies
    format-cookie,
    parse-cookies,

    // Forms
    format-urlencoded-form,
    parse-urlencoded-form,
    <multipart-reader>,
    make-multipart-reader,
    next-form-part,
    <form-part>,
      form-part-content-type,
      form-part-filename,
      form-part-name,

    // Assembling messages
    <byte-buffer>,
      byte-buffer-bytes,
      byte-buffer-count, byte-buffer-count-setter,
      byte-buffer-string,
    put-byte,
    put-bytes,
    put-integer,
    put-string,

    // Threads
    wait-with-timeout;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-shared-internals
  use byte-vector,
    import: { <byte>, copy-bytes };
  use common-dylan;
  use streams,
    import: { <byte-character>, with-output-to-string };
  use sockets,
    import: { <bytes> };
  use strings,
    import: { decimal-digit?, starts-with?, string-equal-ic?, strip };
  use threads;
  use time;
  use uncommon-utils,
    import: { enum-definer };

  use http-shared;

  export
    $field-names,
    find-field-id,
    full-year,
    intern-method,
    parse-quality;
end module;
