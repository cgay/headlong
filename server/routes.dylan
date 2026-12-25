Module: http-server-internals
Synopsis: Finding the handler for a request


// Handles one request method for the paths that lead to one node.
define sealed class <route> (<object>)
  constant slot %method-name :: <byte-string>,
    required-init-keyword: method-name:;
  constant slot %function :: <function>,
    required-init-keyword: function:;
  // The names of the path variables, as symbols, in order.
  constant slot %variables :: <simple-object-vector>,
    required-init-keyword: variables:;
  // Whether the last variable is a sequence, and is to be passed as an empty one.
  constant slot %empty-rest? :: <boolean> = #f,
    init-keyword: empty-rest?:;
  // Whether the last variable is missing from the path. Another route for the same path without
  // that variable then takes precedence, just as a literal segment does over a variable.
  constant slot %implicit? :: <boolean> = #f,
    init-keyword: implicit?:;
end class;

// The routes make a tree with a level for each segment of a path. The names of literal children
// are sorted, so that the right one can be found without making a string from the segment.
define sealed class <route-node> (<object>)
  constant slot %routes :: <stretchy-object-vector> = make(<stretchy-object-vector>);
  // The value of the Allow field.
  slot %allow :: <byte-string> = "";
  constant slot %child-names :: <stretchy-object-vector> = make(<stretchy-object-vector>);
  constant slot %children :: <stretchy-object-vector> = make(<stretchy-object-vector>);
  // Matches any one segment that isn't empty.
  slot %variable-child :: false-or(<route-node>) = #f;
  // Matches all the remaining segments.
  slot %rest-child :: false-or(<route-node>) = #f;
end class;

// Something to which routes can be added: a server or a virtual host.
define sealed abstract class <router> (<object>)
  constant slot %root :: <route-node> = make(<route-node>);
  // Maps the names of named routes to their segments.
  constant slot %named-routes :: <string-table> = make(<string-table>);
end class;

// The routes for some of the host names that a server has.
define sealed class <virtual-host> (<router>)
  constant slot %host-server :: <http-server>,
    required-init-keyword: server:;
end class;

define generic router-server (router :: <router>) => (server :: <http-server>);

define method router-server (server :: <http-server>) => (server :: <http-server>)
  server
end method;

define method router-server (host :: <virtual-host>) => (server :: <http-server>)
  host.%host-server
end method;

