Module: dylan-user

// Everything is in the headlong-app library, so that it can be tested.
define library headlong
  use common-dylan;
  use system;

  use headlong-app;
end library;

define module headlong
  use common-dylan;
  use operating-system,
    import: { exit-application };

  use headlong-app;
end module;
