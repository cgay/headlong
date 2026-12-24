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
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module http-shared-internals
  use common-dylan;
  use sockets;
  use streams;
  use strings;
  use time;

  use http-shared;
end module;
