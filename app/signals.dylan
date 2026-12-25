Module: headlong-app-internals
Synopsis: Waiting for signals


// This must be called before any other thread is started.
define C-function block-signals
  c-name: "headlong_block_signals";
end C-function;

define C-function wait-for-signal
  result number :: <C-int>;
  c-name: "headlong_wait_for_signal";
end C-function;
