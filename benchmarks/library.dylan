Module: dylan-user

define library http-benchmark-server
  use c-ffi;
  use common-dylan;
  use http-server;
  use http-shared;
  use io;
  use system;
end library;

define module http-benchmark-server
  use c-ffi;
  use common-dylan;
  use format,
    import: { format };
  use format-out;
  use http-server;
  use http-shared;
  use operating-system,
    import: { application-arguments };
  use streams,
    import: { write };
end module;
