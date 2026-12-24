Module: dylan-user

define library http-client
  use common-dylan;
  use http-shared;
  use io;
  use sockets;

  export
    http-client,
    http-client-internals;      // For use by http-client-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-client.rst.
define module http-client
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-client-internals
  use common-dylan;
  use http-shared;
  use sockets;
  use streams;

  use http-client;
end module;
