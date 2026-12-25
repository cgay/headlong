Module: toml-internals
Synopsis: Adding tables and values to a document, and the rules about defining something twice


// How a table was defined, which decides what may be added to it later.
define constant <table-kind>
  = one-of(#"implicit",         // By a header for something inside it: x in [x.y]
           #"dotted",           // By a dotted key: x in x.y = 1
           #"header",           // By its own header: [x] or [[x]]
           #"inline");          // By {...}, after which nothing can be added

define sealed class <table-info> (<object>)
  slot %kind :: <table-kind>, required-init-keyword: kind:;
  // Where each key was first defined, as indexes in the text.
  constant slot %positions :: <string-table> = make(<string-table>);
end class;

// Where the keys of a document are. This is separate from the tables so that those can be ordinary
// instances of <string-table>.
define sealed class <toml-positions> (<object>)
  constant slot %text :: <byte-string>, required-init-keyword: text:;
  constant slot %tables :: <object-table> = make(<object-table>); // table => <table-info>
end class;

define function toml-key-position
    (positions :: <toml-positions>, table :: <string-table>, key :: <string>)
 => (line :: false-or(<integer>), column :: false-or(<integer>))
  let info = element(positions.%tables, table, default: #f);
  let pos = info & element(info.%positions, key, default: #f);
  if (pos)
    line-and-column(positions.%text, pos)
  else
    values(#f, #f)
  end
end function;

define function make-table
    (positions :: <toml-positions>, kind :: <table-kind>) => (table :: <string-table>)
  let table = make(<string-table>);
  positions.%tables[table] := make(<table-info>, kind: kind);
  table
end function;

// Arrays of tables that are made by [[x]] headers are the only stretchy vectors in a document.
define constant <table-array> = <stretchy-object-vector>;

define sealed class <key> (<object>)
  constant slot %name :: <byte-string>, required-init-keyword: name:;
  constant slot %pos :: <integer>, required-init-keyword: pos:;
end class;

define function add-key
    (positions :: <toml-positions>, table :: <string-table>, key :: <key>, value :: <object>)
 => (value :: <object>)
  positions.%tables[table].%positions[key.%name] := key.%pos;
  table[key.%name] := value
end function;

define function already-defined-error
    (positions :: <toml-positions>, table :: <string-table>, key :: <key>)
 => (will-never-return :: <bottom>)
  toml-error(positions.%text, key.%pos, "%= is already defined on line %d", key.%name,
             toml-key-position(positions, table, key.%name))
end function;

define constant $no-value :: <list> = list(#f); // Unique

// Add a value to a table, given the parts of the key.
define function define-value
    (positions :: <toml-positions>, table :: <string-table>, keys :: <sequence>,
     value :: <object>)
 => ()
  for (key :: <key> in keys, i :: <integer> from 1)
    let old = element(table, key.%name, default: $no-value);
    if (i == keys.size)
      if (old ~== $no-value)
        already-defined-error(positions, table, key);
      end;
      add-key(positions, table, key, value);
    elseif (old == $no-value)
      table := add-key(positions, table, key, make-table(positions, #"dotted"));
    else
      let info = instance?(old, <string-table>) & positions.%tables[old];
      if (~info | info.%kind == #"header" | info.%kind == #"inline")
        already-defined-error(positions, table, key);
      end;
      info.%kind := #"dotted";
      table := old;
    end;
  end;
end function;

// Find or make the table that contains the last part of the key in a header.
define function find-parent-table
    (positions :: <toml-positions>, root :: <string-table>, keys :: <sequence>)
 => (table :: <string-table>)
  let table = root;
  for (key :: <key> in keys, i :: <integer> from 1 below keys.size)
    let old = element(table, key.%name, default: $no-value);
    if (old == $no-value)
      table := add-key(positions, table, key, make-table(positions, #"implicit"));
    elseif (instance?(old, <table-array>))
      table := old.last;
    elseif (instance?(old, <string-table>) & positions.%tables[old].%kind ~== #"inline")
      table := old;
    else
      already-defined-error(positions, table, key);
    end;
  end;
  table
end function;

// Return the table for a header with single brackets.
define function define-table
    (positions :: <toml-positions>, root :: <string-table>, keys :: <sequence>)
 => (table :: <string-table>)
  let parent = find-parent-table(positions, root, keys);
  let key = keys.last;
  let old = element(parent, key.%name, default: $no-value);
  if (old == $no-value)
    add-key(positions, parent, key, make-table(positions, #"header"))
  else
    let info = instance?(old, <string-table>) & positions.%tables[old];
    if (~info | info.%kind ~== #"implicit")
      already-defined-error(positions, parent, key);
    end;
    info.%kind := #"header";
    old
  end
end function;

// Return a new table for a header with double brackets.
define function define-table-array-element
    (positions :: <toml-positions>, root :: <string-table>, keys :: <sequence>)
 => (table :: <string-table>)
  let parent = find-parent-table(positions, root, keys);
  let key = keys.last;
  let old = element(parent, key.%name, default: $no-value);
  let array = if (old == $no-value)
                add-key(positions, parent, key, make(<table-array>))
              elseif (instance?(old, <table-array>))
                old
              else
                already-defined-error(positions, parent, key)
              end;
  let table = make-table(positions, #"header");
  add!(array, table);
  table
end function;
