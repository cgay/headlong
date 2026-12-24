Module: http-server-internals
Synopsis: Condition classes


// Something is wrong with how the application uses the server library.
define sealed class <http-server-error> (<http-error>)
end class;

define function server-error
    (format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  error(make(<http-server-error>,
             format-string: format-string,
             format-arguments: format-arguments))
end function;

// The client closed the connection before sending all of a request body, or something went
// wrong earlier so that the rest of the body can't be read.
define sealed class <incomplete-body-error> (<http-error>)
end class;

// Report an error that there is nobody to signal to. The message is written all at once so that
// those from different threads aren't mixed.
//
// TODO: Use the log, when there is one.
define function report-error (format-string :: <string>, #rest format-arguments) => ()
  let message = apply(format-to-string, format-string, format-arguments);
  block ()
    write(*standard-error*, concatenate("http-server: ", message, "\n"));
    force-output(*standard-error*);
  exception (<error>)
    #f
  end;
end function;

// Return the message for an error, even if it can't be displayed.
define function error-message (err :: <error>) => (message :: <string>)
  block ()
    format-to-string("%s", err)
  exception (<error>)
    format-to-string("%=", err.object-class)
  end
end function;
