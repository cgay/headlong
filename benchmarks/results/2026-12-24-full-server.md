# The full server

2026-12-24. Routes with variables, forms, static files and an access log have been added since the
baseline, and the server now uses release 0.1 of the sockets library. The access log was off.
The machine is the same as for the baseline, and the rates vary just as much.

* Commit: 967c788
* Compiler: Open Dylan 2026.2
* System: Linux 6.12.121+deb13-arm64, aarch64, 2 processors
* Median of 3 runs of 0.7 seconds

| Workload | Keep-alive | Connections | Requests/s | Lowest-highest | p50 ms | p99 ms | Server CPU µs/request | Bytes allocated/request | Errors |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|
| 13 byte plaintext | yes | 1 | 55,807 | 32,376-65,541 | 0.01 | 0.05 | 10 | 770 | 0 |
| 13 byte plaintext | yes | 64 | 117,984 | 48,331-153,997 | 0.38 | 4.07 | 9 | 790 | 0 |
| 13 byte plaintext | yes | 1000 | 47,597 | 32,479-83,943 | 8.66 | 151.73 | 25 | 1,794 | 0 |
| 13 byte plaintext | no | 1 | 9,996 | 6,469-12,164 | 0.05 | 1.50 | 66 | 26,954 | 0 |
| 13 byte plaintext | no | 64 | 24,701 | 10,874-30,304 | 1.91 | 10.49 | 48 | 27,054 | 0 |
| 13 byte plaintext | no | 1000 | 18,518 | 11,097-18,551 | 51.06 | 87.02 | 71 | 29,049 | 0 |
| Small JSON | yes | 1 | 62,261 | 44,433-77,670 | 0.01 | 0.05 | 9 | 754 | 0 |
| Small JSON | yes | 64 | 131,745 | 127,444-140,960 | 0.37 | 3.08 | 9 | 773 | 0 |
| Small JSON | yes | 1000 | 54,971 | 38,281-67,309 | 10.02 | 126.22 | 26 | 1,608 | 0 |
| Small JSON | no | 1 | 10,849 | 9,650-10,930 | 0.05 | 0.97 | 68 | 26,936 | 0 |
| Small JSON | no | 64 | 14,590 | 12,739-25,469 | 3.39 | 15.39 | 54 | 27,112 | 0 |
| Small JSON | no | 1000 | 15,257 | 13,324-17,310 | 62.86 | 125.94 | 66 | 29,487 | 0 |
| 10 KB body | yes | 1 | 54,271 | 35,277-58,191 | 0.01 | 0.05 | 10 | 754 | 0 |
| 10 KB body | yes | 64 | 117,711 | 76,886-132,039 | 0.41 | 4.29 | 9 | 784 | 0 |
| 10 KB body | yes | 1000 | 19,626 | 17,420-40,977 | 20.39 | 412.08 | 47 | 3,764 | 0 |
| 10 KB body | no | 1 | 10,714 | 10,074-11,840 | 0.05 | 1.25 | 64 | 37,207 | 0 |
| 10 KB body | no | 64 | 16,528 | 11,908-18,163 | 3.39 | 14.23 | 70 | 37,415 | 0 |
| 10 KB body | no | 1000 | 16,397 | 11,623-19,127 | 58.42 | 125.25 | 68 | 40,363 | 0 |
| 1 MB body | yes | 1 | 7,619 | 5,330-8,913 | 0.11 | 0.35 | 90 | 2,558 | 0 |
| 1 MB body | yes | 64 | 7,556 | 5,706-9,476 | 7.20 | 28.37 | 106 | 2,940 | 0 |
| 1 MB body | yes | 1000 | 1,723 | 0-4,044 | 68.27 | 551.81 | 780 | 26,496 | 0 |
| 1 MB body | no | 1 | 4,716 | 3,227-5,530 | 0.15 | 1.59 | 127 | 28,642 | 0 |
| 1 MB body | no | 64 | 5,756 | 3,414-6,036 | 10.24 | 20.31 | 140 | 29,188 | 0 |
| 1 MB body | no | 1000 | 2,983 | 2,825-3,779 | 216.07 | 500.82 | 349 | 44,013 | 0 |
| 100 KB POST | yes | 1 | 17,780 | 17,644-25,450 | 0.05 | 0.12 | 39 | 4,495 | 0 |
| 100 KB POST | yes | 64 | 34,690 | 32,200-38,275 | 1.44 | 8.16 | 39 | 4,620 | 0 |
| 100 KB POST | yes | 1000 | 18,114 | 16,745-19,527 | 33.27 | 531.30 | 88 | 8,478 | 0 |
| 100 KB POST | no | 1 | 8,843 | 8,687-10,121 | 0.07 | 1.40 | 87 | 45,241 | 0 |
| 100 KB POST | no | 64 | 13,793 | 12,457-14,673 | 4.45 | 12.66 | 92 | 45,517 | 0 |
| 100 KB POST | no | 1000 | 10,836 | 8,451-16,722 | 79.81 | 145.30 | 120 | 51,234 | 0 |
| 10 KB file | yes | 1 | 12,174 | 10,066-13,575 | 0.06 | 1.09 | 70 | 31,387 | 0 |
| 10 KB file | yes | 64 | 19,899 | 17,745-32,226 | 1.74 | 16.95 | 66 | 31,636 | 0 |
| 10 KB file | yes | 1000 | 13,893 | 9,911-14,287 | 21.45 | 442.10 | 113 | 38,510 | 0 |
| 10 KB file | no | 1 | 5,754 | 4,877-7,851 | 0.11 | 1.54 | 134 | 68,243 | 0 |
| 10 KB file | no | 64 | 10,823 | 9,071-12,947 | 5.45 | 14.55 | 116 | 68,802 | 0 |
| 10 KB file | no | 1000 | 13,543 | 12,644-16,619 | 64.19 | 116.22 | 90 | 75,191 | 0 |
| 1 MB file | yes | 1 | 1,791 | 1,739-1,794 | 0.53 | 1.81 | 549 | 59,778 | 0 |
| 1 MB file | yes | 64 | 3,187 | 2,780-3,428 | 18.14 | 47.25 | 466 | 61,643 | 0 |
| 1 MB file | yes | 1000 | 1,948 | 1,781-2,093 | 79.18 | 713.99 | 989 | 112,851 | 0 |
| 1 MB file | no | 1 | 1,173 | 1,156-1,364 | 0.61 | 4.15 | 657 | 102,794 | 0 |
| 1 MB file | no | 64 | 1,964 | 1,913-2,474 | 28.75 | 66.45 | 654 | 106,290 | 0 |
| 1 MB file | no | 1000 | 2,061 | 1,371-2,682 | 337.85 | 510.86 | 734 | 153,713 | 0 |

