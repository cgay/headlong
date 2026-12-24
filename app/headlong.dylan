Module: headlong
Synopsis: Command line HTTP server, configured by a TOML file

define constant $version = "0.1.0";

define function main () => ()
  // TODO: command line options and configuration.
  format-out("headlong %s\n", $version);
end function;

main();
