Module: dylan-user

define library toml
  use common-dylan;
  use io;
  use strings;
  use time;

  export
    toml,
    toml-internals;      // For use by toml-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/toml.rst.
define module toml
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module toml-internals
  use common-dylan;
  use streams;
  use strings;
  use time;

  use toml;
end module;
