Module: http-server-internals
Synopsis: Elapsed time, and the current time in the formats that are used often


// Return the number of milliseconds since an arbitrary fixed point, unaffected by changes to
// the system clock.
define function monotonic-milliseconds () => (milliseconds :: <integer>)
  floor/(monotonic-nanoseconds(), 1000000)
end function;

// A formatted date, and the time on the monotonic clock when it will be out of date. This is
// immutable, so that one thread can replace the current one while others use it.
define sealed class <cached-date> (<object>)
  constant slot %string :: <byte-string>,
    required-init-keyword: string:;
  constant slot %expiration :: <integer>,
    required-init-keyword: expiration:;
end class;

// Return a cached date to use now: `cached` itself, or if it's out of date a new one made by
// calling `fn` with the time. So each date is formatted only once a second. Several threads may
// do that at the same time, which is harmless, so there's no lock.
define inline function refresh-date
    (cached :: <cached-date>, fn :: <function>) => (cached :: <cached-date>)
  let now = monotonic-milliseconds();
  if (now < cached.%expiration)
    cached
  else
    let time = time-now();
    let (_, microseconds) = as-unix-time(time);
    make(<cached-date>,
         string: fn(time),
         expiration: now + 1000 - floor/(microseconds, 1000))
  end
end function;

define variable *cached-date* :: <cached-date>
  = make(<cached-date>, string: "", expiration: 0);

// Return the value for a Date field.
define function current-http-date () => (date :: <byte-string>)
  let cached = refresh-date(*cached-date*, http-date);
  *cached-date* := cached;
  cached.%string
end function;

define constant $log-date-format :: <time-format>
  = make(<time-format>, string: "{dd}/{mon}/{yyyy}:{HH}:{MM}:{SS} {offset}");

define function log-date
    (time :: <time>, #key zone :: <zone> = local-time-zone()) => (date :: <byte-string>)
  as(<byte-string>,
     with-output-to-string (stream)
       format-time(stream, $log-date-format, time, zone: zone);
     end)
end function;

define variable *cached-log-date* :: <cached-date>
  = make(<cached-date>, string: "", expiration: 0);

// Return the current time as it appears in the access log.
define function current-log-date () => (date :: <byte-string>)
  let cached = refresh-date(*cached-log-date*, log-date);
  *cached-log-date* := cached;
  cached.%string
end function;
