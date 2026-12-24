Module: dylan-user

define library http-server
  use common-dylan;
  use http-shared;
  use io;
  use sockets;

  export
    http-server,
    http-server-internals;      // For use by http-server-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/http-server.rst.
define module http-server
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-server-internals
  use common-dylan;
  use http-shared;
  use sockets;
  use streams;

  use http-server;
end module;
