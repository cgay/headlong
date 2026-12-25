Module: dylan-user

define library toml-test-suite
  use common-dylan;
  use dylan;
  use io;
  use strings;
  use testworks;
  use time;

  use toml;
end library;

define module toml-test-suite
  use common-dylan;
  use dylan-extensions,
    import: { decode-double-float };
  use format,
    import: { format-to-string };
  use streams,
    import: { <sequence-stream>, <string-stream>, <byte-vector> };
  use strings,
    import: { starts-with? };
  use testworks;
  use time;

  use toml;
  use toml-internals;
end module;
