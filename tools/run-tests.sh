#!/bin/sh
# Run all the test suites, which must already be built, along with testworks-run. Runs every
# suite even if one fails. Arguments are passed to testworks-run.

cd "$(dirname "$0")/.." || exit 1

case "$(uname -s)" in
  Darwin) ext=dylib ;;
  *)      ext=so ;;
esac

status=0
run () {
  library=$1
  shift
  _build/bin/testworks-run --load "lib$library-test-suite.$ext" "$@" || status=1
}
for library in http-shared http-server http-client http2 toml headlong-app; do
  echo "== $library-test-suite"
  run $library "$@"
done
# Run most of the same tests again, but with https.
for library in http-server http-client; do
  echo "== $library-test-suite, with TLS"
  HEADLONG_TEST_TLS=1 run $library "$@"
done
echo "== http-client-test-suite, with HTTP/2"
HEADLONG_TEST_TLS=2 run http-client "$@"
exit $status
