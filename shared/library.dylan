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
    header-has-token?,
    header-value,
    header-values,

    // Bodies
    request-body-framing,
    response-body-framing,
    <chunked-decoder>,
      chunked-decoder-finished?,
      chunked-decoder-trailers,
    decode-chunked,
    read-body-bytes;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-shared-internals
  use byte-vector,
    import: { <byte>, copy-bytes };
  use common-dylan;
  use uncommon-utils,
    import: { enum-definer };

  use http-shared;

  export
    $field-names,
    find-field-id,
    intern-method;
end module;
