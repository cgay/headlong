Module: http-shared-internals
Synopsis: Header field storage and lookup


// --------------------------------------------------------------------------------
// Known field names
//
// Common names map to small integers, their index in this vector. These can be compared
// quickly, and are found without allocating. 0 means the name isn't known.

define constant $field-names :: <simple-object-vector>
  = vector("",
           "Accept", "Accept-Charset", "Accept-Encoding", "Accept-Language",
           "Accept-Ranges", "Access-Control-Allow-Credentials",
           "Access-Control-Allow-Headers", "Access-Control-Allow-Methods",
           "Access-Control-Allow-Origin", "Access-Control-Expose-Headers",
           "Access-Control-Max-Age", "Access-Control-Request-Headers",
           "Access-Control-Request-Method", "Age", "Allow", "Authorization",
           "Cache-Control", "Connection", "Content-Disposition", "Content-Encoding",
           "Content-Language", "Content-Length", "Content-Location", "Content-Range",
           "Content-Security-Policy", "Content-Type", "Cookie", "Date", "ETag", "Expect",
           "Expires", "Forwarded", "From", "Host", "If-Match", "If-Modified-Since",
           "If-None-Match", "If-Range", "If-Unmodified-Since", "Keep-Alive",
           "Last-Modified", "Link", "Location", "Max-Forwards", "Origin", "Pragma",
           "Priority", "Proxy-Authenticate", "Proxy-Authorization", "Range", "Referer",
           "Retry-After", "Sec-Fetch-Dest", "Sec-Fetch-Mode", "Sec-Fetch-Site",
           "Sec-Fetch-User", "Server", "Set-Cookie", "Strict-Transport-Security", "TE",
           "Trailer", "Transfer-Encoding", "Upgrade", "Upgrade-Insecure-Requests",
           "User-Agent", "Vary", "Via", "WWW-Authenticate", "X-Content-Type-Options",
           "X-Forwarded-For", "X-Forwarded-Host", "X-Forwarded-Proto", "X-Frame-Options",
           "X-Request-Id");

define constant $field-table-size :: <integer> = 256;

// `middle` is the byte at index floor/(length, 2).
define inline function field-name-hash
    (length :: <integer>, first :: <integer>, middle :: <integer>, last :: <integer>)
 => (hash :: <integer>)
  logand(length * 5 + byte-lowercase(first) * 7 + byte-lowercase(middle) * 31
           + byte-lowercase(last) * 13,
         $field-table-size - 1)
end function;