// Worker threads read the routes without a lock.
define function check-not-running (server :: <http-server>) => ()
  if (server.%state ~== #"new")
    server-error("routes and virtual hosts can't be added after the server is started");
  end;
end function;


// --------------------------------------------------------------------------------
// Parsing the path of a route

// Whether a variable matches one segment, at most one, any number, or at least one.
define constant <variable-kind> = one-of(#"one", #"optional", #"any", #"some");

define sealed class <path-variable> (<object>)
  constant slot %name :: <symbol>, required-init-keyword: name:;
  constant slot %kind :: <variable-kind>, required-init-keyword: kind:;
end class;

// Return a sequence with a string for each literal segment, with any escapes decoded, and a
// <path-variable> for each of the others.
define function parse-route-path (path :: <byte-string>) => (segments :: <sequence>)
  if (empty?(path) | path[0] ~== '/')
    server-error("route path %= doesn't start with a slash", path);
  end;
  let segments = map(curry(parse-route-segment, path), split(path, '/', start: 1));
  let names = make(<stretchy-vector>);
  for (segment in segments, i from 1)
    if (instance?(segment, <path-variable>))
      if (segment.%kind ~== #"one" & i < segments.size)
        server-error("route path %= has something after a variable that must be last", path);
      end;
      if (member?(segment.%name, names))
        server-error("route path %= has two variables with the same name", path);
      end;
      add!(names, segment.%name);
    end;
  end;
  segments
end function;

define function parse-route-segment
    (path :: <byte-string>, segment :: <byte-string>)
 => (segment :: type-union(<byte-string>, <path-variable>))
  let count = segment.size;
  if (count > 2 & segment[0] == '{' & segment[count - 1] == '}')
    let kind = select (segment[count - 2])
                 '?' => #"optional";
                 '*' => #"any";
                 '+' => #"some";
                 otherwise => #"one";
               end;
    let name = copy-sequence(segment,
                             start: 1, end: if (kind == #"one") count - 1 else count - 2 end);
    if (empty?(name) | ~every?(method (char) alphanumeric?(char) | member?(char, "-_") end, name))
      server-error("route path %= has an invalid variable name", path);
    end;
    make(<path-variable>, name: as(<symbol>, name), kind: kind)
  elseif (any?(rcurry(member?, "{}?#"), segment))
    server-error("route path %= contains one of the characters \"{}?#\", and not as a variable"
                   " that is a whole segment", path)
  else
    block ()
      percent-decode(segment)
    exception (err :: <http-value-error>)
      server-error("route path %=: %s", path, err)
    end
  end
end function;


// --------------------------------------------------------------------------------
// Adding routes

define function add-route
    (router :: <router>, path :: <byte-string>, handler :: type-union(<function>, <resource>),
     #key methods :: false-or(<sequence>), name :: false-or(<byte-string>))
 => ()
  check-not-running(router.router-server);
  let segments = parse-route-path(path);
  let variables = map-as(<simple-object-vector>, %name,
                         choose(rcurry(instance?, <path-variable>), segments));
  if (name & element(router.%named-routes, name, default: #f))
    server-error("there is already a route named %=", name);
  end;
  local method add (method-name :: <byte-string>, fn :: <function>)
          add-to-tree(router.%root, segments, path, method-name, fn, variables);
        end;
  if (instance?(handler, <resource>))
    if (methods)
      server-error("the methods of a resource can't be given when adding a route: %s", path);
    end;
    let responders = find-responders(handler, variables, path);
    if (empty?(responders))
      server-error("the resource for %= doesn't respond to any methods", path);
    end;
    for (responder in responders)
      add(responder.head, responder.tail);
    end;
  else
    let methods = methods | #("GET");
    if (empty?(methods))
      server-error("the route for %= has no methods", path);
    end;
    check-handler-arguments(handler, variables, path);
    do(rcurry(add, handler), methods);
  end;
  if (name)
    router.%named-routes[name] := segments;
  end;
end function;

// Find mistakes in handlers before there are any requests.
define function check-handler-arguments
    (handler :: <function>, variables :: <sequence>, path :: <byte-string>) => ()
  let (required-count, rest?) = function-arguments(handler);
  if (required-count > 2 | (required-count < 2 & ~rest?))
    server-error("the handler for %= must accept two required arguments", path);
  end;
  for (variable in variables)
    if (~accepts-keyword?(handler, variable))
      server-error("the handler for %= doesn't accept the keyword argument %s:",
                   path, as(<string>, variable));
    end;
  end;
end function;

// Whether calling a function with a keyword argument isn't an error, as far as can be told. In
// the case of a generic function it may depend on the methods.
define function accepts-keyword?
    (fn :: <function>, keyword :: <symbol>) => (accepts? :: <boolean>)
  let (_, rest?, keywords) = function-arguments(fn);
  select (keywords)
    #f      => rest?;
    #"all"  => #t;
    otherwise => instance?(fn, <generic-function>) | member?(keyword, keywords);
  end
end function;

define function add-to-tree
    (root :: <route-node>, segments :: <sequence>, path :: <byte-string>,
     method-name :: <byte-string>, fn :: <function>, variables :: <simple-object-vector>)
 => ()
  local method add (node, #rest options)
          add-to-node(node, path,
                      apply(make, <route>,
                            method-name: method-name, function: fn, variables: variables,
                            options));
        end;
  iterate loop (node = root, segments = as(<list>, segments))
    if (empty?(segments))
      add(node);
    else
      let segment = segments.head;
      let kind = instance?(segment, <path-variable>) & segment.%kind;
      if (kind == #"optional" | kind == #"any")
        // This is the last segment. It may be missing, or empty.
        for (n in list(node, ensure-child(node, "")))
          add(n, implicit?: #t, empty-rest?: kind == #"any");
        end;
      end;
      let child = select (kind)
                    #f =>
                      ensure-child(node, segment);
                    #"one", #"optional" =>
                      node.%variable-child | (node.%variable-child := make(<route-node>));
                    #"any", #"some" =>
                      node.%rest-child | (node.%rest-child := make(<route-node>));
                  end;
      loop(child, segments.tail);
    end;
  end;
end function;

define function ensure-child
    (node :: <route-node>, name :: <byte-string>) => (child :: <route-node>)
  let (index, found?) = search-children(node, name, 0, name.size);
  if (found?)
    node.%children[index]
  else
    let child = make(<route-node>);
    insert-at!(node.%child-names, name, index);
    insert-at!(node.%children, child, index);
    child
  end
end function;

define function insert-at!
    (vector :: <stretchy-object-vector>, item :: <object>, index :: <integer>) => ()
  add!(vector, item);
  for (i :: <integer> from vector.size - 1 above index by -1)
    vector[i] := vector[i - 1];
  end;
  vector[index] := item;
end function;

define function add-to-node
    (node :: <route-node>, path :: <byte-string>, route :: <route>) => ()
  let routes = node.%routes;
  let name = route.%method-name;
  let index = find-key(routes, method (r) r.%method-name = name end);
  if (~index)
    add!(routes, route);
  elseif (routes[index].%implicit? == route.%implicit?)
    server-error("the route for %s %s conflicts with an earlier one", name, path);
  elseif (~route.%implicit?)
    routes[index] := route;
  end;
  let names = map-as(<stretchy-vector>, %method-name, routes);
  // The server handles these if there's no route for them.
  for (name in if (find-route(node, "GET")) #("HEAD", "OPTIONS") else #("OPTIONS") end)
    if (~find-route(node, name))
      add!(names, name);
    end;
  end;
  node.%allow := join(names, ", ");
end function;

// Add routes that are used only for requests to any of the given host names. A request to any
// other host uses the routes that were added to the server itself.
define function add-virtual-host
    (server :: <http-server>, names :: <sequence>) => (host :: <virtual-host>)
  check-not-running(server);
  let host = make(<virtual-host>, server: server);
  if (empty?(names))
    server-error("a virtual host must have at least one name");
  end;
  for (name in names)
    let name = as-lowercase(name);
    if (empty?(name) | any?(rcurry(member?, "/ @"), name) | host-without-port(name) ~= name)
      server-error("%= is not a valid name for a virtual host", name);
    end;
    if (element(server.%virtual-hosts, name, default: #f))
      server-error("there is already a virtual host named %s", name);
    end;
    server.%virtual-hosts[name] := host;
  end;
  host
end function;


// --------------------------------------------------------------------------------
// Finding routes

define function find-route
    (node :: <route-node>, method-name :: <byte-string>) => (route :: false-or(<route>))
  let routes = node.%routes;
  iterate loop (i :: <integer> = 0)
    if (i < routes.size)
      let route :: <route> = routes[i];
      if (route.%method-name = method-name) route else loop(i + 1) end
    end
  end
end function;

// Return the index of the literal child whose name is the given part of a string. If there isn't
// one, return the index at which it would have to be inserted.
define function search-children
    (node :: <route-node>, string :: <byte-string>, bpos :: <integer>, epos :: <integer>)
 => (index :: <integer>, found? :: <boolean>)
  let names = node.%child-names;
  iterate loop (low :: <integer> = 0, high :: <integer> = names.size)
    if (low == high)
      values(low, #f)
    else
      let middle = ash(low + high, -1);
      let order = compare-range(string, bpos, epos, names[middle]);
      if (order == 0)
        values(middle, #t)
      elseif (order < 0)
        loop(low, middle)
      else
        loop(middle + 1, high)
      end
    end
  end
end function;

// Return a negative integer, 0 or a positive integer if part of `string` is respectively less
// than, equal to or greater than `other`.
define function compare-range
    (string :: <byte-string>, bpos :: <integer>, epos :: <integer>, other :: <byte-string>)
 => (order :: <integer>)
  let count :: <integer> = epos - bpos;
  let other-count :: <integer> = other.size;
  iterate loop (i :: <integer> = 0)
    if (i == count | i == other-count)
      count - other-count
    else
      let difference = as(<integer>, string[bpos + i]) - as(<integer>, other[i]);
      if (difference == 0) loop(i + 1) else difference end
    end
  end
end function;

// Return the node for a path, and the values of the variables in reverse order. At each level a
// literal segment is tried first, then a variable, and then one that matches everything that
// remains.
define function find-node
    (node :: <route-node>, path :: <byte-string>)
 => (node :: false-or(<route-node>), variable-values :: <list>)
  let count = path.size;
  local
    method segment-end (bpos :: <integer>) => (epos :: <integer>)
      if (bpos < count & path[bpos] ~== '/') segment-end(bpos + 1) else bpos end
    end,
    method escaped? (bpos :: <integer>, epos :: <integer>) => (escaped? :: <boolean>)
      bpos < epos & (path[bpos] == '%' | escaped?(bpos + 1, epos))
    end,
    method literal-child
        (node :: <route-node>, bpos :: <integer>, epos :: <integer>)
     => (child :: false-or(<route-node>))
      let (index, found?) = if (escaped?(bpos, epos))
                              let segment = decode-path(path, bpos, epos);
                              search-children(node, segment, 0, segment.size)
                            else
                              search-children(node, path, bpos, epos)
                            end;
      found? & node.%children[index]
    end,
    method remaining-segments (bpos :: <integer>) => (segments :: <list>)
      let epos = segment-end(bpos);
      pair(decode-path(path, bpos, epos),
           if (epos < count) remaining-segments(epos + 1) else #() end)
    end,
    // `pos` is the index of the slash before the next segment, or the end of the path.
    method find (node :: <route-node>, pos :: <integer>, vals :: <list>)
     => (node :: false-or(<route-node>), vals :: <list>)
      if (pos == count)
        values(~empty?(node.%routes) & node, vals)
      else
        let bpos = pos + 1;
        let epos = segment-end(bpos);
        let child = literal-child(node, bpos, epos);
        let (found, found-values) = if (child) find(child, epos, vals) else values(#f, #()) end;
        if (found)
          values(found, found-values)
        else
          let child = bpos < epos & node.%variable-child;
          let (found, found-values)
            = if (child)
                find(child, epos, pair(decode-path(path, bpos, epos), vals))
              else
                values(#f, #())
              end;
          if (found)
            values(found, found-values)
          elseif (node.%rest-child & bpos < count)
            values(node.%rest-child, pair(remaining-segments(bpos), vals))
          else
            values(#f, #())
          end
        end
      end
    end;
  if (count > 0 & path[0] == '/')
    find(node, 0, #())
  else
    values(#f, #())
  end
end function;

define function decode-path
    (path :: <byte-string>, bpos :: <integer>, epos :: <integer>) => (segment :: <byte-string>)
  with-valid-values
    percent-decode(path, start: bpos, end: epos)
  end
end function;

define function find-router
    (server :: <http-server>, request :: <request>) => (router :: <router>)
  let hosts = server.%virtual-hosts;
  if (empty?(hosts))
    server
  else
    let name = request.request-host;
    (name & element(hosts, name, default: #f)) | server
  end
end function;


// --------------------------------------------------------------------------------
// Handling requests

define function call-handler
    (server :: <http-server>, request :: <request>, response :: <response>) => ()
  let method-name = request.request-method;
  let (node, variable-values) = find-node(find-router(server, request).%root, request.%path);
  if (~node)
    if (method-name = "OPTIONS" & request.%target = "*")
      response-status(response) := $status-no-content;
    else
      set-error-response(response, $status-not-found);
    end;
  else
    // The response leaves out the body of the response to a HEAD request.
    let route = find-route(node, method-name) | (request.%head? & find-route(node, "GET"));
    if (route)
      // RFC 10008, section 2.
      if (method-name = "QUERY" & ~request-header(request, "Content-Type"))
        http-status-error($status-bad-request, "a QUERY request must have a Content-Type");
      end;
      call-route(route, request, response, variable-values);
    else
      if (method-name = "OPTIONS")
        response-status(response) := $status-no-content;
      else
        set-error-response(response, $status-method-not-allowed);
      end;
      response-header(response, "Allow") := node.%allow;
    end;
  end;
end function;

define function call-route
    (route :: <route>, request :: <request>, response :: <response>,
     variable-values :: <list>)
 => ()
  let fn = route.%function;
  let vals = if (route.%empty-rest?) pair(#(), variable-values) else variable-values end;
  if (vals == #())
    fn(request, response);
  else
    // An optional variable that's missing is left out, so that the default in the handler's
    // parameter list applies.
    let count = vals.size;
    let arguments = make(<simple-object-vector>, size: 2 * count);
    for (value in vals, i :: <integer> from count - 1 by -1)
      arguments[2 * i] := route.%variables[i];
      arguments[2 * i + 1] := value;
    end;
    apply(fn, request, response, arguments);
  end;
end function;


// --------------------------------------------------------------------------------
// Making URLs

// Characters that needn't be escaped in a path segment (RFC 3986, section 3.3), in addition to
// those that never need it.
define constant $segment-characters :: <byte-string> = "!$&'()*+,;=:@";

// Return the path of a named route, given values for its variables as keyword arguments.
define function route-url
    (router :: <router>, name :: <byte-string>, #rest arguments, #key, #all-keys)
 => (url :: <byte-string>)
  let segments = element(router.%named-routes, name, default: #f)
                   | server-error("there is no route named %=", name);
  let parts = make(<stretchy-vector>);
  let used-count = 0;
  local
    method argument (keyword :: <symbol>)
      iterate loop (i :: <integer> = 0)
        if (i < arguments.size)
          if (arguments[i] == keyword)
            used-count := used-count + 1;
            arguments[i + 1]
          else
            loop(i + 2)
          end
        end
      end
    end,
    method add-segment (value)
      let string = select (value by instance?)
                     <byte-string> => value;
                     <integer> => integer-to-string(value);
                     otherwise =>
                       server-error("%= can't be part of the URL for the route %=", value, name);
                   end;
      add!(parts, "/");
      add!(parts, percent-encode(string, safe: $segment-characters));
    end;
  for (segment in segments)
    if (instance?(segment, <byte-string>))
      add-segment(segment);
    else
      let value = argument(segment.%name);
      let missing? = ~value | value = "" | value = #();
      if (missing? & (segment.%kind == #"one" | segment.%kind == #"some"))
        server-error("the route %= needs a value for %s", name, as(<string>, segment.%name));
      elseif (missing?)
        #f
      elseif (segment.%kind == #"any" | segment.%kind == #"some")
        do(add-segment, value);
      else
        add-segment(value);
      end;
    end;
  end;
  if (used-count * 2 ~== arguments.size)
    server-error("the route %= doesn't have all of the variables given: %=", name, arguments);
  end;
  if (empty?(parts)) "/" else apply(concatenate, parts) end
end function;
