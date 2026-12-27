Module: headlong-app-test-suite


// Write a configuration file and return its name.
define function write-config (#rest lines) => (file :: <string>)
  let file = merge-locators(as(<file-locator>, "server.toml"), test-temp-directory());
  with-open-file (stream = file, direction: #"output", if-exists: #"replace")
    write(stream, join(lines, "\n"));
  end;
  as(<string>, file)
end function;

define constant $listener-lines :: <string> = "[[listener]]\naddress = '127.0.0.1'\nport = 0\n";

define test test-load-config ()
  write-test-file("site/index.html", contents: "x");
  write-test-file("site/start.html", contents: "x");
  // This is the example in complete-plan.md, except for the directory, with all the other keys
  // added.
  let config
    = load-config(write-config("[server]",
                               "workers = 32",
                               "log-level = \"warning\"",
                               "access-log = \"access.log\"",
                               "access-log-format = \"common\"",
                               "[limits]",
                               "max-connections = 10000",
                               "request-head-bytes = 65536",
                               "request-body-bytes = 10485760",
                               "idle-timeout-seconds = 60",
                               "head-timeout-seconds = 10",
                               "body-timeout-seconds = 11",
                               "response-timeout-seconds = 12",
                               "[[listener]]",
                               "address = \"0.0.0.0\"",
                               "port = 8080",
                               "[[listener]]",
                               "address = \"::1\"",
                               "port = 0",
                               "[[host]]",
                               "names = [\"example.com\", \"www.example.com\"]",
                               "  [[host.directory]]",
                               "  url = \"/\"",
                               "  path = \"site\"",
                               "  index = [\"index.html\"]",
                               "  listing = false",
                               "  [[host.directory]]",
                               "  url = \"/other\"",
                               "  path = \"site\"",
                               "  index = [\"start.html\"]",
                               "  listing = true",
                               "  hidden-files = true",
                               "  cache-control = \"no-cache\"",
                               "[[host]]"));
  assert-equal(#("0.0.0.0:8080", "[::1]:0"), as(<list>, config.config-listeners));
  assert-equal($warn-level, config.config-log-level);
  assert-true(make-server(config));
end test;

define test test-invalid-config ()
  write-test-certificates(test-temp-directory());
  let host = "\n[[host]]\n[[host.directory]]\nurl = '/'\npath = '.'\n";
  // The text of a file, and how the message must start after the name of the file.
  for (item in list(list("a", ": line 1, column 2: expected '='"),
                    list("a = 1", ":1:1: unknown key \"a\" in the file; it may have host, limits,"
                           " listener and server"),
                    list("", ": there must be at least one [[listener]]"),
                    list($listener-lines, ": there must be at least one [[host]]"),
                    list("server = 1", ":1:1: \"server\" in the file must be a table"),
                    list("[listener]", ":1:2: \"listener\" in the file must be an array"),
                    list("listener = [1]", ":1:1: \"listener\" in the file must be an array"),
                    list("listener = ''", ":1:1: \"listener\" in the file must be an array"),
                    list("[[listener]]\nport = 80",
                         ": [[listener]] must have the key \"address\""),
                    list("[[listener]]\naddress = 'a'",
                         ": [[listener]] must have the key \"port\""),
                    list("[[listener]]\naddress = 'a'\nport = 65536",
                         ":3:1: \"port\" in [[listener]] must be an integer from 0 to 65535"),
                    list("[[listener]]\naddress = 'a'\nport = '80'",
                         ":3:1: \"port\" in [[listener]] must be an integer from 0 to 65535"),
                    list("[[listener]]\naddress = '[::1]'\nport = 1",
                         ":2:1: invalid address \"[::1]\""),
                    list("[[listener]]\naddress = 'a'\nport = 1\ncertificate = 'a'",
                         ":4:1: \"certificate\" needs \"key\""),
                    list("[[listener]]\naddress = 'a'\nport = 1\nkey = 'a'",
                         ":4:1: \"key\" needs \"certificate\""),
                    list(concatenate($listener-lines, "certificate = 'missing.crt'\nkey = 'a'\n",
                                     host),
                         ":4:1: can't load the certificate in "),
                    list(concatenate($listener-lines, "certificate = 'localhost.crt'\n",
                                     "key = 'other.key'\n", host),
                         ":4:1: can't use the key in "),
                    list(concatenate($listener-lines, "[[host]]\ncertificate = 'a'\nkey = 'b'"),
                         ":5:1: a [[host]] with a \"certificate\" must have \"names\""),
                    list(concatenate($listener-lines, "[[host]]\nnames = ['a']\n",
                                     "certificate = 'a'\nkey = 'b'"),
                         ":6:1: a [[host]] can have a \"certificate\" only if"),
                    list(concatenate($listener-lines, host, "x = 1"),
                         ":9:1: unknown key \"x\" in [[host.directory]]"),
                    list(concatenate($listener-lines, host, "listing = 1"),
                         ":9:1: \"listing\" in [[host.directory]] must be true or false"),
                    list(concatenate($listener-lines, host, "index = ''"),
                         ":9:1: \"index\" in [[host.directory]] must be an array of strings"),
                    list(concatenate($listener-lines, "[[host]]\nnames = []"),
                         ":5:1: \"names\" must have at least one name"),
                    list(concatenate($listener-lines, "[[host]]\nnames = ['a b']"),
                         ":5:1: \"a b\" is not a valid name for a virtual host"),
                    list(concatenate($listener-lines, "[[host]]\nnames = ['a']\n[[host]]\n",
                                     "names = ['A']"),
                         ":7:1: there is already a virtual host named a"),
                    list(concatenate($listener-lines, host, "[[host.directory]]\nurl = '/'\n",
                                     "path = '.'"),
                         ":10:1: "),
                    list(concatenate($listener-lines, "[[host]]\n[[host.directory]]\nurl = 'a'"),
                         ":6:1: invalid \"url\""),
                    list(concatenate($listener-lines, "[[host]]\n[[host.directory]]\nurl = '/'\n",
                                     "path = 'missing'"),
                         ":7:1: "),
                    list(concatenate($listener-lines, host, "[server]\nlog-level = 'all'"),
                         ":10:1: \"log-level\" in [server] must be one of \"trace\", \"debug\","
                           " \"info\", \"warning\" or \"error\""),
                    list(concatenate($listener-lines, host,
                                     "[server]\naccess-log-format = 'common'"),
                         ":10:1: \"access-log-format\" needs \"access-log\""),
                    list(concatenate($listener-lines, host, "[server]\nworkers = 0"),
                         ":10:1: \"workers\" in [server] must be an integer that is at"
                           " least 1"),
                    list(concatenate($listener-lines, host, "[limits]\nmax-connections = 0"),
                         ":10:1: \"max-connections\" in [limits] must be an integer that is at"
                           " least 1")))
    let file = write-config(item[0]);
    let message = block ()
                    make-server(load-config(file));
                    "no error"
                  exception (err :: <config-error>)
                    format-to-string("%s", err)
                  end;
    assert-true(starts-with?(message, concatenate(file, item[1])),
                "message for %= is right: %s", item[0], message);
  end;
  assert-signals(<config-error>, load-config("/nonexistent.toml"), "missing file is an error");
end test;
