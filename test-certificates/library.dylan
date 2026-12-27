Module: dylan-user

// For use by the test suites of the other libraries.
define library http-test-certificates
  use common-dylan;
  use io;
  use system;

  export http-test-certificates;
end library;

define module http-test-certificates
  use common-dylan;
  use file-system,
    import: { with-open-file };
  use locators,
    import: { <directory-locator>, file-locator };
  use streams,
    import: { write };

  export
    write-test-certificates;
end module;
