Module: http-server-internals
Synopsis: Finding the handler for a request


// TODO: Path variables, resources, and virtual hosts. For now a path must match exactly.

// The handlers for one path.
define sealed class <route> (<object>)
  // Alternating method names and handlers.
  constant slot %handlers :: <stretchy-object-vector> = make(<stretchy-object-vector>);
  // The value of the Allow field for a 405 response.
  slot %allow :: <byte-string> = "";
end class;

define function find-handler
    (route :: <route>, method-name :: <byte-string>) => (fn :: false-or(<function>))
  let handlers = route.%handlers;
  iterate loop (i :: <integer> = 0)
    if (i < handlers.size)
      if (handlers[i] = method-name) handlers[i + 1] else loop(i + 2) end
    end
  end
end function;

define function add-route
    (server :: <http-server>, path :: <byte-string>, fn :: <function>,
     #key methods :: <sequence> = #("GET"))
 => ()
  // Worker threads read the table without a lock.
  if (server.%state ~== #"new")
    server-error("routes can't be added after the server is started");
  end;
  if (empty?(path) | path[0] ~== '/')
    server-error("route path %= doesn't start with a slash", path);
  end;
  if (any?(rcurry(member?, "{}?#"), path))
    server-error("route path %= contains one of the characters \"{}?#\"", path);
  end;
  if (empty?(methods))
    server-error("the route for %= has no methods", path);
  end;
  let route = element(server.%routes, path, default: #f)
                | (server.%routes[path] := make(<route>));
  for (name in methods)
    if (find-handler(route, name))
      server-error("there is already a route for %s %s", name, path);
    end;
    add!(route.%handlers, name);
    add!(route.%handlers, fn);
  end;
  let names = choose-by(even?, range(from: 0), route.%handlers);
  route.%allow := join(if (find-handler(route, "GET") & ~find-handler(route, "HEAD"))
                         concatenate(names, #("HEAD"))
                       else
                         names
                       end,
                       ", ");
end function;

define function call-handler
    (server :: <http-server>, request :: <request>, response :: <response>) => ()
  let route = element(server.%routes, request.%path, default: #f);
  if (~route)
    set-error-response(response, $status-not-found);
  else
    let name = request.request-method;
    // The response leaves out the body of the response to a HEAD request.
    let fn = find-handler(route, name)
               | (request.%head? & find-handler(route, "GET"));
    if (fn)
      fn(request, response);
    else
      set-error-response(response, $status-method-not-allowed);
      response-header(response, "Allow") := route.%allow;
    end;
  end;
end function;
