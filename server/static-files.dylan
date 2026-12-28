Module: http-server-internals
Synopsis: Serving files


// --------------------------------------------------------------------------------
// Content types

define constant $default-content-type :: <byte-string> = "application/octet-stream";

// Maps file name extensions to content types.
define table $content-types :: <string-table>
  = { "aac"   => "audio/aac",
      "apng"  => "image/apng",
      "atom"  => "application/atom+xml",
      "avif"  => "image/avif",
      "bmp"   => "image/bmp",
      "bz2"   => "application/x-bzip2",
      "css"   => "text/css; charset=utf-8",
      "csv"   => "text/csv; charset=utf-8",
      "dylan" => "text/plain; charset=utf-8",
      "epub"  => "application/epub+zip",
      "flac"  => "audio/flac",
      "gif"   => "image/gif",
      "gz"    => "application/gzip",
      "htm"   => "text/html; charset=utf-8",
      "html"  => "text/html; charset=utf-8",
      "ico"   => "image/vnd.microsoft.icon",
      "ics"   => "text/calendar; charset=utf-8",
      "jpeg"  => "image/jpeg",
      "jpg"   => "image/jpeg",
      "js"    => "text/javascript; charset=utf-8",
      "json"  => "application/json",
      "m4a"   => "audio/mp4",
      "md"    => "text/markdown; charset=utf-8",
      "mjs"   => "text/javascript; charset=utf-8",
      "mp3"   => "audio/mpeg",
      "mp4"   => "video/mp4",
      "mpeg"  => "video/mpeg",
      "oga"   => "audio/ogg",
      "ogg"   => "audio/ogg",
      "ogv"   => "video/ogg",
      "otf"   => "font/otf",
      "pdf"   => "application/pdf",
      "png"   => "image/png",
      "rss"   => "application/rss+xml",
      "rst"   => "text/plain; charset=utf-8",
      "svg"   => "image/svg+xml",
      "tar"   => "application/x-tar",
      "tif"   => "image/tiff",
      "tiff"  => "image/tiff",
      "toml"  => "application/toml",
      "ttf"   => "font/ttf",
      "txt"   => "text/plain; charset=utf-8",
      "wasm"  => "application/wasm",
      "wav"   => "audio/wav",
      "webm"  => "video/webm",
      "webmanifest" => "application/manifest+json",
      "webp"  => "image/webp",
      "woff"  => "font/woff",
      "woff2" => "font/woff2",
      "xhtml" => "application/xhtml+xml",
      "xml"   => "application/xml",
      "xz"    => "application/x-xz",
      "zip"   => "application/zip",
      "zst"   => "application/zstd" };

define function content-type-for-file (file :: <string>) => (content-type :: <byte-string>)
  let dot = find-last(file, '.');
  let slash = find-last(file, '/');
  if (dot & (~slash | slash < dot))
    element($content-types, as-lowercase(copy-sequence(file, start: dot + 1)),
            default: $default-content-type)
  else
    $default-content-type
  end
end function;


// --------------------------------------------------------------------------------
// Sending a file

