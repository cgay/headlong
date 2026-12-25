Module: dylan-user

define library toml-decoder
  use common-dylan;
  use dylan;
  use io;
  use system;
  use time;

  use toml;
end library;

define module toml-decoder
  use common-dylan;
  use dylan-extensions,
    import: { decode-double-float };
  use format;
  use operating-system,
    import: { exit-application };
  use standard-io;
  use streams;
  use time,
    import: { <time> };

  use toml;
end module;
