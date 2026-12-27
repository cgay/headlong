Module: http-test-certificates
Synopsis: Certificates and keys for the tests only

// The keys are public, so nothing must ever trust these certificates. Each is its own authority,
// and is valid for 100 years. To make another:
//
//   openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 36500 \
//     -subj /CN=other.test -addext "subjectAltName=DNS:other.test" -keyout x.key -out x.crt


// For localhost and 127.0.0.1
define constant $localhost-certificate :: <string>
  = join(#("-----BEGIN CERTIFICATE-----",
           "MIIBmzCCAUGgAwIBAgIUN7FRrttfQuyY9DsJtJXabnHrzGQwCgYIKoZIzj0EAwIw",
           "FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIyNzAyMzExOVoYDzIxMjYxMjAz",
           "MDIzMTE5WjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO",
           "PQMBBwNCAAR1OLlz7zVe4vWYz+kWnlAsDUAP37WOOM3OWCsp2Ml9fzjbUD0bRDmV",
           "mZGKg5srRtOgSx0xyAjlQfE0tW0O0rAxo28wbTAdBgNVHQ4EFgQUFOdZU7NlvMns",
           "09EALXl+C3sVn4QwHwYDVR0jBBgwFoAUFOdZU7NlvMns09EALXl+C3sVn4QwDwYD",
           "VR0TAQH/BAUwAwEB/zAaBgNVHREEEzARgglsb2NhbGhvc3SHBH8AAAEwCgYIKoZI",
           "zj0EAwIDSAAwRQIgEvaHk6xd7mzCf2QA51JoOag+Ra6bVawKJ9lOq9qfhu8CIQCg",
           "xWbIn2hzx3XVP+p9UB2NR8nfH7XvsU5hU/v4RgFUcw==",
           "-----END CERTIFICATE-----",
           ""), "\n");

define constant $localhost-key :: <string>
  = join(#("-----BEGIN PRIVATE KEY-----",
           "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgDgA/Piy3m9eavsrU",
           "K82yS5F1iX42d/FeZxPxvThv18+hRANCAAR1OLlz7zVe4vWYz+kWnlAsDUAP37WO",
           "OM3OWCsp2Ml9fzjbUD0bRDmVmZGKg5srRtOgSx0xyAjlQfE0tW0O0rAx",
           "-----END PRIVATE KEY-----",
           ""), "\n");

// For other.test
define constant $other-certificate :: <string>
  = join(#("-----BEGIN CERTIFICATE-----",
           "MIIBmTCCAT6gAwIBAgIUHVaX4sqdYtuH+4Iw0y2wfyk5VUEwCgYIKoZIzj0EAwIw",
           "FTETMBEGA1UEAwwKb3RoZXIudGVzdDAgFw0yNjEyMjcwMjMxMTlaGA8yMTI2MTIw",
           "MzAyMzExOVowFTETMBEGA1UEAwwKb3RoZXIudGVzdDBZMBMGByqGSM49AgEGCCqG",
           "SM49AwEHA0IABFuBSr75a57e2xe0/GDt4l0l4nsHXfhuzLMGSJjQddVBpUd1kcRm",
           "RbiAjruxKZeXFY40mVyYai2wBn7p7btdn9ujajBoMB0GA1UdDgQWBBS1UDDsVl72",
           "oTNxeCuZWlKGLZXpljAfBgNVHSMEGDAWgBS1UDDsVl72oTNxeCuZWlKGLZXpljAP",
           "BgNVHRMBAf8EBTADAQH/MBUGA1UdEQQOMAyCCm90aGVyLnRlc3QwCgYIKoZIzj0E",
           "AwIDSQAwRgIhAP8+R+HjqUKN1B4ZQltvedTjGkyPq9Sbpkr9oaIAyDv1AiEAtPt5",
           "yCrM11tYLkg97ncbCev+D449cm99AnuSgtNtLHw=",
           "-----END CERTIFICATE-----",
           ""), "\n");

define constant $other-key :: <string>
  = join(#("-----BEGIN PRIVATE KEY-----",
           "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgGd393dCrTBJ+OlyE",
           "ubb0LIalAq50Gr1yZAp9/wK2eQShRANCAARbgUq++Wue3tsXtPxg7eJdJeJ7B134",
           "bsyzBkiY0HXVQaVHdZHEZkW4gI67sSmXlxWONJlcmGotsAZ+6e27XZ/b",
           "-----END PRIVATE KEY-----",
           ""), "\n");

// Write the files to `directory`: localhost.crt, localhost.key, other.crt and other.key.
define function write-test-certificates (directory :: <directory-locator>) => ()
  for (name in #("localhost.crt", "localhost.key", "other.crt", "other.key"),
       contents in list($localhost-certificate, $localhost-key, $other-certificate, $other-key))
    with-open-file (stream = file-locator(directory, name),
                    direction: #"output", if-exists: #"replace")
      write(stream, contents);
    end;
  end;
end function;
