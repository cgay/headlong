Module: dylan-user

define library toml
  use common-dylan;
  use dylan;
  use io;
  use strings;
  use time;

  export
    toml,
    toml-internals;      // For use by toml-test-suite only.
end library;

// The public API. Every name created here must be documented in doc/source/toml.rst.
define module toml
  create
    parse-toml,
    <toml-error>,
      toml-error-column,
      toml-error-line,
    <toml-positions>,
      toml-key-position,

    <local-date>,
      local-date-day,
      local-date-month,
      local-date-year,
    <local-date-time>,
      local-date-time-date,
      local-date-time-time,
    <local-time>,
      local-time-hour,
      local-time-microsecond,
      local-time-minute,
      local-time-second;
end module;

// The implementation. Names exported from here are only for use by the test suite.
define module toml-internals
  use common-dylan;
  use dylan-extensions,
    import: { encode-double-float };
  use format;
  use machine-words,
    import: { <machine-word> };
  use print,
    import: { print-object, printing-object, *print-escape?* };
  use streams;
  use strings;
  use time;

  use toml;

  export
    $infinity,
    $negative-infinity,
    parse-toml-float,
    parse-toml-integer,
    parse-toml-time;
end module;
