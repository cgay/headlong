Module: http-shared-internals
Synopsis: Forms, both URL-encoded and multipart


// --------------------------------------------------------------------------------
// URL-encoded forms

// Parse a query, or a body whose type is application/x-www-form-urlencoded, adding to
// `parameters`. A name without '=' has an empty value.
define function parse-urlencoded-form
    (string :: <byte-string>, #key parameters :: <parameters> = make(<parameters>))
 => (parameters :: <parameters>)
  let count = string.size;
  iterate loop (bpos :: <integer> = 0)
    if (bpos < count)
      let epos = find-char(string, '&', bpos, count) | count;
      if (bpos < epos)
        let equals = find-char(string, '=', bpos, epos) | epos;
        add-parameter(parameters,
                      percent-decode(string, start: bpos, end: equals, plus?: #t),
                      percent-decode(string, start: min(equals + 1, epos), end: epos,
                                     plus?: #t));
      end;
      loop(epos + 1);
    end;
  end;
  parameters
end function;

// Return a string that parse-urlencoded-form would parse to the same thing.
define function format-urlencoded-form
    (parameters :: <parameters>) => (string :: <byte-string>)
  let parts = make(<stretchy-vector>);
  do-parameters(method (name :: <byte-string>, value :: <byte-string>)
                  if (~empty?(parts))
                    add!(parts, "&");
                  end;
                  add!(parts, percent-encode(name));
                  add!(parts, "=");
                  add!(parts, percent-encode(value));
                end,
                parameters);
  apply(concatenate, "", parts)
end function;


// --------------------------------------------------------------------------------
// Multipart forms (RFC 7578, and RFC 2046, section 5.1)

// The first line of a multipart body, and all the headers of a part, must fit in this.
define constant $multipart-buffer-bytes :: <integer> = 16384;

define constant $part-limits :: <http-limits>
  = make(<http-limits>, head-bytes: $multipart-buffer-bytes);

define constant <multipart-state>
  = one-of(#"in-part",          // Or before the first one
           #"after-delimiter",
           #"finished");

// Reads a multipart body. The message can be anything that read-body-bytes accepts.
define sealed class <multipart-reader> (<object>)
  constant slot %message :: <object>,
    required-init-keyword: message:;
  constant slot %delimiter :: <byte-string>,
    required-init-keyword: delimiter:;
  slot %state :: <multipart-state> = #"in-part";
  // The number of the current part, from 1. It tells whether a <form-part> is still current.
  slot %part-number :: <integer> = 0;
  // Bytes from the body are copied here, so that a delimiter is always all in one place.
  constant slot %buffer :: <byte-vector>
    = make(<byte-vector>, size: $multipart-buffer-bytes, fill: 0);
  slot %bpos :: <integer> = 0;
  slot %epos :: <integer> = 0;
  // What hasn't been copied of the last piece returned by read-body-bytes.
  slot %piece :: <byte-vector> = make(<byte-vector>, size: 0);
  slot %piece-bpos :: <integer> = 0;
  slot %piece-epos :: <integer> = 0;
end class;

// One field of a multipart form. Use read-body-bytes to get its value.
define sealed class <form-part> (<object>)
  constant slot %reader :: <multipart-reader>, required-init-keyword: reader:;
  constant slot %number :: <integer>, required-init-keyword: number:;
  constant slot %name :: <byte-string>, required-init-keyword: name:;
  constant slot %filename :: false-or(<byte-string>), required-init-keyword: filename:;
  constant slot %content-type :: <byte-string>, required-init-keyword: content-type:;
end class;

define function form-part-name (part :: <form-part>) => (name :: <byte-string>)
  part.%name
end function;

// This comes from the client, so it must not be used as the name of a file on the server.
define function form-part-filename
    (part :: <form-part>) => (filename :: false-or(<byte-string>))
  part.%filename
end function;

define function form-part-content-type
    (part :: <form-part>) => (content-type :: <byte-string>)
  part.%content-type
end function;

// Return a reader for the body of `message`, given the value of its Content-Type field.
define function make-multipart-reader
    (message :: <object>, content-type :: <byte-string>) => (reader :: <multipart-reader>)
  let (_, parameters) = parse-parameterized-value(content-type);
  let boundary = parameter-value(parameters, "boundary");
  if (~boundary | empty?(boundary) | boundary.size > 70)
    value-error("the boundary of a multipart body is missing or invalid");
  end;
  let reader = make(<multipart-reader>,
                    message: message,
                    delimiter: concatenate("\r\n--", boundary));
  // The CRLF is part of the delimiter, but there usually isn't one before the first part.
  reader.%buffer[0] := $cr;
  reader.%buffer[1] := $lf;
  reader.%epos := 2;
  reader
end function;

// Copy more of the body to the buffer. Signals an error if there isn't any more, because this is
// called only before the end of the last part has been found.
define function fill-buffer (reader :: <multipart-reader>) => ()
  let buffer = reader.%buffer;
  if (reader.%bpos > 0)
    // If the ranges overlap this still works, because it goes from low indices to high.
    let count = reader.%epos - reader.%bpos;
    for (from :: <integer> from reader.%bpos below reader.%epos, to :: <integer> from 0)
      buffer[to] := buffer[from];
    end;
    reader.%bpos := 0;
    reader.%epos := count;
  end;
  if (reader.%epos == buffer.size)
    value-error("the headers of a part of a multipart body are too large");
  end;
  if (reader.%piece-bpos == reader.%piece-epos)
    let (data, bpos, epos) = read-body-bytes(reader.%message);
    if (bpos == epos)
      value-error("a multipart body is incomplete");
    end;
    reader.%piece := data;
    reader.%piece-bpos := bpos;
    reader.%piece-epos := epos;
  end;
  let count = min(buffer.size - reader.%epos, reader.%piece-epos - reader.%piece-bpos);
  copy-bytes(buffer, reader.%epos, reader.%piece, reader.%piece-bpos, count);
  reader.%epos := reader.%epos + count;
  reader.%piece-bpos := reader.%piece-bpos + count;
end function;

// Return the index of the next delimiter in the buffer, if all of it is there.
define function find-delimiter
    (reader :: <multipart-reader>) => (index :: false-or(<integer>))
  let buffer = reader.%buffer;
  let delimiter = reader.%delimiter;
  let count :: <integer> = delimiter.size;
  let last :: <integer> = reader.%epos - count;
  iterate loop (i :: <integer> = reader.%bpos)
    if (i <= last)
      if (buffer[i] == $cr & bytes-equal?(buffer, i, i + count, delimiter))
        i
      else
        loop(i + 1)
      end
    end
  end
end function;

// Return the bounds in the buffer of the next piece of the current part. It's empty only at the
// end of the part.
define function read-part-bytes
    (reader :: <multipart-reader>) => (bpos :: <integer>, epos :: <integer>)
  iterate loop ()
    let bpos = reader.%bpos;
    if (reader.%state ~== #"in-part")
      values(bpos, bpos)
    else
      let index = find-delimiter(reader);
      if (index == bpos)
        reader.%bpos := bpos + reader.%delimiter.size;
        reader.%state := #"after-delimiter";
        loop()
      else
        // Without a delimiter, there may still be the start of one at the end of the buffer.
        let epos = index | (reader.%epos - reader.%delimiter.size + 1);
        if (epos > bpos)
          reader.%bpos := epos;
          values(bpos, epos)
        else
          fill-buffer(reader);
          loop()
        end
      end
    end
  end
end function;

define sealed method read-body-bytes
    (part :: <form-part>)
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
  let reader = part.%reader;
  if (part.%number ~== reader.%part-number)
    error(make(<http-error>,
               format-string: "a part of a form can't be read after moving to the next one"));
  end;
  let (bpos, epos) = read-part-bytes(reader);
  values(reader.%buffer, bpos, epos)
end method;

// Skip any of the current part that hasn't been read, and return the next part, or #f if there
// isn't one.
define function next-form-part
    (reader :: <multipart-reader>) => (part :: false-or(<form-part>))
  iterate skip ()
    let (bpos, epos) = read-part-bytes(reader);
    if (bpos < epos)
      skip();
    end;
  end;
  reader.%part-number := reader.%part-number + 1;
  if (reader.%state == #"after-delimiter")
    let buffer = reader.%buffer;
    iterate loop ()
      if (reader.%epos - reader.%bpos < 2)
        fill-buffer(reader);
        loop();
      end;
    end;
    let dash = as(<integer>, '-');
    if (buffer[reader.%bpos] == dash & buffer[reader.%bpos + 1] == dash)
      reader.%state := #"finished"; // Anything that follows is to be ignored.
      #f
    else
      reader.%state := #"in-part";
      parse-part-head(reader)
    end
  end
end function;

define function parse-part-head (reader :: <multipart-reader>) => (part :: <form-part>)
  let buffer = reader.%buffer;
  // The delimiter may be followed by blanks. If anything else is there it isn't valid.
  iterate loop ()
    let pos = skip-blanks(buffer, reader.%bpos, reader.%epos);
    if (reader.%epos - pos < 2)
      fill-buffer(reader);
      loop();
    elseif (buffer[pos] == $cr & buffer[pos + 1] == $lf)
      reader.%bpos := pos + 2;
    else
      value-error("invalid delimiter in a multipart body");
    end;
  end;
  let fields = make(<header-fields>);
  iterate loop ()
    let next = block ()
                 let bpos = reader.%bpos;
                 let next = find-section-end(buffer, bpos, bpos, reader.%epos);
                 if (next)
                   clear-fields(fields, buffer);
                   parse-field-lines(fields, buffer, bpos, $part-limits, #f);
                 end;
                 next
               exception (<http-parse-error>)
                 value-error("invalid headers in a multipart body");
               end;
    if (next)
      reader.%bpos := next;
    else
      fill-buffer(reader);
      loop();
    end;
  end;
  let (disposition, parameters)
    = parse-parameterized-value(header-value(fields, "Content-Disposition") | "");
  let name = parameter-value(parameters, "name");
  if (disposition ~= "form-data" | ~name)
    value-error("a part of a multipart form has no name");
  end;
  // An empty part is one whose delimiter follows immediately after the blank line. The CRLF at
  // the start of the delimiter is then separate from the blank line, so nothing special is
  // needed.
  make(<form-part>,
       reader: reader,
       number: reader.%part-number,
       name: name,
       filename: parameter-value(parameters, "filename"),
       content-type: header-value(fields, "Content-Type") | "text/plain")
end function;
