Module: dylan-user

define library headlong
  use common-dylan;
  use io;

  use http-server;
  use toml;
end library;

define module headlong
  use common-dylan;
  use format-out;

  use http-server;
  use toml;
end module;
