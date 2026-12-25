Module: http-client-internals
Synopsis: Condition classes, and timeouts


// Something is wrong with how the application uses the client library, such as an invalid URL.
define sealed class <http-client-error> (<http-error>)
end class;

define function client-error
    (format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  error(make(<http-client-error>,
             format-string: format-string,
             format-arguments: format-arguments))
end function;

// The server closed the connection before sending a whole response, or something went wrong
// earlier so that the rest of the response can't be read.
define sealed class <incomplete-response-error> (<http-error>)
end class;

define function incomplete-response-error
    (format-string :: <string>) => (will-never-return :: <bottom>)
  error(make(<incomplete-response-error>, format-string: format-string))
end function;

define sealed class <too-many-redirects-error> (<http-error>)
end class;

// Signalled for a status of 400 or more, but only if the application asks for that.
define sealed class <http-response-error> (<http-error>)
  constant slot %response :: <client-response>,
    required-init-keyword: response:;
end class;

define function http-response-error-response
    (err :: <http-response-error>) => (response :: <client-response>)
  err.%response
end function;


// --------------------------------------------------------------------------------
// Timeouts

// Return the number of milliseconds since an arbitrary fixed point, unaffected by changes to
// the system clock.
define function monotonic-milliseconds () => (milliseconds :: <integer>)
  floor/(monotonic-nanoseconds(), 1000000)
end function;

define function check-timeout (timeout :: <timeout>) => ()
  if (timeout & timeout <= 0)
    client-error("invalid timeout %=; it must be #f or a positive number of seconds", timeout);
  end;
end function;

// The timeouts for one request, in seconds, or #f to wait forever.
define sealed class <timeouts> (<object>)
  constant slot %connect :: <timeout>, required-init-keyword: connect:;
  // For each piece that is sent or received.
  constant slot %read :: <timeout>, required-init-keyword: read:;
  constant slot %total :: <timeout>, required-init-keyword: total:;
  // The time on the monotonic clock, in milliseconds, when the total timeout expires.
  slot %deadline :: false-or(<integer>) = #f;
end class;

define method initialize (timeouts :: <timeouts>, #key) => ()
  next-method();
  check-timeout(timeouts.%connect);
  check-timeout(timeouts.%read);
  check-timeout(timeouts.%total);
  timeouts.%deadline
    := timeouts.%total & monotonic-milliseconds() + ceiling(timeouts.%total * 1000);
end method;

// Return the timeout for an operation that has a timeout of its own. Signals an error if the
// total timeout has expired.
define function limit-timeout
    (timeouts :: <timeouts>, timeout :: <timeout>) => (timeout :: <timeout>)
  let deadline = timeouts.%deadline;
  if (~deadline)
    timeout
  else
    let remaining = deadline - monotonic-milliseconds();
    if (remaining <= 0)
      error(make(<socket-timeout-error>,
                 format-string: "the HTTP request timed out after %s seconds",
                 format-arguments: list(timeouts.%total)));
    end;
    let remaining = remaining / 1000.0d0;
    if (timeout) min(timeout, remaining) else remaining end
  end
end function;
