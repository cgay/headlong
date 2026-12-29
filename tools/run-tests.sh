#!/bin/sh
# Run all the test suites, which must already be built, along with testworks-run. Runs every
# suite even if one fails. Arguments are passed to testworks-run.

cd "$(dirname "$0")/.." || exit 1

case "$(uname -s)" in
  Darwin) ext=dylib ;;
  *)      ext=so ;;
esac

status=0
for library in http-shared http-server http-client http2 toml headlong-app; do
  echo "== $library-test-suite"
  _build/bin/testworks-run --load "lib$library-test-suite.$ext" "$@" || status=1
done
exit $status
