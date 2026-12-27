Module: http-server-internals
Synopsis: The access log


// Workers add entries to buffers in memory, and another thread writes them to the file or stream
// a few times a second, so requests never wait for a disk.
//
// If there were only one buffer, its lock would be shared by all the workers. Instead there are
// several, and a connection always uses the same one. As a result, entries that were made at
// nearly the same time aren't always in order.

define constant <access-log-format> = one-of(#"common", #"combined");

define sealed class <access-log> (<object>)
  constant slot %file :: false-or(type-union(<string>, <locator>)) = #f,
    init-keyword: file:;
  constant slot %format :: <access-log-format> = #"combined",
    init-keyword: format:;
  slot %stream :: false-or(<stream>) = #f,
    init-keyword: stream:;
  constant slot %shards :: <simple-object-vector>
    = map-as(<simple-object-vector>, method (_) make(<log-shard>) end, range(below: 8));
  slot %writer :: false-or(<thread>) = #f;

  // For telling the writer to stop.
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %stop-notification :: <notification>; // See the comment about %changed in <http-server>.
  slot %stopping? :: <boolean> = #f;
end class;

define sealed class <log-shard> (<object>)
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %entries :: <byte-buffer> = make(<byte-buffer>);
  // How many entries were discarded because there was no more space.
  slot %discarded-count :: <integer> = 0;
end class;

define method initialize (log :: <access-log>, #key) => ()
  next-method();
  log.%stop-notification := make(<notification>, lock: log.%lock);
  if (~log.%file == ~log.%stream)
    server-error("an access log must have either a file or a stream");
  end;
end method;

// If the log can't be written as fast as requests are handled, or at all, entries are discarded
// when a shard has more than this.
define constant $shard-byte-limit :: <integer> = 1024 * 1024;

define constant $log-write-interval :: <real> = 0.2d0;

// `report` is called with a format string and arguments if there is an error in the writer.
define function start-access-log (log :: <access-log>, report :: <function>) => ()
  if (log.%writer | log.%stopping?)
    server-error("an access log can be used by only one server");
  end;
  if (log.%file)
    log.%stream := make(<file-stream>,
                        locator: as(<file-locator>, log.%file),
                        direction: #"output",
                        if-exists: #"append",
                        if-does-not-exist: #"create");
  end;
  log.%writer := make(<thread>,
                      name: "HTTP access log",
                      function: curry(run-log-writer, log, report));
end function;

// Write everything that has been logged, and close the file. All the connections must have been
// closed. Doesn't close a stream that was given by the application.
define function stop-access-log (log :: <access-log>) => ()
  with-lock (log.%lock)
    log.%stopping? := #t;
  end;
  release-all(log.%stop-notification);
  join-thread(log.%writer);
  log.%writer := #f;            // As in stop-server, so that the thread can be finalized.
end function;

define function run-log-writer (log :: <access-log>, report :: <function>) => ()
  // This buffer and those in the shards are exchanged, so none are ever allocated again except
  // to grow.
  let spare = make(<byte-buffer>);
  let failed? = #f;
  local method write-all ()
          block ()
            spare := write-shards(log, spare, report);
            failed? := #f;
          exception (err :: <error>)
            // Don't repeat it, because it's likely to happen every time.
            if (~failed?)
              report("error writing the access log: %s", error-message(err));
            end;
            failed? := #t;
          end;
        end;
  iterate loop ()
    let stopping? = with-lock (log.%lock)
                      if (~log.%stopping?)
                        wait-for(log.%stop-notification, timeout: $log-write-interval);
                      end;
                      log.%stopping?
                    end;
    write-all();
    if (~stopping?)
      loop();
    end;
  end;
  if (log.%file)
    block ()
      close(log.%stream);
    exception (err :: <error>)
      report("error closing the access log: %s", error-message(err));
    end;
  end;
end function;

define function write-shards
    (log :: <access-log>, spare :: <byte-buffer>, report :: <function>)
 => (spare :: <byte-buffer>)
  let stream = log.%stream;
  let any? = #f;
  for (shard :: <log-shard> in log.%shards)
    let discarded-count = 0;
    spare.byte-buffer-count := 0;
    let entries = with-lock (shard.%lock)
                    let entries = shard.%entries;
                    shard.%entries := spare;
                    discarded-count := shard.%discarded-count;
                    shard.%discarded-count := 0;
                    entries
                  end;
    spare := entries;
    if (discarded-count > 0)
      report("%d entries were discarded from the access log because it couldn't be written"
               " fast enough", discarded-count);
    end;
    if (entries.byte-buffer-count > 0)
      any? := #t;
      write(stream, byte-buffer-string(entries));
    end;
  end;
  if (any?)
    force-output(stream);
  end;
  spare
end function;

define function add-log-entry
    (shard :: <log-shard>, entry :: <byte-buffer>) => ()
  with-lock (shard.%lock)
    let entries = shard.%entries;
    if (entries.byte-buffer-count + entry.byte-buffer-count > $shard-byte-limit)
      shard.%discarded-count := shard.%discarded-count + 1;
    else
      put-bytes(entries, entry.byte-buffer-bytes, 0, entry.byte-buffer-count);
    end;
  end;
end function;

// Add the current request to the access log, if there is one, and if it hasn't been already.
define function log-request (conn :: <exchange>) => ()
  let log = conn.%server.%access-log;
  let request = conn.%request;
  if (log & ~request.%logged?)
    request.%logged? := #t;
    // Whatever was in the output buffer has been sent, so it can be used for this.
    let entry = conn.%response.%output;
    entry.byte-buffer-count := 0;
    put-log-entry(entry, log.%format, request, conn.%response);
    let shards = log.%shards;
    add-log-entry(shards[modulo(conn.%shard-number, shards.size)], entry);
  end;
end function;

// The format is one that programs for analyzing logs understand:
//
//   127.0.0.1 - - [10/Oct/2000:13:55:36 -0700] "GET /a HTTP/1.0" 200 2326 "referrer" "browser"
//
// The common format doesn't have the last two. The user name is always missing.
define function put-log-entry
    (entry :: <byte-buffer>, format :: <access-log-format>, request :: <request>,
     response :: <response>)
 => ()
  let valid? = request.%valid?;
  put-string(entry, request.request-client-address);
  put-string(entry, " - - [");
  put-string(entry, current-log-date());
  put-string(entry, "] \"");
  if (valid?)
    put-escaped(entry, request.request-method);
    put-string(entry, " ");
    put-escaped(entry, request.request-target);
    if (response.http2?)
      put-string(entry, " HTTP/2.0");
    else
      put-string(entry, " HTTP/1.");
      put-integer(entry, request.%minor-version, 10);
    end;
  else
    put-string(entry, "-");
  end;
  put-string(entry, "\" ");
  put-integer(entry, response.%status, 10);
  put-string(entry, " ");
  if (response.%sent-count > 0)
    put-integer(entry, response.%sent-count, 10);
  else
    put-string(entry, "-");
  end;
  if (format == #"combined")
    for (name in #("Referer", "User-Agent"))
      put-string(entry, " \"");
      put-escaped(entry, (valid? & request-header(request, name)) | "-");
      put-string(entry, "\"");
    end;
  end;
  put-string(entry, "\n");
end function;

// Without this a client could add false entries, or send control sequences to the terminal of
// someone reading the log.
define function put-escaped (buffer :: <byte-buffer>, string :: <byte-string>) => ()
  local method safe? (char)
          char >= ' ' & char <= '~' & char ~== '"' & char ~== '\\'
        end;
  if (every?(safe?, string))
    put-string(buffer, string);
  else
    for (char in string)
      if (safe?(char))
        put-string(buffer, make(<byte-string>, size: 1, fill: char));
      else
        let code = as(<integer>, char);
        put-string(buffer, if (code < 16) "\\x0" else "\\x" end);
        put-integer(buffer, code, 16);
      end;
    end;
  end;
end function;
