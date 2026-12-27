Module: headlong-app-internals
Synopsis: The configuration file


// The message includes the name of the file, and the line and column if there is one.
define sealed class <config-error> (<simple-error>)
end class;

// What the file says, after checking it.
define sealed class <config> (<object>)
  constant slot %listeners :: <sequence>, required-init-keyword: listeners:;
  constant slot %log-level :: <log-level> = $info-level, init-keyword: log-level:;
  // Keyword arguments for <http-server>
  constant slot %server-options :: <sequence> = #[], init-keyword: server-options:;
  constant slot %hosts :: <sequence>, required-init-keyword: hosts:;
  constant slot %http2? :: <boolean> = #t, init-keyword: http2?:;
end class;

// Return the address of each listener, in the form that <http-server> needs.
define function config-listeners (config :: <config>) => (listeners :: <sequence>)
  map(%address, config.%listeners)
end function;

define function config-log-level (config :: <config>) => (level :: <log-level>)
  config.%log-level
end function;

define sealed class <listener-config> (<object>)
  constant slot %address :: <string>, required-init-keyword: address:; // "host:port"
  constant slot %certificate :: false-or(<certificate-config>) = #f, init-keyword: certificate:;
end class;

// The files for one server name, or for the listener itself.
define sealed class <certificate-config> (<object>)
  constant slot %certificate-file :: <file-locator>, required-init-keyword: certificate-file:;
  constant slot %key-file :: <file-locator>, required-init-keyword: key-file:;
  // Call this with a condition to signal an error that says where the names of the files are.
  constant slot %report :: <function>, required-init-keyword: report:;
end class;

define sealed class <host-config> (<object>)
  constant slot %names :: <sequence>, required-init-keyword: names:; // Empty for the default host
  constant slot %directories :: <sequence>, required-init-keyword: directories:;
  // Call this with a condition to signal an error that says where the names are.
  constant slot %report :: <function> = error, init-keyword: report:;
  constant slot %certificate :: false-or(<certificate-config>) = #f, init-keyword: certificate:;
end class;

define sealed class <directory-config> (<object>)
  constant slot %url :: <byte-string> = "/", init-keyword: url:;
  // Keyword arguments for <static-files>
  constant slot %options :: <sequence>, required-init-keyword: options:;
  constant slot %report-url :: <function> = error, init-keyword: report-url:;
  constant slot %report-path :: <function> = error, init-keyword: report-path:;
end class;


// --------------------------------------------------------------------------------
// Reading tables

// One table in the file.
define sealed class <section> (<object>)
  constant slot %file :: <string>, required-init-keyword: file:;
  constant slot %positions :: <toml-positions>, required-init-keyword: positions:;
  constant slot %table :: <string-table>, required-init-keyword: table:;
  constant slot %name :: <string>, required-init-keyword: name:; // For messages
end class;

