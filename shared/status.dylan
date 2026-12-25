Module: http-shared-internals
Synopsis: Status codes


// The names are those in RFC 9110 or, for codes defined elsewhere, in
// https://www.iana.org/assignments/http-status-codes. Codes marked there as unused, temporary
// or obsoleted are omitted.
define enum http-status ()
  // Informational 1xx
  $status-continue            = 100 "Continue";
  $status-switching-protocols = 101 "Switching Protocols";
  $status-processing          = 102 "Processing";
  $status-early-hints         = 103 "Early Hints";

  // Successful 2xx
  $status-ok                            = 200 "OK";
  $status-created                       = 201 "Created";
  $status-accepted                      = 202 "Accepted";
  $status-non-authoritative-information = 203 "Non-Authoritative Information";
  $status-no-content                    = 204 "No Content";
  $status-reset-content                 = 205 "Reset Content";
  $status-partial-content               = 206 "Partial Content";
  $status-multi-status                  = 207 "Multi-Status";
  $status-already-reported              = 208 "Already Reported";
  $status-im-used                       = 226 "IM Used";

  // Redirection 3xx
  $status-multiple-choices   = 300 "Multiple Choices";
  $status-moved-permanently  = 301 "Moved Permanently";
  $status-found              = 302 "Found";
  $status-see-other          = 303 "See Other";
  $status-not-modified       = 304 "Not Modified";
  $status-use-proxy          = 305 "Use Proxy"; // Deprecated
  $status-temporary-redirect = 307 "Temporary Redirect";
  $status-permanent-redirect = 308 "Permanent Redirect";

  // Client Error 4xx
  $status-bad-request                     = 400 "Bad Request";
  $status-unauthorized                    = 401 "Unauthorized";
  $status-payment-required                = 402 "Payment Required";
  $status-forbidden                       = 403 "Forbidden";
  $status-not-found                       = 404 "Not Found";
  $status-method-not-allowed              = 405 "Method Not Allowed";
  $status-not-acceptable                  = 406 "Not Acceptable";
  $status-proxy-authentication-required   = 407 "Proxy Authentication Required";
  $status-request-timeout                 = 408 "Request Timeout";
  $status-conflict                        = 409 "Conflict";
  $status-gone                            = 410 "Gone";
  $status-length-required                 = 411 "Length Required";
  $status-precondition-failed             = 412 "Precondition Failed";
  $status-content-too-large               = 413 "Content Too Large";
  $status-uri-too-long                    = 414 "URI Too Long";
  $status-unsupported-media-type          = 415 "Unsupported Media Type";
  $status-range-not-satisfiable           = 416 "Range Not Satisfiable";
  $status-expectation-failed              = 417 "Expectation Failed";
  $status-misdirected-request             = 421 "Misdirected Request";
  $status-unprocessable-content           = 422 "Unprocessable Content";
  $status-locked                          = 423 "Locked";
  $status-failed-dependency               = 424 "Failed Dependency";
  $status-too-early                       = 425 "Too Early";
  $status-upgrade-required                = 426 "Upgrade Required";
  $status-precondition-required           = 428 "Precondition Required";
  $status-too-many-requests               = 429 "Too Many Requests";
  $status-request-header-fields-too-large = 431 "Request Header Fields Too Large";
  $status-unavailable-for-legal-reasons   = 451 "Unavailable For Legal Reasons";

  // Server Error 5xx
  $status-internal-server-error           = 500 "Internal Server Error";
  $status-not-implemented                 = 501 "Not Implemented";
  $status-bad-gateway                     = 502 "Bad Gateway";
  $status-service-unavailable             = 503 "Service Unavailable";
  $status-gateway-timeout                 = 504 "Gateway Timeout";
  $status-http-version-not-supported      = 505 "HTTP Version Not Supported";
  $status-variant-also-negotiates         = 506 "Variant Also Negotiates";
  $status-insufficient-storage            = 507 "Insufficient Storage";
  $status-loop-detected                   = 508 "Loop Detected";
  $status-network-authentication-required = 511 "Network Authentication Required";
end enum;

// Return the reason phrase for a status code, or #f if it isn't a known one.
define function status-reason
    (status :: <integer>) => (reason :: false-or(<byte-string>))
  http-status-to-name(status)
end function;