// The file-system library has its own class for this. Nothing else should see that.
define function file-modification-time (file :: <file-locator>) => (time :: <time>)
  let date = file-property(file, #"modification-date");
  compose-time(date.date-year, as(<month>, date.date-month), date.date-day,
               date.date-hours, date.date-minutes, date.date-seconds, date.date-microseconds,
               zone: make(<fixed-zone>, offset-seconds: date.date-time-zone-offset * 60))
end function;

// Respond with the contents of a file, or part of it if that's what the request asks for, or
// just a status if the client already has it. The handler may set header fields first.
define function send-file
    (request :: <request>, response :: <response>, file :: type-union(<string>, <locator>),
     #key content-type :: false-or(<byte-string>))
 => ()
  let file = as(<file-locator>, file);
  with-open-file (stream = file, element-type: <byte>)
    let size = file-property(file, #"size");
    let modified = file-modification-time(file);
    let (seconds, microseconds) = as-unix-time(modified);
    let etag = format-to-string("\"%x-%x\"", seconds * 1000000 + microseconds, size);
    // Header fields have only whole seconds.
    let modified = truncate-time(modified, $second);
    local method set-default (name, value)
            if (~response-header(response, name))
              response-header(response, name) := value;
            end;
          end;
    set-default("ETag", etag);
    set-default("Last-Modified", http-date(modified));
    set-default("Accept-Ranges", "bytes");
    let etag = response-header(response, "ETag");
    let get? = request.request-method = "GET";
    let status = (get? | request.%head?) & evaluate-conditions(request, etag, modified);
    if (status == $status-precondition-failed)
      set-error-response(response, status);
    elseif (status)
      response-status(response) := status;
    else
      let range = get? & request-header(request, "Range");
      let (kind, bpos, epos)
        = if (range & range-applicable?(request, etag, modified))
            parse-byte-range(range, size)
          else
            values(#"whole", 0, size)
          end;
      if (kind == #"unsatisfiable")
        set-error-response(response, $status-range-not-satisfiable);
        response-header(response, "Content-Range") := format-to-string("bytes */%d", size);
      else
        set-default("Content-Type",
                    content-type | content-type-for-file(as(<string>, file)));
        if (kind == #"part")
          response-status(response) := $status-partial-content;
          response-header(response, "Content-Range")
            := format-to-string("bytes %d-%d/%d", bpos, epos - 1, size);
          stream-position(stream) := bpos;
        end;
        response.%content-length := epos - bpos;
        if (~request.%head?)
          // If the file has become shorter since its size was found, this signals an error and
          // the connection is closed.
          write-from-stream(response, stream, epos - bpos);
        end;
      end;
    end;
  end;
end function;

// Return the status for a request with conditions that aren't met, or #f if they are, in the
// order given by RFC 9110, section 13.2.2. A date that isn't valid is ignored.
define function evaluate-conditions
    (request :: <request>, etag :: <byte-string>, modified :: <time>)
 => (status :: false-or(<integer>))
  local method date (name) => (date :: false-or(<time>))
          let value = request-header(request, name);
          value & parse-http-date(value)
        end;
  let if-match = request-header(request, "If-Match");
  let unmodified-since = ~if-match & date("If-Unmodified-Since");
  if ((if-match & ~etag-matches?(if-match, etag))
        | (unmodified-since & modified > unmodified-since))
    $status-precondition-failed
  else
    let if-none-match = request-header(request, "If-None-Match");
    let modified-since = ~if-none-match & date("If-Modified-Since");
    if ((if-none-match & etag-matches?(if-none-match, etag, weak?: #t))
          | (modified-since & modified <= modified-since))
      $status-not-modified
    end
  end
end function;

// Whether the client has the same version of the file as the one that it wants part of (RFC
// 9110, section 13.1.5). A date identifies a version only if the file wasn't modified within
// the last second, since it could be modified again without changing the date.
define function range-applicable?
    (request :: <request>, etag :: <byte-string>, modified :: <time>)
 => (applicable? :: <boolean>)
  let if-range = request-header(request, "If-Range");
  if (~if-range)
    #t
  elseif (member?('"', if-range))
    etag-matches?(if-range, etag)
  else
    let date = parse-http-date(if-range);
    date = modified & modified + $second < time-now()
  end
end function;


// --------------------------------------------------------------------------------
// Directories

// Serves the files in a directory and its subdirectories. The route must end with {path*}.
define sealed class <static-files> (<resource>)
  // An absolute path without symbolic links, ending with a slash.
  slot %directory :: <byte-string>;
  constant slot %index-files :: <sequence> = #("index.html"),
    init-keyword: index-files:;
  constant slot %listings? :: <boolean> = #f,
    init-keyword: listings?:;
  constant slot %hidden-files? :: <boolean> = #f,
    init-keyword: hidden-files?:;
  constant slot %cache-control :: false-or(<byte-string>) = #f,
    init-keyword: cache-control:;
end class;

define method initialize
    (files :: <static-files>, #key directory :: type-union(<string>, <locator>)) => ()
  next-method();
  let path = resolve-path(as(<string>, directory));
  if (~path | ~directory-path?(path))
    server-error("%s is not a directory", as(<string>, directory));
  end;
  files.%directory := path;
end method;

// Return an absolute path without symbolic links, or #f if there is no such file. The path of a
// directory ends with a slash.
define function resolve-path (path :: <string>) => (path :: false-or(<byte-string>))
  block ()
    as(<byte-string>, as(<string>, resolve-file(path)))
  exception (<file-system-error>)
    #f
  end
end function;

define function directory-path? (path :: <byte-string>) => (directory? :: <boolean>)
  path[path.size - 1] == '/'
end function;

define method respond-to-get
    (files :: <static-files>, request :: <request>, response :: <response>,
     #key path :: <sequence> = #())
 => ()
  let request-path = request.request-path;
  let slash? = request-path[request-path.size - 1] == '/';
  // If there's a slash at the end of the path, the last segment is empty.
  let names = if (slash? & ~empty?(path)) copy-sequence(path, end: path.size - 1) else path end;
  let file = every?(curry(valid-file-name?, files), names)
               & find-static-file(files, concatenate(files.%directory, join(names, "/")));
  if (~file)
    set-error-response(response, $status-not-found);
  elseif (~directory-path?(file))
    if (slash?)
      set-error-response(response, $status-not-found);
    else
      send-static-file(files, request, response, file);
    end;
  elseif (~slash?)
    // Otherwise relative links in the index wouldn't work. This can't be mistaken for a URL that
    // starts with a host, since a path with an empty segment at the start isn't valid.
    let query = request.request-query;
    send-redirect(response,
                  concatenate(request-path, "/", if (query) "?" else "" end, query | ""),
                  status: $status-moved-permanently);
  else
    let index = any?(method (name)
                       let index = find-static-file(files, concatenate(file, name));
                       index & ~directory-path?(index) & index
                     end,
                     files.%index-files);
    if (index)
      send-static-file(files, request, response, index);
    elseif (files.%listings?)
      send-listing(files, response, file, names);
    else
      set-error-response(response, $status-not-found);
    end;
  end;
end method;

// Whether a decoded segment of a path may be the name of a file. An empty one isn't valid,
// because each file should have only one path.
define function valid-file-name?
    (files :: <static-files>, name :: <byte-string>) => (valid? :: <boolean>)
  ~empty?(name)
    & name ~= "."
    & name ~= ".."
    & (files.%hidden-files? | name[0] ~== '.')
    & ~member?('/', name)
    & ~member?('\0', name)
end function;

// Return the resolved path of a file or directory, or #f if it doesn't exist or a symbolic link
// leads to somewhere outside of the directory being served.
define function find-static-file
    (files :: <static-files>, path :: <byte-string>) => (path :: false-or(<byte-string>))
  let path = resolve-path(path);
  path & starts-with?(path, files.%directory) & path
end function;

define function send-static-file
    (files :: <static-files>, request :: <request>, response :: <response>,
     file :: <byte-string>)
 => ()
  block ()
    if (files.%cache-control)
      response-header(response, "Cache-Control") := files.%cache-control;
    end;
    send-file(request, response, file);
  exception (err :: <file-system-error>)
    // It isn't readable, or was deleted just now. If part of it has been sent it's too late.
    if (response.%started?)
      error(err);
    end;
    set-error-response(response, $status-not-found);
  end;
end function;

define function html-escape (string :: <byte-string>) => (html :: <byte-string>)
  let parts = map(method (char)
                    select (char)
                      '&' => "&amp;";
                      '<' => "&lt;";
                      '>' => "&gt;";
                      '"' => "&quot;";
                      '\'' => "&#39;";
                      otherwise => make(<byte-string>, size: 1, fill: char);
                    end
                  end,
                  as(<list>, string));
  apply(concatenate, "", parts)
end function;

// `names` are those of the directories in the path of the request that lead to this one.
define function send-listing
    (files :: <static-files>, response :: <response>, directory :: <byte-string>,
     names :: <sequence>)
 => ()
  let entries = make(<stretchy-vector>);
  do-directory(method (_, name, type)
                 if (valid-file-name?(files, name))
                   // This follows links, and leaves out those that can't be served.
                   let path = find-static-file(files, concatenate(directory, name));
                   if (path)
                     add!(entries,
                          if (directory-path?(path)) concatenate(name, "/") else name end);
                   end;
                 end;
               end,
               directory);
  let title = html-escape(if (empty?(names)) "Index" else names.last end);
  response-header(response, "Content-Type") := "text/html; charset=utf-8";
  write(response, "<!DOCTYPE html>\n<html>\n<head><title>");
  write(response, title);
  write(response, "</title></head>\n<body>\n<h1>");
  write(response, title);
  write(response, "</h1>\n<ul>\n");
  if (~empty?(names))
    write(response, "<li><a href=\"../\">../</a></li>\n");
  end;
  for (entry in sort!(entries))
    write(response, "<li><a href=\"");
    write(response, percent-encode(entry, safe: "/"));
    write(response, "\">");
    write(response, html-escape(entry));
    write(response, "</a></li>\n");
  end;
  write(response, "</ul>\n</body>\n</html>\n");
end function;
