Module: headlong-app-internals
Synopsis: The command line


define constant $version :: <byte-string> = "0.1.0";

define constant $default-listener :: <byte-string> = "127.0.0.1:8080";

define function make-parser () => (parser :: <command-line-parser>)
  let parser = make(<command-line-parser>,
                    help: "HTTP server for files. Use either --config or --root.");
  add-option(parser,
             make(<parameter-option>,
                  names: #("config", "c"),
                  variable: "FILE",
                  help: "Get the configuration from this TOML file."));
  add-option(parser,
             make(<flag-option>,
                  names: "check",
                  help: "Check the configuration and exit, without starting the server."));
  add-option(parser,
             make(<parameter-option>,
                  names: #("root", "r"),
                  variable: "DIR",
                  help: "Serve this directory, without a configuration file."));
  add-option(parser,
             make(<repeated-parameter-option>,
                  names: #("listen", "l"),
                  variable: "HOST:PORT",
                  help: concatenate("Address to listen on, with --root. May be repeated. ["
                                      , $default-listener, "]")));
  add-option(parser,
             make(<flag-option>,
                  names: "version",
                  help: "Show the version and exit."));
  parser
end function;

// Do everything that the program does, given its arguments, and return the exit status. `wait` is
// called with the server after it has started, and the server is stopped when that returns.
define function run-headlong
    (arguments :: <sequence>, #key wait :: <function> = wait-until-signaled)
 => (status :: <integer>)
  let parser = make-parser();
  block (return)
    parse-command-line(parser, arguments);
    if (get-option-value(parser, "version"))
      format(*standard-output*, "headlong %s\n", $version);
      return(0);
    end;
    let config = get-config(parser);
    log-level(*log*) := config.%log-level;
    let server = make-server(config);
    if (get-option-value(parser, "check"))
      format(*standard-output*, "The configuration is valid.\n");
      return(0);
    end;
    block-signals();
    start-server(server);
    for (listener in config.%listeners, port in server.http-server-ports)
      // The port is different if the one in the configuration is 0.
      let address = listener.%address;
      log-info("listening on %s:%d%s", copy-sequence(address, end: last-colon(address)), port,
               if (listener.%certificate) " with TLS" else "" end);
    end;
    block ()
      wait(server);
    cleanup
      stop-server(server);
      log-info("stopped");
    end;
    0
  exception (err :: <abort-command-error>)
    // This is also signaled, with status 0, after showing the help.
    let message = condition-to-string(err);
    if (err.exit-status ~== 0 & ~empty?(message))
      format(*standard-error*, "headlong: %s\n", message);
    end;
    err.exit-status
  exception (err :: <error>)
    format(*standard-error*, "headlong: %s\n", err);
    1
  end
end function;

define function get-config (parser :: <command-line-parser>) => (config :: <config>)
  let file = get-option-value(parser, "config");
  let root = get-option-value(parser, "root");
  let listeners = get-option-value(parser, "listen");
  if (file)
    if (root | ~empty?(listeners))
      usage-error("--config can't be used together with --root or --listen");
    end;
    load-config(file)
  elseif (root)
    let directory = make(<directory-config>, options: vector(directory: root));
    make(<config>,
         listeners: map(curry(make, <listener-config>, address:),
                        if (empty?(listeners)) list($default-listener) else listeners end),
         hosts: list(make(<host-config>, names: #[], directories: list(directory))))
  else
    usage-error("either --config or --root is required; use --help for more")
  end
end function;

define function last-colon (listener :: <string>) => (index :: <integer>)
  iterate loop (i :: <integer> = listener.size - 1)
    if (listener[i] == ':') i else loop(i - 1) end
  end
end function;

define function wait-until-signaled (server :: <http-server>) => ()
  let number = wait-for-signal();
  log-info("received signal %d; stopping", number);
end function;
