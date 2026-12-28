Module: http-shared-internals
Synopsis: Condition classes


// The superclass of all errors signalled by the HTTP libraries.
define open class <http-error> (<simple-error>)
end class;

// A message received from the peer is invalid or exceeds a limit. There is no way to know
// where the next message starts, so the connection must be closed.
define sealed class <http-parse-error> (<http-error>)
  // The status code with which a server should respond. Not meaningful in a client.
  constant slot %status :: <integer> = $status-bad-request,
    init-keyword: status:;
end class;

define function http-parse-error-status
    (err :: <http-parse-error>) => (status :: <integer>)
  err.%status
end function;

// Messages must not include data from the peer, since they are likely to be logged or sent
// in a response.
define function parse-error
    (status :: <integer>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  error(make(<http-parse-error>,
             status: status,
             format-string: format-string,
             format-arguments: format-arguments))
end function;

// Something in a message is invalid, but the message as a whole was received correctly, so the
// connection can still be used. For example, a form has an invalid escape.
define sealed class <http-value-error> (<http-error>)
end class;

// As for parse-error, messages must not include data from the peer.
define function value-error
    (format-string :: <string>, #rest format-arguments) => (will-never-return :: <bottom>)
  error(make(<http-value-error>,
             format-string: format-string,
             format-arguments: format-arguments))
end function;