## Comparison with the minimal server

There is no clear difference for the workloads that both have. For those that seemed slower than
the baseline, this server and the minimal server (commit fdbe78a, also with sockets 0.1) were run
again in turn, twice each. The columns are the medians of the two sets of runs, in requests per
second with keep-alive.

| Workload | Connections | Runs in a set | Minimal server | Full server |
|---|--:|--:|--:|--:|
| 13 byte plaintext | 64 | 4 | 118,762 and 105,247 | 124,501 and 127,761 |
| Small JSON | 64 | 4 | 108,089 and 116,877 | 110,010 and 108,456 |
| 10 KB body | 1000 | 5 | 47,018 and 52,514 | 36,745 and 49,078 |
| 1 MB body | 1000 | 5 | 2,989 and 3,366 | 3,414 and 4,391 |

In one of the three runs above with 1 MB bodies on 1,000 connections, no response was completed in
the 0.7 seconds that were measured. That didn't happen in the other 10 runs of this server or the 10
of the minimal server. The cause wasn't investigated, but the baseline describes how Linux runs out
of memory for sockets with this workload.

## Files

A 10 KB file takes about 60 µs more CPU time than the same body from memory, and a 1 MB file about
400 µs more. A file is opened, and its properties found, for every request. The contents are copied
through the response buffer. Using `sendfile`, and keeping what is known about recently used files,
would both help.
