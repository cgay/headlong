Module: http-shared-internals
Synopsis: Waiting for other threads


// Like wait-for with a timeout, but may also return early. So call this in a loop, or where that
// does no harm. The notification's lock must be held.
//
// In Open Dylan 2026.2 about one in a million calls to wait-for signals an error, with the lock
// held, because the system doesn't accept the time at which it should end. That happens when it
// should end exactly at the start of a second (see compute_deadline in llvm-posix-threads.c).
define function wait-with-timeout (notification :: <notification>, timeout :: <real>) => ()
  block ()
    wait-for(notification, timeout: timeout);
  exception (err :: <error>, test: complement(rcurry(instance?, <not-owned-error>)))
    #f
  end;
end function;