// Signal an error for one of the keys in a section, which need not be there.
define function key-error
    (section :: <section>, key :: <string>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  let (line, column) = toml-key-position(section.%positions, section.%table, key);
  let place = if (line)
                format-to-string("%s:%d:%d", section.%file, line, column)
              else
                section.%file
              end;
  error(make(<config-error>,
             format-string: concatenate("%s: ", format-string),
             format-arguments: concatenate(list(place), format-arguments)))
end function;

// Return a function that signals an error for a key with the message of another condition.
define function key-reporter (section :: <section>, key :: <string>) => (report :: <function>)
  method (condition :: <condition>)
    key-error(section, key, "%s", condition)
  end
end function;

define function check-keys (section :: <section>, allowed :: <sequence>) => ()
  for (key in sort(key-sequence(section.%table)))
    if (~member?(key, allowed, test: \=))
      key-error(section, key, "unknown key \"%s\" in %s; it may have %s", key, section.%name,
                join(allowed, ", ", conjunction: " and "));
    end;
  end;
end function;

// Return the value for a key, or `default` if it isn't there. `expected` says what it must be, for
// use in a message if `ok?` returns false.
define function get-value
    (section :: <section>, key :: <string>, ok? :: <function>, expected :: <string>,
     #key default = #f)
 => (value :: <object>)
  let value = element(section.%table, key, default: $unfound);
  if (value == $unfound)
    default
  elseif (ok?(value))
    value
  else
    key-error(section, key, "\"%s\" in %s must be %s", key, section.%name, expected)
  end
end function;

define function require-key (section :: <section>, key :: <string>, value :: <object>) => ()
  if (~value)
    key-error(section, key, "%s must have the key \"%s\"", section.%name, key);
  end;
end function;

// Return whether a value is an array in TOML. Strings are vectors too.
define function array? (value :: <object>) => (array? :: <boolean>)
  instance?(value, <vector>) & ~instance?(value, <string>)
end function;

define function get-string
    (section :: <section>, key :: <string>) => (string :: false-or(<byte-string>))
  get-value(section, key, method (value) instance?(value, <string>) & ~empty?(value) end,
            "a string that isn't empty")
end function;

define function get-strings
    (section :: <section>, key :: <string>) => (strings :: false-or(<sequence>))
  local method string? (value)
          instance?(value, <string>) & ~empty?(value)
        end;
  get-value(section, key, method (value) array?(value) & every?(string?, value) end,
            "an array of strings that aren't empty")
end function;

define function get-boolean
    (section :: <section>, key :: <string>, #key default :: <boolean>) => (value :: <boolean>)
  get-value(section, key, rcurry(instance?, <boolean>), "true or false", default: default)
end function;

define function get-integer
    (section :: <section>, key :: <string>, low :: <integer>, high :: <integer>)
 => (n :: false-or(<integer>))
  get-value(section, key,
            method (value) instance?(value, <integer>) & low <= value & value <= high end,
            if (high == $maximum-integer)
              format-to-string("an integer that is at least %d", low)
            else
              format-to-string("an integer from %d to %d", low, high)
            end)
end function;

// Return the section for a table, or #f if there isn't one.
define function get-section
    (section :: <section>, key :: <string>) => (section :: false-or(<section>))
  let table = get-value(section, key, rcurry(instance?, <string-table>), "a table");
  table & make(<section>,
               file: section.%file, positions: section.%positions, table: table,
               name: concatenate("[", key, "]"))
end function;

// Return a section for each member of an array of tables. `name` is how to refer to them.
define function get-sections
    (section :: <section>, key :: <string>, name :: <string>) => (sections :: <sequence>)
  let tables = get-value(section, key,
                         method (value)
                           array?(value) & every?(rcurry(instance?, <string-table>), value)
                         end,
                         "an array of tables", default: #[]);
  map(method (table)
        make(<section>,
             file: section.%file, positions: section.%positions, table: table, name: name)
      end,
      tables)
end function;


// --------------------------------------------------------------------------------
// The parts of the file

define function load-config (file :: <string>) => (config :: <config>)
  let (table, positions)
    = block ()
        with-open-file (stream = file)
          parse-toml(stream)
        end
      exception (err :: type-union(<toml-error>, <file-system-error>))
        error(make(<config-error>,
                   format-string: "%s: %s", format-arguments: list(file, err)))
      end;
  let section = make(<section>,
                     file: file, positions: positions, table: table, name: "the file");
  // Relative names of files are relative to the directory that has the configuration file.
  let directory = as(<file-locator>, file).locator-directory;
  local method resolve (class :: <class>, name :: <string>) => (locator :: <locator>)
          let locator = as(class, name);
          if (directory) merge-locators(locator, directory) else locator end
        end;
  check-keys(section, #("host", "limits", "listener", "server"));
  let server = get-section(section, "server");
  let limits = get-section(section, "limits");
  let listeners = map(rcurry(parse-listener, resolve),
                      get-sections(section, "listener", "[[listener]]"));
  if (empty?(listeners))
    key-error(section, "listener", "there must be at least one [[listener]]");
  end;
  let tls? = any?(%certificate, listeners) & #t;
  let hosts = map(rcurry(parse-host, resolve, tls?), get-sections(section, "host", "[[host]]"));
  if (empty?(hosts))
    key-error(section, "host", "there must be at least one [[host]]");
  end;
  make(<config>,
       listeners: listeners,
       hosts: hosts,
       log-level: if (server) parse-log-level(server) else $info-level end,
       http2?: ~server | get-boolean(server, "http2", default: #t),
       server-options: concatenate(if (server) parse-server(server, resolve) else #[] end,
                                   if (limits) parse-limits(limits) else #[] end))
end function;

define constant $log-levels :: <sequence>
  = list(pair("trace", $trace-level),
         pair("debug", $debug-level),
         pair("info", $info-level),
         pair("warning", $warn-level),
         pair("error", $error-level));

define function parse-log-level (section :: <section>) => (level :: <log-level>)
  tail(parse-choice(section, "log-level", $log-levels) | #(#f . #f)) | $info-level
end function;

// Return the member of `choices`, which are pairs, whose head is the value for a key.
define function parse-choice
    (section :: <section>, key :: <string>, choices :: <sequence>)
 => (choice :: false-or(<pair>))
  local method find-choice (value)
          find-element(choices, method (choice) choice.head = value end)
        end;
  let value = get-value(section, key, find-choice,
                        format-to-string("one of %s",
                                         join(map(method (choice)
                                                    concatenate("\"", choice.head, "\"")
                                                  end,
                                                  choices),
                                              ", ", conjunction: " or ")));
  value & find-choice(value)
end function;

define function parse-server
    (section :: <section>, resolve :: <function>) => (options :: <sequence>)
  check-keys(section, #("access-log", "access-log-format", "http2",
                        "http2-direct", "log-level", "workers"));
  let access-log = get-string(section, "access-log");
  let log-format = parse-choice(section, "access-log-format",
                                #(#("combined" . #"combined"), #("common" . #"common")));
  if (log-format & ~access-log)
    key-error(section, "access-log-format", "\"access-log-format\" needs \"access-log\"");
  end;
  let workers = get-integer(section, "workers", 1, $maximum-integer);
  concatenate(
    if (workers) vector(workers: workers) else #[] end,
    vector(http2-direct?: get-boolean(section, "http2-direct", default: #f)),
    if (access-log)
      vector(access-log: make(<access-log>,
                              file: resolve(<file-locator>, access-log),
                              format: if (log-format) log-format.tail else #"combined" end))
    else
      #[]
    end)
end function;

define function parse-limits (section :: <section>) => (options :: <sequence>)
  let options = make(<stretchy-vector>);
  local method add-integer (key, keyword, options, low, #key high = $maximum-integer)
          let value = get-integer(section, key, low, high);
          if (value)
            add!(options, keyword);
            add!(options, value);
          end;
        end;
  check-keys(section, #("body-timeout-seconds", "head-timeout-seconds", "idle-timeout-seconds",
                        "max-connections", "request-body-bytes", "request-head-bytes",
                        "response-timeout-seconds"));
  add-integer("max-connections", maximum-connections:, options, 1);
  add-integer("idle-timeout-seconds", idle-timeout:, options, 1);
  add-integer("head-timeout-seconds", head-timeout:, options, 1);
  add-integer("body-timeout-seconds", body-timeout:, options, 1);
  add-integer("response-timeout-seconds", response-timeout:, options, 1);
  let limits = make(<stretchy-vector>);
  // The buffer for the head can't be any larger than this.
  add-integer("request-head-bytes", head-bytes:, limits, 1024, high: 65536);
  add-integer("request-body-bytes", body-bytes:, limits, 0);
  if (~empty?(limits))
    add!(options, limits:);
    add!(options, apply(make, <http-limits>, limits));
  end;
  options
end function;

define function parse-listener
    (section :: <section>, resolve :: <function>) => (listener :: <listener-config>)
  check-keys(section, #("address", "certificate", "key", "port"));
  let address = get-string(section, "address");
  require-key(section, "address", address);
  let port = get-integer(section, "port", 0, 65535);
  require-key(section, "port", port);
  if (any?(rcurry(member?, "[]/ "), address))
    key-error(section, "address", "invalid address \"%s\"; it must be a host name or an IP"
                " address, without the port", address);
  end;
  make(<listener-config>,
       address: format-to-string(if (member?(':', address)) "[%s]:%d" else "%s:%d" end,
                                 address, port),
       certificate: parse-certificate(section, resolve))
end function;

define function parse-certificate
    (section :: <section>, resolve :: <function>)
 => (certificate :: false-or(<certificate-config>))
  let certificate = get-string(section, "certificate");
  let key = get-string(section, "key");
  if (certificate & ~key)
    key-error(section, "certificate", "\"certificate\" needs \"key\"");
  elseif (key & ~certificate)
    key-error(section, "key", "\"key\" needs \"certificate\"");
  end;
  certificate
    & make(<certificate-config>,
           certificate-file: resolve(<file-locator>, certificate),
           key-file: resolve(<file-locator>, key),
           report: key-reporter(section, "certificate"))
end function;

define function parse-host
    (section :: <section>, resolve :: <function>, tls? :: <boolean>) => (host :: <host-config>)
  check-keys(section, #("certificate", "directory", "key", "names"));
  let names = get-strings(section, "names");
  if (names & empty?(names))
    key-error(section, "names", "\"names\" must have at least one name; leave it out for the"
                " host that is used for all other names");
  end;
  let certificate = parse-certificate(section, resolve);
  if (certificate & ~names)
    key-error(section, "certificate", "a [[host]] with a \"certificate\" must have \"names\"; the"
                " certificate for all other names belongs in [[listener]]");
  elseif (certificate & ~tls?)
    key-error(section, "certificate", "a [[host]] can have a \"certificate\" only if a"
                " [[listener]] has one");
  end;
  let directories = map(rcurry(parse-directory, resolve),
                        get-sections(section, "directory", "[[host.directory]]"));
  make(<host-config>,
       names: names | #[], directories: directories, certificate: certificate,
       report: key-reporter(section, "names"))
end function;

define function parse-directory
    (section :: <section>, resolve :: <function>) => (directory :: <directory-config>)
  check-keys(section, #("cache-control", "hidden-files", "index", "listing", "path", "url"));
  let url = get-string(section, "url");
  require-key(section, "url", url);
  if (url[0] ~== '/' | any?(rcurry(member?, "{}?#"), url))
    key-error(section, "url", "invalid \"url\"; it must be a path that starts with a slash");
  end;
  let path = get-string(section, "path");
  require-key(section, "path", path);
  let options = make(<stretchy-vector>);
  local method add-option (keyword, value)
          if (value)
            add!(options, keyword);
            add!(options, value);
          end;
        end;
  add-option(directory:, resolve(<directory-locator>, path));
  add-option(index-files:, get-strings(section, "index"));
  add-option(listings?:, get-boolean(section, "listing"));
  add-option(hidden-files?:, get-boolean(section, "hidden-files"));
  add-option(cache-control:, get-string(section, "cache-control"));
  make(<directory-config>,
       url: url, options: options,
       report-url: key-reporter(section, "url"),
       report-path: key-reporter(section, "path"))
end function;


// --------------------------------------------------------------------------------
// Making the server

// This also finds mistakes that need more than looking at the file, such as directories that don't
// exist.
define function make-server (config :: <config>) => (server :: <http-server>)
  let server = apply(make, <http-server>,
                     listeners: make-listeners(config), config.%server-options);
  for (host in config.%hosts)
    let router = if (empty?(host.%names))
                   server
                 else
                   call-with-report(host.%report,
                                    method () add-virtual-host(server, host.%names) end)
                 end;
    for (directory in host.%directories)
      let files = call-with-report(directory.%report-path,
                                   method () apply(make, <static-files>, directory.%options) end);
      let url = directory.%url;
      let slash = if (ends-with?(url, "/")) "" else "/" end;
      call-with-report(directory.%report-url,
                       method ()
                         add-route(router, concatenate(url, slash, "{path*}"), files);
                       end);
    end;
  end;
  server
end function;

// Return the listeners in the form that <http-server> needs. Each that has a certificate also gets
// those of the hosts, and a client is sent the one for the name that it asks for.
define function make-listeners (config :: <config>) => (listeners :: <sequence>)
  let host-contexts = make(<stretchy-vector>); // Pairs of a name and a context
  for (host in config.%hosts)
    if (host.%certificate)
      let context = make-context(host.%certificate, config.%http2?);
      for (name in host.%names)
        add!(host-contexts, pair(name, context));
      end;
    end;
  end;
  map(method (listener :: <listener-config>)
        if (listener.%certificate)
          let context = make-context(listener.%certificate, config.%http2?);
          for (item in host-contexts)
            add-server-name(context, item.head, item.tail);
          end;
          make(<tls-listener>, address: listener.%address, context: context)
        else
          listener.%address
        end
      end,
      config.%listeners)
end function;

define function make-context
    (certificate :: <certificate-config>, http2? :: <boolean>)
 => (context :: <tls-server-context>)
  call-with-report(certificate.%report,
                   method ()
                     make(<tls-server-context>,
                          certificate-file: certificate.%certificate-file,
                          key-file: certificate.%key-file,
                          protocols: if (http2?) #("h2", "http/1.1") else #("http/1.1") end)
                   end)
end function;

// Call `fn`, and if there is an error call `report` with it. That signals a different one.
define function call-with-report (report :: <function>, fn :: <function>) => (value :: <object>)
  block ()
    fn()
  exception (err :: type-union(<http-server-error>, <file-system-error>, <tls-error>))
    report(err)
  end
end function;
