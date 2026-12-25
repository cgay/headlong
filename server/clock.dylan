Module: http-server-internals
Synopsis: Elapsed time, and the value of the Date field


// Return the number of milliseconds since an arbitrary fixed point, unaffected by changes to
// the system clock.
define function monotonic-milliseconds () => (milliseconds :: <integer>)
  floor/(monotonic-nanoseconds(), 1000000)
end function;

define constant $http-date-format :: <time-format>
  = make(<time-format>, string: "{day}, {dd} {mon} {yyyy} {HH}:{MM}:{SS} GMT");

define function http-date (time :: <time>) => (date :: <byte-string>)
  as(<byte-string>,
     with-output-to-string (stream)
       format-time(stream, $http-date-format, time);
     end)
end function;

// A formatted date, and the time on the monotonic clock when it will be out of date. This is
// immutable, so that one thread can replace the current one while others use it.
define sealed class <cached-date> (<object>)
  constant slot %string :: <byte-string>,
    required-init-keyword: string:;
  constant slot %expiration :: <integer>,
    required-init-keyword: expiration:;
end class;

define variable *cached-date* :: <cached-date>
  = make(<cached-date>, string: "", expiration: 0);

// Return the value for a Date field. It's formatted only once a second. Several threads may do
// that at the same time, which is harmless, so there's no lock.
define function current-http-date () => (date :: <byte-string>)
  let cached = *cached-date*;
  let now = monotonic-milliseconds();
  if (now < cached.%expiration)
    cached.%string
  else
    let time = time-now();
    let (_, microseconds) = as-unix-time(time);
    let string = http-date(time);
    *cached-date* := make(<cached-date>,
                          string: string,
                          expiration: now + 1000 - floor/(microseconds, 1000));
    string
  end
end function;