// Maps a hash to a list of ids.
define constant $field-table :: <simple-object-vector>
  = begin
      let table = make(<simple-object-vector>, size: $field-table-size, fill: #());
      for (id :: <integer> from 1 below $field-names.size)
        let name :: <byte-string> = $field-names[id];
        let length = name.size;
        let hash = field-name-hash(length,
                                   char-code(name, 0),
                                   char-code(name, ash(length, -1)),
                                   char-code(name, length - 1));
        table[hash] := pair(id, table[hash]);
      end;
      table
    end;

define function find-field-id
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (id :: <integer>)
  let length :: <integer> = epos - bpos;
  if (length == 0)
    0
  else
    let hash = field-name-hash(length,
                               data[bpos],
                               data[bpos + ash(length, -1)],
                               data[epos - 1]);
    iterate loop (ids :: <list> = $field-table[hash])
      if (ids == #())
        0
      else
        let id :: <integer> = ids.head;
        if (bytes-equal-ic?(data, bpos, epos, $field-names[id]))
          id
        else
          loop(ids.tail)
        end
      end
    end
  end
end function;

define function known-field-id (name :: <byte-string>) => (id :: <integer>)
  let data = make(<byte-vector>, size: name.size, fill: 0);
  copy-bytes(data, 0, name, 0, name.size);
  let id = find-field-id(data, 0, data.size);
  assert(id > 0, "%= is not in $field-names", name);
  id
end function;

define constant $content-length-id :: <integer> = known-field-id("Content-Length");
define constant $host-id :: <integer> = known-field-id("Host");
define constant $transfer-encoding-id :: <integer> = known-field-id("Transfer-Encoding");


// --------------------------------------------------------------------------------
// Storage

// Each field is stored as this many consecutive integers: the id of its name, the bounds of
// its name, and the bounds of its value.
define constant $field-stride :: <integer> = 5;

// The fields of a header or trailer section, in the order received. This has only their
// positions in the data that was parsed, normally a socket's input buffer, so it is valid
// only until that data changes. Strings are made only when asked for.
define sealed class <header-fields> (<object>)
  slot %data :: <byte-vector> = make(<byte-vector>, size: 0);
  slot %positions :: <simple-object-vector> = make(<simple-object-vector>, size: 0);
  slot %count :: <integer> = 0;
end class;

define sealed method size (fields :: <header-fields>) => (count :: <integer>)
  fields.%count
end method;

define sealed method empty? (fields :: <header-fields>) => (empty? :: <boolean>)
  fields.%count == 0
end method;

define function clear-fields (fields :: <header-fields>, data :: <byte-vector>) => ()
  fields.%data := data;
  fields.%count := 0;
end function;

define function add-field
    (fields :: <header-fields>, name-bpos :: <integer>, name-epos :: <integer>,
     value-bpos :: <integer>, value-epos :: <integer>)
 => ()
  let base :: <integer> = fields.%count * $field-stride;
  let old :: <simple-object-vector> = fields.%positions;
  let positions :: <simple-object-vector>
    = if (base < old.size)
        old
      else
        // The vector is reused for each message, so this happens rarely.
        let new = make(<simple-object-vector>,
                       size: max(16 * $field-stride, old.size * 2),
                       fill: 0);
        for (i :: <integer> from 0 below old.size)
          new[i] := old[i];
        end;
        fields.%positions := new
      end;
  positions[base] := find-field-id(fields.%data, name-bpos, name-epos);
  positions[base + 1] := name-bpos;
  positions[base + 2] := name-epos;
  positions[base + 3] := value-bpos;
  positions[base + 4] := value-epos;
  fields.%count := fields.%count + 1;
end function;

define inline function field-position
    (fields :: <header-fields>, index :: <integer>, offset :: <integer>)
 => (position :: <integer>)
  let positions :: <simple-object-vector> = fields.%positions;
  positions[index * $field-stride + offset]
end function;

define inline function field-id
    (fields :: <header-fields>, index :: <integer>) => (id :: <integer>)
  field-position(fields, index, 0)
end function;

define inline function field-name-bounds
    (fields :: <header-fields>, index :: <integer>)
 => (bpos :: <integer>, epos :: <integer>)
  values(field-position(fields, index, 1), field-position(fields, index, 2))
end function;

define inline function field-value-bounds
    (fields :: <header-fields>, index :: <integer>)
 => (bpos :: <integer>, epos :: <integer>)
  values(field-position(fields, index, 3), field-position(fields, index, 4))
end function;

define function set-field-value-bounds
    (fields :: <header-fields>, index :: <integer>, bpos :: <integer>, epos :: <integer>)
 => ()
  let positions :: <simple-object-vector> = fields.%positions;
  positions[index * $field-stride + 3] := bpos;
  positions[index * $field-stride + 4] := epos;
end function;

// Return a copy that has its own data, so that it stays valid when the message's buffer is used
// for something else.
define function copy-header-fields (fields :: <header-fields>) => (copy :: <header-fields>)
  let copy = make(<header-fields>);
  let count = fields.%count;
  if (count > 0)
    // Values are after their names, and fields are in the order received.
    let bpos = field-name-bounds(fields, 0);
    let (_, epos) = field-value-bounds(fields, count - 1);
    let old :: <simple-object-vector> = fields.%positions;
    let new :: <simple-object-vector>
      = make(<simple-object-vector>, size: count * $field-stride, fill: 0);
    for (i :: <integer> from 0 below new.size)
      let position :: <integer> = old[i];
      new[i] := if (modulo(i, $field-stride) == 0) position else position - bpos end;
    end;
    copy.%data := copy-sequence(fields.%data, start: bpos, end: epos);
    copy.%positions := new;
    copy.%count := count;
  end;
  copy
end function;


// --------------------------------------------------------------------------------
// Checking fields before they're sent

define function valid-header-name? (name :: <byte-string>) => (valid? :: <boolean>)
  ~empty?(name) & every?(token-character?, name)
end function;

// If a line end were allowed, whoever supplied part of a value could add other fields, or a whole
// message.
define function valid-header-value? (value :: <byte-string>) => (valid? :: <boolean>)
  every?(method (char :: <byte-character>)
           char-in-class?(as(<integer>, char), $field-char)
         end,
         value)
end function;


// --------------------------------------------------------------------------------
// Lookup

// Return the index of the first field at or after `start` that has the given id.
define function find-known-field
    (fields :: <header-fields>, id :: <integer>, start :: <integer>)
 => (index :: false-or(<integer>))
  let count = fields.%count;
  iterate loop (i :: <integer> = start)
    if (i < count)
      if (field-id(fields, i) == id)
        i
      else
        loop(i + 1)
      end
    end
  end
end function;

define function find-header-field
    (fields :: <header-fields>, name :: <byte-string>, #key start :: <integer> = 0)
 => (index :: false-or(<integer>))
  let count = fields.%count;
  iterate loop (i :: <integer> = start)
    if (i < count)
      let (bpos, epos) = field-name-bounds(fields, i);
      if (bytes-equal-ic?(fields.%data, bpos, epos, name))
        i
      else
        loop(i + 1)
      end
    end
  end
end function;

define function check-field-index (fields :: <header-fields>, index :: <integer>) => ()
  if (index < 0 | index >= fields.%count)
    error("header field index %d is out of range; there are %d fields",
          index, fields.%count);
  end;
end function;

define function header-field-name
    (fields :: <header-fields>, index :: <integer>) => (name :: <byte-string>)
  check-field-index(fields, index);
  let (bpos, epos) = field-name-bounds(fields, index);
  copy-to-string(fields.%data, bpos, epos)
end function;

define function header-field-value
    (fields :: <header-fields>, index :: <integer>) => (value :: <byte-string>)
  check-field-index(fields, index);
  let (bpos, epos) = field-value-bounds(fields, index);
  copy-to-string(fields.%data, bpos, epos)
end function;

define function header-values
    (fields :: <header-fields>, name :: <byte-string>) => (values :: <sequence>)
  let result = make(<stretchy-vector>);
  iterate loop (index = find-header-field(fields, name))
    if (index)
      add!(result, header-field-value(fields, index));
      loop(find-header-field(fields, name, start: index + 1));
    end;
  end;
  result
end function;

define function header-value
    (fields :: <header-fields>, name :: <byte-string>)
 => (value :: false-or(<byte-string>))
  let index = find-header-field(fields, name);
  if (index)
    if (find-header-field(fields, name, start: index + 1))
      join(header-values(fields, name), ", ")
    else
      header-field-value(fields, index)
    end
  end
end function;

// Whether any field with the given name, whose value is a comma-separated list, has `token` as
// one of the elements. Case is ignored.
define function header-has-token?
    (fields :: <header-fields>, name :: <byte-string>, token :: <byte-string>)
 => (found? :: <boolean>)
  let data = fields.%data;
  let found? = #f;
  iterate loop (index = find-header-field(fields, name))
    if (index & ~found?)
      let (bpos, epos) = field-value-bounds(fields, index);
      do-list-elements(method (bpos :: <integer>, epos :: <integer>)
                         if (bytes-equal-ic?(data, bpos, epos, token))
                           found? := #t;
                         end;
                       end,
                       data, bpos, epos);
      loop(find-header-field(fields, name, start: index + 1));
    end;
  end;
  found?
end function;
