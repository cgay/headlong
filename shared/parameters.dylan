Module: http-shared-internals
Synopsis: Named strings, as in a query, a form or cookies


// A sequence of names and values, in the order received. Names are case-sensitive and may be
// repeated.
define sealed class <parameters> (<object>)
  // Alternating names and values. There are rarely more than a few, so a table would be slower.
  constant slot %entries :: <stretchy-object-vector> = make(<stretchy-object-vector>);
end class;

define sealed method size (parameters :: <parameters>) => (count :: <integer>)
  ash(parameters.%entries.size, -1)
end method;

define sealed method empty? (parameters :: <parameters>) => (empty? :: <boolean>)
  parameters.%entries.empty?
end method;

define function add-parameter
    (parameters :: <parameters>, name :: <byte-string>, value :: <byte-string>) => ()
  add!(parameters.%entries, name);
  add!(parameters.%entries, value);
end function;

// Call `fn(name, value)` for each parameter.
define function do-parameters (fn :: <function>, parameters :: <parameters>) => ()
  let entries = parameters.%entries;
  for (i :: <integer> from 0 below entries.size by 2)
    fn(entries[i], entries[i + 1]);
  end;
end function;

// Return the first value with the given name.
define function parameter-value
    (parameters :: <parameters>, name :: <byte-string>)
 => (value :: false-or(<byte-string>))
  let entries = parameters.%entries;
  iterate loop (i :: <integer> = 0)
    if (i < entries.size)
      if (entries[i] = name) entries[i + 1] else loop(i + 2) end
    end
  end
end function;

define function parameter-values
    (parameters :: <parameters>, name :: <byte-string>) => (values :: <sequence>)
  let result = make(<stretchy-vector>);
  do-parameters(method (n, value)
                  if (n = name)
                    add!(result, value);
                  end;
                end,
                parameters);
  result
end function;
