Module: http-server-internals
Synopsis: Objects that handle requests


// A resource handles requests by having a method on one or more of the generic functions below.
define open abstract class <resource> (<object>)
end class;

// These have no default methods. That is how add-route can tell which request methods a resource
// supports. Path variables are passed as keyword arguments.

define open generic respond-to-get
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

// Only needed if the response to a GET request without its body wouldn't be right, or would take
// too long to make.
define open generic respond-to-head
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define open generic respond-to-post
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define open generic respond-to-put
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define open generic respond-to-patch
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define open generic respond-to-delete
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define open generic respond-to-query
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

// Only needed to do more than list the methods.
define open generic respond-to-options
    (resource :: <resource>, request :: <request>, response :: <response>, #key, #all-keys)
 => ();

define constant $responders :: <simple-object-vector>
  = vector(pair("GET", respond-to-get),
           pair("HEAD", respond-to-head),
           pair("POST", respond-to-post),
           pair("PUT", respond-to-put),
           pair("PATCH", respond-to-patch),
           pair("DELETE", respond-to-delete),
           pair("QUERY", respond-to-query),
           pair("OPTIONS", respond-to-options));

// Return a pair for each request method that `resource` supports: the name, and a handler.
define function find-responders
    (resource :: <resource>, variables :: <sequence>, path :: <byte-string>)
 => (responders :: <sequence>)
  let result = make(<stretchy-vector>);
  for (responder in $responders)
    let gf :: <generic-function> = responder.tail;
    let methods = choose(method (m)
                           instance?(resource, function-specializers(m)[0])
                         end,
                         generic-function-methods(gf));
    if (~empty?(methods))
      for (variable in variables)
        if (~any?(rcurry(accepts-keyword?, variable), methods))
          server-error("the %s method of the resource for %= doesn't accept the keyword"
                         " argument %s:",
                       responder.head, path, as(<string>, variable));
        end;
      end;
      add!(result,
           pair(responder.head,
                method (request, response, #rest arguments)
                  apply(gf, resource, request, response, arguments)
                end));
    end;
  end;
  result
end function;
