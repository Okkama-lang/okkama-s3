# SigV4 test vectors

These directories are the AWS Signature Version 4 signing test suite, copied unchanged from
[awslabs/aws-c-auth](https://github.com/awslabs/aws-c-auth), directory
`tests/aws-signing-test-suite/v4`, at commit `fb4ec3c199bacbb7872853eb4c574dd2de9267a2`
(2026-12-02). They are AWS's own published SigV4 vectors (the successor of the
`aws-sig-v4-test-suite` once linked from the AWS General Reference), extended with
presigned-URL (`query-*`) expectations.

They are licensed under the Apache License 2.0; see `LICENSE` and `NOTICE` in this directory.
The license applies to these files only, not to the rest of this repository.

Each directory holds `context.json` (credentials, region, service, time, options), the raw
`request.txt`, and the expected canonical request, string to sign, signature and signed request
for header signing (`header-*`) and query signing (`query-*`). `tests/sigv4_vectors.ok` checks
every directory against `src/signing.ok`.

The credentials in `context.json` (`AKIDEXAMPLE`, `wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY`)
are AWS's documented example values, not real credentials.
