Module: dylan-user

define library http2-test-suite
  use common-dylan;
  use http-shared;
  use sockets;
  use testworks;

  use http2;
end library;

define module http2-test-suite
  use common-dylan;
  use http-shared,
    import: { <byte-buffer>, byte-buffer-bytes, byte-buffer-count, byte-buffer-count-setter,
              put-byte, put-bytes, put-string };
  use simple-format,
    import: { format-to-string };
  use simple-random;
  use sockets,
    import: { <socket-timeout-error> };
  use testworks;
  use threads;

  use http2;
  use http2-internals;
end module;
