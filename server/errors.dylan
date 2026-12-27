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

// Signalled by a handler, or on its behalf, to end the request with an error response.
define sealed class <http-status-error> (<http-error>)
  constant slot %status :: <integer>,
    required-init-keyword: status:;
end class;

define function http-status-error-status
    (err :: <http-status-error>) => (status :: <integer>)
  err.%status
end function;

// The message is sent to the client.
define function http-status-error
    (status :: <integer>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  if (status < 400 | status > 599)
    server-error("%d is not the status code of an error", status);
  end;
  error(make(<http-status-error>,
             status: status,
             format-string: format-string,
             format-arguments: format-arguments))
end function;

// Parse something that came from the client. If it's invalid that's not an error in the handler.
define macro with-valid-values
  { with-valid-values ?:body end }
    => { block ()
           ?body
         exception (err :: <http-value-error>)
           http-status-error($status-bad-request, "%s", err)
         end }
end macro;

// Log an error that there is nobody to signal to. Nothing more can be done if that fails.
define function report-error
    (server :: <http-server>, format-string :: <string>, #rest format-arguments) => ()
  apply(report-problem, server, $error-level, format-string, format-arguments);
end function;

define function report-problem
    (server :: <http-server>, level :: <log-level>, format-string :: <string>,
     #rest format-arguments)
 => ()
  block ()
    apply(log-message, level, server.%log, format-string, format-arguments);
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
