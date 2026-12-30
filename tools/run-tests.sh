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
  if [ -z "$GITHUB_ACTIONS" ]; then
    _build/bin/testworks-run --load "lib$library-test-suite.$ext" "$@" || status=1
    return
  fi
  # Only people who sign in can see the log, but anyone can see an annotation, so show what failed in
  # one. If no test failed it was a crash, so show the end of the output.
  log=$(mktemp)
  code=$({ { _build/bin/testworks-run --load "lib$library-test-suite.$ext" "$@" 2>&1
             echo $? >&3; } | tee "$log" >&2; } 3>&1)
  if [ "$code" != 0 ]; then
    status=1
    { sed -n '/^FAILED:/,$p' "$log" | grep . || tail -n 15 "$log"; } | head -n 60 | awk -v title=\
"$library-test-suite, HEADLONG_TEST_TLS=$HEADLONG_TEST_TLS, exit status $code" '
      { gsub(/%/, "%25"); gsub(/\r/, "%0D"); text = text $0 "%0A" }
      END { gsub(/,/, "%2C", title); print "::error title=" title "::" text }'
  fi
  rm -f "$log"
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
