Module: http2-internals
Synopsis: Header compression for HTTP/2 (HPACK, RFC 7541)


define class <hpack-error> (<http-error>) end;

define function hpack-error
    (format-string :: <string>, #rest format-arguments) => (will-never-return :: <bottom>)
  error(make(<hpack-error>,
             format-string: format-string, format-arguments: format-arguments));
end function;

// The size of the dynamic table until the SETTINGS_HEADER_TABLE_SIZE setting changes it.
define constant $default-table-size :: <integer> = 4096;

// What a field counts for in the size of the table, in addition to its name and value.
define constant $entry-overhead :: <integer> = 32;

define inline function field-size
    (name :: <byte-string>, value :: <byte-string>) => (size :: <integer>)
  name.size + value.size + $entry-overhead
end function;


// --------------------------------------------------------------------------------
// The dynamic table

// The fields that were added most recently, for as many as fit in the maximum size. They are in a
// circular buffer, because each one that's added may remove others from the opposite end.
define sealed class <dynamic-table> (<object>)
  slot %entries :: <simple-object-vector> = make(<vector>, size: 16, fill: #f);
  // The index in %entries of the most recent field, which is a pair of a name and a value.
  slot %newest :: <integer> = 0;
  slot %count :: <integer> = 0;
  slot %size :: <integer> = 0;
  slot %maximum-size :: <integer> = $default-table-size;
end class;

// Return the pair for a field. The most recent one has index 0.
define inline function dynamic-entry
    (table :: <dynamic-table>, index :: <integer>) => (entry :: <pair>)
  let entries = table.%entries;
  // The size is a power of 2.
  entries[logand(table.%newest - index, entries.size - 1)]
end function;

define function evict (table :: <dynamic-table>, maximum :: <integer>) => ()
  while (table.%size > maximum)
    let oldest = table.%count - 1;
    let entry = dynamic-entry(table, oldest);
    table.%size := table.%size - field-size(entry.head, entry.tail);
    table.%entries[logand(table.%newest - oldest, table.%entries.size - 1)] := #f;
    table.%count := oldest;
  end;
end function;

define function add-entry
    (table :: <dynamic-table>, name :: <byte-string>, value :: <byte-string>) => ()
  let nbytes = field-size(name, value);
  // A field that is too large for the table just empties it.
  evict(table, max(table.%maximum-size - nbytes, 0));
  if (nbytes <= table.%maximum-size)
    let count = table.%count;
    let entries = table.%entries;
    if (count == entries.size)
      let new :: <simple-object-vector> = make(<vector>, size: count * 2, fill: #f);
      for (i :: <integer> from 0 below count)
        new[count - 1 - i] := dynamic-entry(table, i);
      end;
      table.%entries := new;
      table.%newest := count - 1;
    end;
    let newest = logand(table.%newest + 1, table.%entries.size - 1);
    table.%entries[newest] := pair(name, value);
    table.%newest := newest;
    table.%count := count + 1;
    table.%size := table.%size + nbytes;
  end;
end function;

define function set-maximum-size (table :: <dynamic-table>, size :: <integer>) => ()
  table.%maximum-size := size;
  evict(table, size);
end function;


// --------------------------------------------------------------------------------
// Decoding

// There is one of these for each connection, because each header block may refer to fields in the
// earlier ones.
define sealed class <hpack-decoder> (<object>)
  constant slot %table :: <dynamic-table> = make(<dynamic-table>);
  // The largest size that the encoder may choose for the table.
  slot %limit :: <integer> = $default-table-size;
end class;

define function hpack-decoder-table-size
    (decoder :: <hpack-decoder>) => (size :: <integer>)
  decoder.%limit
end function;

define function hpack-decoder-table-size-setter
    (size :: <integer>, decoder :: <hpack-decoder>) => (size :: <integer>)
  decoder.%limit := size
end function;

// Call `receive` with the name and value of each field in a header block, and whether it must
// never be added to a table by anything that forwards it. The block must be complete. Returns
// #f if the fields are larger than `maximum-size`, and then `receive` isn't called for all of
// them.
define function decode-header-block
    (decoder :: <hpack-decoder>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>,
     receive :: <function>, #key maximum-size :: false-or(<integer>))
 => (complete? :: <boolean>)
  let table = decoder.%table;
  let total :: <integer> = 0;
  local
    method receive-field (name :: <byte-string>, value :: <byte-string>, sensitive? :: <boolean>)
      total := total + field-size(name, value);
      // Continue to the end even if there's too much, because the table must be right for the next
      // block.
      if (~maximum-size | total <= maximum-size)
        receive(name, value, sensitive?);
      end;
    end,
    // Decode a field that isn't in a table, although its name may be.
    method read-literal (pos :: <integer>, prefix-bits :: <integer>)
     => (name :: <byte-string>, value :: <byte-string>, next :: <integer>)
      let (index, next) = decode-integer(data, pos, epos, prefix-bits);
      let (name, next)
        = if (index == 0)
            decode-string(data, next, epos)
          else
            values(find-entry(table, index).head, next)
          end;
      let (value, next) = decode-string(data, next, epos);
      values(name, value, next)
    end,
    method loop (pos :: <integer>, start? :: <boolean>) => ()
      if (pos < epos)
        let byte :: <integer> = data[pos];
        case
          byte >= #x80 =>       // In a table
            let (index, next) = decode-integer(data, pos, epos, 7);
            let entry = find-entry(table, index);
            receive-field(entry.head, entry.tail, #f);
            loop(next, #f);
          byte >= #x40 =>       // To be added to the table
            let (name, value, next) = read-literal(pos, 6);
            add-entry(table, name, value);
            receive-field(name, value, #f);
            loop(next, #f);
          byte >= #x20 =>       // A new maximum size for the table
            let (size, next) = decode-integer(data, pos, epos, 5);
            if (~start?)
              hpack-error("the size of the table changes after the start of a header block");
            elseif (size > decoder.%limit)
              hpack-error("the size of the table, %d, is more than %d", size, decoder.%limit);
            end;
            set-maximum-size(table, size);
            loop(next, #t);
          otherwise =>          // Not to be added to the table
            let (name, value, next) = read-literal(pos, 4);
            receive-field(name, value, byte >= #x10);
            loop(next, #f);
        end;
      end;
    end;
  // The encoder has to acknowledge a smaller limit at the start of the next block.
  if (table.%maximum-size > decoder.%limit
        & ~(bpos < epos & logand(data[bpos], #xe0) == #x20))
    hpack-error("the size of the table wasn't reduced to %d", decoder.%limit);
  end;
  loop(bpos, #t);
  ~maximum-size | total <= maximum-size
end function;

// Return the field for an index from a header block.
define function find-entry
    (table :: <dynamic-table>, index :: <integer>) => (entry :: <pair>)
  if (index == 0 | index > $static-count + table.%count)
    hpack-error("invalid index %d in a header block", index);
  end;
  if (index <= $static-count)
    $static-table[index - 1]
  else
    dynamic-entry(table, index - $static-count - 1)
  end
end function;

define function truncated-error () => (will-never-return :: <bottom>)
  hpack-error("a header block ends too soon");
end function;

// No valid integer is anywhere near this, and anything less can't overflow.
define constant $maximum-hpack-integer :: <integer> = ash(1, 31) - 1;

// Decode an integer that starts in the low `prefix-bits` bits of the byte at `pos` (section 5.1).
define function decode-integer
    (data :: <byte-vector>, pos :: <integer>, epos :: <integer>, prefix-bits :: <integer>)
 => (n :: <integer>, next :: <integer>)
  if (pos >= epos)
    truncated-error();
  end;
  let mask = ash(1, prefix-bits) - 1;
  let prefix = logand(data[pos], mask);
  if (prefix < mask)
    values(prefix, pos + 1)
  else
    iterate loop (pos :: <integer> = pos + 1, n :: <integer> = mask, shift :: <integer> = 0)
      if (pos >= epos)
        truncated-error();
      end;
      let byte :: <integer> = data[pos];
      // This also limits the number of bytes, which could otherwise all be zero.
      if (shift > 28)
        hpack-error("an integer in a header block is too large");
      end;
      let n = n + ash(logand(byte, #x7f), shift);
      if (n > $maximum-hpack-integer)
        hpack-error("an integer in a header block is too large");
      end;
      if (byte >= #x80)
        loop(pos + 1, n, shift + 7)
      else
        values(n, pos + 1)
      end
    end
  end
end function;

define function decode-string
    (data :: <byte-vector>, pos :: <integer>, epos :: <integer>)
 => (string :: <byte-string>, next :: <integer>)
  let (nbytes, start) = decode-integer(data, pos, epos, 7);
  let next = start + nbytes;
  if (next > epos)
    truncated-error();
  end;
  let string = if (data[pos] >= #x80)
                 decode-huffman(data, start, next)
               else
                 let string :: <byte-string> = make(<byte-string>, size: nbytes);
                 copy-bytes(string, 0, data, start, nbytes);
                 string
               end;
  values(string, next)
end function;


// --------------------------------------------------------------------------------
// Encoding

// There is also one of these for each connection.
define sealed class <hpack-encoder> (<object>)
  constant slot %table :: <dynamic-table> = make(<dynamic-table>);
  // If the maximum size has changed since the last header block, the smallest it has been.
  slot %smallest-size :: false-or(<integer>) = #f;
end class;

define function hpack-encoder-table-size
    (encoder :: <hpack-encoder>) => (size :: <integer>)
  encoder.%table.%maximum-size
end function;

// This must not be more than the decoder allows. The decoder is told at the start of the next
// block.
define function hpack-encoder-table-size-setter
    (size :: <integer>, encoder :: <hpack-encoder>) => (size :: <integer>)
  let table = encoder.%table;
  if (size ~== table.%maximum-size)
    encoder.%smallest-size := min(size, encoder.%smallest-size | size);
    set-maximum-size(table, size);
  end;
  size
end function;

// Fields that usually have a different value each time, so adding them to the table would only
// push out others.
define constant $varying-names :: <string-table> = make(<string-table>);

for (name in #(":path", "age", "content-length", "content-range", "date", "etag", "expires",
               "if-modified-since", "if-none-match", "last-modified", "location", "range",
               "set-cookie"))
  $varying-names[name] := #t;
end;

// Fields that may contain a secret. If they were in a table, someone who can add other fields to
// the same connection and see the size of the result could guess it (section 7.1).
define constant $sensitive-names :: <string-table> = make(<string-table>);

for (name in #("authorization", "proxy-authorization"))
  $sensitive-names[name] := #t;
end;

// Call this at the start of each header block, before put-header-field.
define function start-header-block
    (encoder :: <hpack-encoder>, buffer :: <byte-buffer>) => ()
  let smallest = encoder.%smallest-size;
  if (smallest)
    let size = encoder.%table.%maximum-size;
    if (smallest < size)
      put-hpack-integer(buffer, smallest, #x20, 5);
    end;
    put-hpack-integer(buffer, size, #x20, 5);
    encoder.%smallest-size := #f;
  end;
end function;

// Add a field to the header block in `buffer`. The name must be in lowercase. If `sensitive?` is
// true the value is never put in a table.
define function put-header-field
    (encoder :: <hpack-encoder>, buffer :: <byte-buffer>, name :: <byte-string>,
     value :: <byte-string>, #key sensitive? :: <boolean>)
 => ()
  let sensitive? = sensitive? | element($sensitive-names, name, default: #f);
  let (index, value?) = find-field(encoder.%table, name, value);
  case
    value? & ~sensitive? =>
      put-hpack-integer(buffer, index, #x80, 7);
    sensitive? =>
      put-literal(buffer, index, name, value, #x10, 4);
    element($varying-names, name, default: #f) =>
      put-literal(buffer, index, name, value, 0, 4);
    otherwise =>
      put-literal(buffer, index, name, value, #x40, 6);
      add-entry(encoder.%table, name, value);
  end;
end function;

// Return the index to use for a field, and whether it's for the value as well as the name. The
// index is 0 if there is no field with the name.
define function find-field
    (table :: <dynamic-table>, name :: <byte-string>, value :: <byte-string>)
 => (index :: <integer>, value? :: <boolean>)
  let static = element($static-indexes, name, default: #f);
  local
    method find-static (i :: <integer>)
      if (i < $static-count & $static-table[i].head = name)
        if ($static-table[i].tail = value)
          values(i + 1, #t)
        else
          find-static(i + 1)
        end
      else
        find-dynamic(0, if (static) static + 1 else 0 end)
      end
    end,
    method find-dynamic (i :: <integer>, name-index :: <integer>)
      if (i == table.%count)
        values(name-index, #f)
      else
        let entry = dynamic-entry(table, i);
        if (entry.head = name)
          let index = $static-count + 1 + i;
          if (entry.tail = value)
            values(index, #t)
          else
            find-dynamic(i + 1, if (name-index == 0) index else name-index end)
          end
        else
          find-dynamic(i + 1, name-index)
        end
      end
    end;
  if (static) find-static(static) else find-dynamic(0, 0) end
end function;

define function put-literal
    (buffer :: <byte-buffer>, index :: <integer>, name :: <byte-string>, value :: <byte-string>,
     flags :: <integer>, prefix-bits :: <integer>)
 => ()
  put-hpack-integer(buffer, index, flags, prefix-bits);
  if (index == 0)
    put-hpack-string(buffer, name);
  end;
  put-hpack-string(buffer, value);
end function;

// Write an integer that starts in the low `prefix-bits` bits of a byte. `flags` are the
// other bits.
define function put-hpack-integer
    (buffer :: <byte-buffer>, n :: <integer>, flags :: <integer>, prefix-bits :: <integer>)
 => ()
  let mask = ash(1, prefix-bits) - 1;
  if (n < mask)
    put-byte(buffer, logior(flags, n));
  else
    put-byte(buffer, logior(flags, mask));
    iterate loop (n :: <integer> = n - mask)
      if (n < #x80)
        put-byte(buffer, n);
      else
        put-byte(buffer, logior(logand(n, #x7f), #x80));
        loop(ash(n, -7));
      end;
    end;
  end;
end function;

define function put-hpack-string (buffer :: <byte-buffer>, string :: <byte-string>) => ()
  let nbytes = huffman-size(string);
  if (nbytes < string.size)
    put-hpack-integer(buffer, nbytes, #x80, 7);
    put-huffman(buffer, string);
  else
    put-hpack-integer(buffer, string.size, 0, 7);
    put-string(buffer, string);
  end;
end function;
