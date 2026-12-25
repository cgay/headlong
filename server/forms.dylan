Module: http-server-internals
Synopsis: Reading forms from request bodies


// A file that was uploaded as part of a form.
define sealed class <form-file> (<object>)
  constant slot %name :: <byte-string>, required-init-keyword: name:;
  constant slot %filename :: <byte-string>, required-init-keyword: filename:;
  constant slot %content-type :: <byte-string>, required-init-keyword: content-type:;
  constant slot %contents :: <byte-vector>, required-init-keyword: contents:;
end class;

define function form-file-name (file :: <form-file>) => (name :: <byte-string>)
  file.%name
end function;

define function form-file-filename (file :: <form-file>) => (filename :: <byte-string>)
  file.%filename
end function;

define function form-file-content-type (file :: <form-file>) => (content-type :: <byte-string>)
  file.%content-type
end function;

define function form-file-contents (file :: <form-file>) => (contents :: <byte-vector>)
  file.%contents
end function;

// Read the body of a request or a part of a form into `buffer`, replacing what's there. Signals
// an error if there's more than `limit` bytes.
define function read-whole-body
    (message :: <object>, buffer :: <byte-buffer>, limit :: <integer>) => ()
  buffer.byte-buffer-count := 0;
  iterate loop ()
    let (data, bpos, epos) = read-body-bytes(message);
    if (bpos < epos)
      if (buffer.byte-buffer-count + epos - bpos > limit)
        form-too-large();
      end;
      put-bytes(buffer, data, bpos, epos);
      loop();
    end;
  end;
end function;

define function form-too-large () => (will-never-return :: <bottom>)
  http-status-error($status-content-too-large, "the form is too large")
end function;

// Read a whole form. The limit is for the names and values together, to prevent a client from
// using up all the memory.
define function request-form
    (request :: <request>, #key maximum-bytes :: <integer> = 1024 * 1024)
 => (parameters :: <parameters>, files :: <sequence>)
  let content-type = parse-parameterized-value(request-header(request, "Content-Type") | "");
  let files = make(<stretchy-vector>);
  let buffer = make(<byte-buffer>);
  if (content-type = "application/x-www-form-urlencoded")
    read-whole-body(request, buffer, maximum-bytes);
    values(with-valid-values parse-urlencoded-form(byte-buffer-string(buffer)) end, files)
  else
    let parameters = make(<parameters>);
    let remaining = maximum-bytes;
    do-form-parts(method (part :: <form-part>)
                    let name = part.form-part-name;
                    let filename = part.form-part-filename;
                    // Count the names, so that there can't be many parts with no contents.
                    remaining := remaining - name.size - (filename | "").size - 1;
                    if (remaining < 0)
                      form-too-large();
                    end;
                    read-whole-body(part, buffer, remaining);
                    remaining := remaining - buffer.byte-buffer-count;
                    if (filename)
                      let contents
                        = copy-sequence(buffer.byte-buffer-bytes, end: buffer.byte-buffer-count);
                      add!(files,
                           make(<form-file>,
                                name: name,
                                filename: filename,
                                content-type: part.form-part-content-type,
                                contents: contents));
                    else
                      add-parameter(parameters, name, byte-buffer-string(buffer));
                    end;
                  end,
                  request);
    values(parameters, files)
  end
end function;

// Call `fn` with each part of a multipart form, in order, without reading the whole form into
// memory. The part is valid only until `fn` returns.
define function do-form-parts (fn :: <function>, request :: <request>) => ()
  let field-value = request-header(request, "Content-Type") | "";
  if (parse-parameterized-value(field-value) ~= "multipart/form-data")
    http-status-error($status-unsupported-media-type, "the request body isn't a form");
  end;
  with-valid-values
    let reader = make-multipart-reader(request, field-value);
    iterate loop ()
      let part = next-form-part(reader);
      if (part)
        fn(part);
        loop();
      end;
    end;
  end;
end function;
