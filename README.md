# okkama-s3

S3-compatible object storage for [Okkama](https://github.com/Okkama-lang/okkama): streamed
uploads and downloads, HEAD and DELETE, ListObjectsV2 with pagination, multipart uploads that
abort themselves when anything fails, and expiring presigned URLs, all signed with AWS
Signature Version 4. Pure Okkama over the standard library (`http`, `digest/sha2`,
`crypto/hmac`, `xml`): no native code, nothing to compile but Okkama.

Status: 0.1.0, work in progress on branch `work/s3-package`. Not released, not tagged.

License: MIT OR Apache-2.0, at your option; see [License](#license).

## What is tested, and what is not

This package speaks the S3 API as S3-compatible servers implement it. It has been tested
against **MinIO** and the **Versity S3 Gateway** (versions below). It has **not** been run
against AWS S3 itself: there was no AWS account to test with, so no claim of AWS conformance is
made. What is checked against AWS's own material is the signing: the published SigV4 signing
test suite (all 38 vectors, header and presigned-URL forms) and the worked examples of the
Amazon S3 API Reference (GET with a range, PUT, GET `?lifecycle`, list objects, presigned GET).

## Requirements and compatibility

| Component | Version | Notes |
|---|---|---|
| Okkama / Blade | 0.7.2 (released archives, sha256-checked) | std `http`, `digest/sha2`, `crypto/hmac`, `xml`, `fs`, `time` |
| MinIO | `RELEASE.2025-09-07T16-13-09Z` | tested live; the official linux binary from the GitHub release (MinIO publishes no images any more), sha256 pinned in `scripts/s3-server.sh`, run in `debian:12-slim` |
| Versity S3 Gateway | `v1.11.0` (image pinned by digest) | tested live, POSIX backend |
| AWS S3 | — | **not tested** (see above) |
| Live tests | Docker, `curl`, `rsync` | `scripts/s3-server.sh` starts and stops the servers |

| Platform | Unit tests, clean Blade project | Live tests |
|---|---|---|
| macOS arm64 | verified locally (released macOS archive) | verified locally (Docker Desktop, both servers) |
| Linux x86_64 | verified locally: released Linux archive, `scripts/check.sh` from a clean copy in a linux/amd64 container under emulation | verified locally: `tests/live.ok` and the quickstart through `blade run` in a linux/amd64 container sharing MinIO's network; and `scripts/live-test.sh` (both servers) in CI on `ubuntu-24.04` |

CI: [.github/workflows/ci.yml](.github/workflows/ci.yml), on every pull request and on pushes
to `main` and `work/**`: one job for format, check, lint, unit tests, the README quickstart and
the clean Blade project, and one live job per server (MinIO, Versity gateway) that also runs
the quickstart through `blade run`. First green run:
[actions/runs/47210079655](https://github.com/Okkama-lang/okkama-s3/actions/runs/47210079655).
The package has no native code, so there is no native job.

## Install

The package is a Blade dependency like any other. From a git repository (version tags
`vX.Y.Z`):

```sh
blade add s3 https://github.com/Okkama-lang/okkama-s3 0.1.0
```

or from a local checkout, in your `blade.toml`:

```toml
[dependencies]
s3 = { path = "../okkama-s3", version = "0.1.0" }
```

`blade sync` installs it into `pkg/s3`; import its two modules as `pkg/s3/src/s3` (the client)
and `pkg/s3/src/signing` (credentials and SigV4). There is no `[native]` section.

From a clean checkout of this repository, `scripts/check.sh` builds the quickstart in exactly
such a fresh project (a copy of the repository as the dependency, `blade sync`, `blade build`),
and `scripts/live-test.sh` runs it there with `blade run` against a server; see [Tests](#tests).

## Quickstart

This is `examples/quickstart.ok`. `scripts/live-test.sh` runs it through `blade run` in a clean
Blade project against MinIO and against the Versity gateway, and compares its output with
`examples/quickstart.expected`, shown below; `scripts/check.sh` checks that both blocks here are
those files, byte for byte.

<!-- quickstart:begin -->
```okkama
module quickstart;

import "pkg/s3/src/s3" take ObjectStorage, TextPayload, ObjectInfo;
import "pkg/s3/src/signing" take EnvironmentCredentials;
import "http/client" take HttpClient;
import "http/endpoint" take LoopbackEndpoints;
import "os/environment" take Environment;
import "time/duration" take Duration;
import "io/stdout" take Stdout;

// Puts, gets, lists, shares and deletes one object. The server and the
// credentials come from the environment: S3_ENDPOINT, S3_BUCKET, AWS_REGION,
// AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY.

async main() is int {
    let out = Stdout();
    let environment = Environment();

    // A server on this machine; for a public endpoint, HttpClient() will do.
    let client = HttpClient(endpoints: LoopbackEndpoints());
    defer client.close();
    let storage = ObjectStorage(
        endpoint: environment.text("S3_ENDPOINT"),
        credentials: EnvironmentCredentials().credentials(),
        region: environment.maybe("AWS_REGION").text() else "us-east-1",
        http: client
    );
    let bucket = storage.bucket(environment.text("S3_BUCKET"));
    if !(await bucket.exists()) {
        await bucket.create();
    }

    await bucket.put(key: "quickstart/hello.txt", payload: TextPayload("Hello from Okkama"));
    let download = await bucket.get("quickstart/hello.txt");
    out.writeln("get: ", await download.text());

    for await bucket.objects(prefix: "quickstart/") -> entry {
        out.writeln("listed: ", entry.string());
    }

    // Anyone with the link may read the object for five minutes.
    let link = bucket.presigned_get("quickstart/hello.txt", Duration(seconds: 300.rat()));
    let shared = await client.get(link);
    out.writeln("presigned GET: ", shared::Head::code, " ", await shared.text());

    await bucket.delete("quickstart/hello.txt");
    let gone = (await bucket.head("quickstart/hello.txt")) == Maybe<ObjectInfo>.none;
    out.writeln("deleted: ", gone);
    0;
}
```
<!-- quickstart:end -->

Its output:

<!-- output:begin -->
```text
get: Hello from Okkama
listed: quickstart/hello.txt (17 bytes)
presigned GET: 200 Hello from Okkama
deleted: true
```
<!-- output:end -->

To run it yourself against a throwaway MinIO:

```sh
scripts/s3-server.sh start minio
eval "$(scripts/s3-server.sh env minio)"     # S3_ENDPOINT, S3_BUCKET, AWS_* (test-only values)
app="$(scripts/blade-project.sh "$PWD/.test/try" examples/quickstart.ok)"
(cd "$app" && blade run)
scripts/s3-server.sh stop minio
```

## API

### Storage and buckets

```okkama,ignore
let storage = ObjectStorage(
    endpoint: "https://s3.example.test",          // scheme, host, port (and an optional base path)
    credentials: EnvironmentCredentials().credentials(),
    region: "us-east-1",                          // default
    http: HttpClient(),                           // default; any http/exchange Exchanging
    clock: SystemClock(),                         // default; signing time
    style: UrlStyle.path                          // default; UrlStyle.virtual_host for bucket.host
);
let bucket = storage.bucket("photos");
```

| `Bucket` action | S3 operation | Answer |
|---|---|---|
| `await create()` / `await remove()` | CreateBucket / DeleteBucket | — |
| `await exists()` | HeadBucket | `bool` |
| `await put(key:, payload:, metadata:)` | PutObject (one request, up to 5 GiB) | the ETag, without quotes |
| `await get(key)` | GetObject | `ObjectDownload`, body not read yet |
| `await head(key)` | HeadObject | `Maybe<ObjectInfo>`, none when missing |
| `await delete(key)` | DeleteObject | — (a missing key is not an error, as in S3) |
| `await page(prefix:, token:, size:, delimiter:)` | ListObjectsV2, one page (size 1–1000) | `ObjectPage`: `entries()`, `prefixes()`, `continuation()` |
| `objects(prefix:, page_size:)` | ListObjectsV2, every page | `ObjectListing`, walked with `for await`; a page is fetched when the walk reaches it |
| `await multipart(key:, media_type:)` | CreateMultipartUpload | `MultipartUpload`: `part(number, bytes)`, `complete(parts)`, `abort()`, `id()`, `key()` |
| `await upload(key:, source:, part_size:, media_type:)` | the whole multipart upload from an `AsyncReading` | the ETag; on any failure the upload is aborted, then the failure is thrown again |
| `await uploads(prefix:)` | ListMultipartUploads (first 1000) | `@MultipartUpload`, each can be `abort()`ed |
| `presigned_get(key, expires)` / `presigned_put(key, expires)` | presigned URL (query signing) | the URL; `expires` is a `Duration`, 1 s to 7 days |

`ObjectDownload` does `AsyncReading` and `Closing`: `info()` (an `ObjectInfo`), `bytes(limit)`
(the next piece, `[]` at the end), `content()` and `text()` (the rest, whole), `saved(path)`
(the rest into a file, piece by piece; the byte count). Closing it, or the end of its scope,
drops the unread rest. `ObjectInfo` answers `key()`, `size()`, `etag()`, `media_type()`,
`modified()` (an `Instant`) and `metadata()` (`x-amz-meta-*`, names lower case without the
prefix). `ObjectEntry` (a listing row) answers `key()`, `size()`, `etag()`, `modified()`.

Payloads for `put` (role `Payload`): `TextPayload(text, media_type)`,
`BytesPayload(bytes:, media_type:)`, `FilePayload(path:, media_type:)`. Any `AsyncReading` is a
source for `upload`; `FileSource(path)` reads a file as one.

`ObjectStorage.exchange(…)` and `Bucket.exchange(…)` send any other S3 request, signed, for
operations this package does not wrap.

### Credentials and signing (`pkg/s3/src/signing`)

`Credentials(access_key:, secret_key:)` and `Credentials(access_key:, secret_key:,
session_token:)` take them explicitly; `EnvironmentCredentials().credentials()` reads
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and the optional `AWS_SESSION_TOKEN`. There is no
other source: no shared credentials file, no instance metadata, no SSO. `Signer`,
`CanonicalRequest`, `QueryPair`, `SigningTime`, `AwsEncoded` and `AwsPathEncoded` are the SigV4
building blocks the client uses, public for other AWS-style services.

### Errors

| Error | When |
|---|---|
| `S3Error.refused(status, code, message, request_id)` | the server said no: `NoSuchKey`, `NoSuchBucket`, `AccessDenied`, `SignatureDoesNotMatch`…; `code` is `""` when the answer had no XML body (HEAD); a `CompleteMultipartUpload` that answers 200 with an `<Error>` body is refused too |
| `S3Error.malformed(reason)` | an answer that should be XML is not |
| `S3Error.invalid(reason)` | refused before sending: an empty key, a key over 1024 bytes, a bucket name outside 3–63 characters or with a slash, a page size outside 1–1000, a part size outside 5 MiB–5 GiB, a part number outside 1–10000 |
| `MissingCredentials.variable(name)` / `.empty(part)` | a credential is missing or empty |
| `InvalidPresign.expiry(seconds)` | a presigned URL's lifetime is outside 1 s–7 days |

Transport failures (`HttpTimeout`, `EndpointDenied`, `Http1LimitExceeded`…) come from std's HTTP
client unchanged. Nothing is retried.

## Semantics and limits

- **URLs.** Path style (`endpoint/bucket/key`) by default, which MinIO and most S3-compatible
  servers want; `UrlStyle.virtual_host` puts the bucket in the host name. Keys are encoded the
  way SigV4 encodes S3 paths (every byte but `A–Z a–z 0–9 - _ . ~` and `/`); the live tests use
  keys with spaces, `+ = & $ @ , ; : ' ! ( ) * ~ %` and non-ASCII letters.
- **Payload signing.** Every request carries the SHA-256 of its body in `x-amz-content-sha256`
  and signs it: a `FilePayload` is read twice, once to hash it and once to send it, so the file
  must not change in between. Presigned URLs use `UNSIGNED-PAYLOAD`, as S3 requires.
- **Multipart.** Parts are sent one after another (no parallel parts), `part_size` bytes each
  (8 MiB by default; 5 MiB to 5 GiB, every part but the last at least 5 MiB), at most 10000
  parts. `upload` aborts on a failure of the source, of a part or of the completion; if the
  abort itself fails, the original failure is the one thrown and the upload may remain: list it
  with `uploads()` and `abort()` it. Cancelling the task that runs `upload` is a failure like
  any other, but the abort then runs in a cancelled task and may not get through.
- **ListMultipartUploads on MinIO** lists only uploads whose key equals the prefix; give the
  whole key. `uploads()` reads the first page (1000 uploads).
- **Body size.** std's `HttpClient()` refuses bodies over 1 GiB in either direction
  (`Http1LimitExceeded.kind("body_bytes")`). For bigger objects pass a client with
  `HttpLimits(header_bytes: 65536, line_bytes: 8192, body_bytes: …)`; a single PUT stays limited
  to 5 GiB by S3, use `upload` above that.
- **Not supported (yet):** range GETs (send them through `exchange` with a `Range` header),
  conditional requests, server-side encryption headers, checksums other than SHA-256 of the
  payload, object tagging, versioning, ACLs, copy, batch delete, `aws-chunked` streaming
  signatures, retries.

### Memory while streaming

Measured with `/usr/bin/time -l` (peak RSS of the whole `okkama exec` process, macOS arm64,
Okkama 0.7.2, MinIO in Docker on the same machine):

| Operation | 64 MiB object | 512 MiB object | 1152 MiB object (raised `HttpLimits`) |
|---|---|---|---|
| `put` of a `FilePayload` | 106 MiB | 108 MiB | 109 MiB |
| `get` + `saved(path)` | 102 MiB | 107 MiB | 115 MiB |
| `upload` from a `FileSource`, 8 MiB parts | 214 MiB | 936 MiB | — |

Single requests stream in 256 KiB pieces, and their peak does not depend on the object's size.
Multipart uploads hold one part at a time in this package, but std's HTTP client keeps about the
size of every request body it has sent for the rest of the run (reported as
[Okkama-lang/okkama#1271](https://github.com/Okkama-lang/okkama/issues/1271)), so their peak
grows with the object until that is fixed. Bodies larger than 256 KiB already go out in pieces,
which avoids a second, larger growth that whole-body (`ByteBody`) writes showed.

## Security notes

- Credentials come only from explicit values or the `AWS_*` environment variables.
- The access key id, the secret and the session token are each held in std's `SecretBytes`:
  printing or comparing a `Credentials` never shows them. `string()` shows only the first four
  characters of the key id (`Credentials(access key AKIA..., secret redacted)`).
- No error this package throws carries a credential, a signature, a canonical request or a
  presigned URL. `S3Error.refused` keeps the server's code, message and request id only (S3's
  `SignatureDoesNotMatch` body, which echoes the string to sign and the key id, is not kept).
  The live tests check that a refusal for a wrong secret does not contain it.
- A presigned URL is a bearer credential until it expires: anyone holding it may perform that
  one request. Keep lifetimes short and do not log the URLs.
- Use `https` endpoints outside tests. With plain `http`, payload signing still protects the
  body against changes, but nothing protects its confidentiality.
- The credentials in `scripts/s3-server.sh` (`okkama-test` / `okkama-test-secret`) are
  throwaway values for servers that live on `127.0.0.1` for one test run.

## Tests

| What | How | Needs |
|---|---|---|
| format, check, lint, unit tests, README quickstart, clean Blade project (sync, build) | `scripts/check.sh` | okkama + blade 0.7.2 |
| live tests against MinIO and the Versity gateway, quickstart through `blade run` | `scripts/live-test.sh` (or `scripts/live-test.sh minio`) | Docker as well |
| install a pinned toolchain | `scripts/install-okkama.sh 0.7.2 macos-aarch64 PREFIX` | curl |

- `tests/sigv4_vectors.ok`: every vector of AWS's SigV4 signing suite (copied from
  `awslabs/aws-c-auth`, see `tests/vectors/sigv4/SOURCE.md`): canonical request, string to sign,
  signature and `Authorization` header for header signing, and the same for query signing
  (presigned URLs).
- `tests/s3.ok`: the client through a scripted server that sees requests as `HttpClient` puts
  them on the wire: the S3 API Reference's signing examples, request shapes (method, path,
  query, signed headers, body hash, metadata), error parsing, `head` on a missing key, listing
  across pages, multipart order and completion, abort after a failing source, a refused part and
  a refused completion, input validation, payload hashes, credential redaction.
- `tests/live.ok` (with `S3_ENDPOINT` set; skipped otherwise): put/get/head/delete with awkward
  keys and metadata, a file streamed up and down and compared by SHA-256, pagination and
  delimiters, an 11 MiB multipart upload compared by SHA-256, a manual multipart upload listed
  and aborted, a source failing after the first part (the upload is aborted and
  ListMultipartUploads shows nothing left), presigned PUT and GET working before expiry and
  refused (403) after it, and a wrong secret refused without showing it.

## Why pure Okkama

Everything S3 needs is in std 0.7.2: an HTTP/1.1 client with streaming request and response
bodies, SHA-256, HMAC-SHA256 over `SecretBytes`, an XML parser and the clock. The local Rust SDK
(Okkama-lang/okkama#1238) is not used: there is no primitive missing that would justify native
code, and staying in Okkama keeps the package free of a native build and of the unpublished SDK.

## License

Licensed under either of

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <https://www.apache.org/licenses/LICENSE-2.0>)
- MIT license ([LICENSE-MIT](LICENSE-MIT) or <https://opensource.org/licenses/MIT>)

at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for inclusion in
this package by you, as defined in the Apache-2.0 license, shall be dual licensed as above, without
any additional terms or conditions.

The SigV4 test vectors in `tests/vectors/sigv4` are AWS's, under the Apache License 2.0 (see the
`LICENSE`, `NOTICE` and `SOURCE.md` files there); they are not covered by the licenses above.
