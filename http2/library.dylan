Module: dylan-user

define library http2
  use common-dylan;
  use http-shared;
  use io;
  use sockets;
  use time;
  use uncommon-dylan;

  export
    http2,
    http2-internals;            // For use by http2-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http2.rst.
define module http2
  create
    // Header compression
    <hpack-error>,
    <hpack-decoder>,
      hpack-decoder-table-size, hpack-decoder-table-size-setter,
    decode-header-block,
    <hpack-encoder>,
      hpack-encoder-table-size, hpack-encoder-table-size-setter,
    put-header-field,
    start-header-block,

    // Errors
    <http2-error>,
      http2-error-code,
    <http2-stream-error>,
      http2-stream-refused?,
    $http2-no-error,
    $http2-protocol-error,
    $http2-internal-error,
    $http2-flow-control-error,
    $http2-settings-timeout,
    $http2-stream-closed,
    $http2-frame-size-error,
    $http2-refused-stream,
    $http2-cancel,
    $http2-compression-error,
    $http2-connect-error,
    $http2-enhance-your-calm,
    $http2-inadequate-security,
    $http2-http-1-1-required,

    // Header fields
    valid-http2-field?,
    valid-http2-value?,

    // Sessions
    <http2-session>,
      http2-session-active-count,
      http2-session-closing?,
    close-session,
    end-session-input,
    fail-session,
    flush-session,
    process-session-input,
    session-output-waiting?,
    start-session,

    // Streams
    <http2-stream>,
      http2-stream-ended?,
      http2-stream-fields-received?,
      http2-stream-id,
      http2-stream-trailers,
    http2-stream-window,
    expect-stream-bytes,
    open-stream,
    read-stream,
    read-stream-fields,
    release-stream,
    reset-stream,
    stream-bytes-available?,
    write-stream;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http2-internals
  use byte-vector,
    import: { <byte>, copy-bytes };
  use common-dylan;
  use http-shared;
  use sockets,
    import: { <bytes>, <socket-timeout-error> };
  use streams,
    import: { <byte-character> };
  use threads;
  use time,
    import: { monotonic-nanoseconds };

  use http2;

  export
    $connection-window,
    $maximum-control-bytes,
    $static-table,
    $stream-window,
    decode-huffman,
    decode-integer,
    get-integer,
    huffman-size,
    put-frame-header,
    put-hpack-integer,
    put-huffman,
    put-uint,
    wake-stream,
    wake-streams;
end module;
