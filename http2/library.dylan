Module: dylan-user

define library http2
  use common-dylan;
  use http-shared;
  use io;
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
    start-header-block;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http2-internals
  use byte-vector,
    import: { <byte>, copy-bytes };
  use common-dylan;
  use http-shared;
  use streams,
    import: { <byte-character> };

  use http2;

  export
    $static-table,
    decode-huffman,
    decode-integer,
    huffman-size,
    put-hpack-integer,
    put-huffman;
end module;
