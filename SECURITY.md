# Security Policy

## Reporting a Vulnerability

Please do **not** open a public GitHub issue for security vulnerabilities.

- Open a [private security advisory](https://github.com/popnow-ai/popnow-swift/security/advisories/new) on GitHub, or
- Email **support@popnow.ai** with `Security` in the subject line.

Include the affected release tag, a clear description of the issue, and steps to reproduce. Never share a live `POPNOW_API_KEY`; revoke exposed keys immediately in the [PopNow API console](https://popnow.ai/api/console/keys).

## Supported Versions

Security fixes are released for the latest minor version of `popnow-swift`.

## Handling Secrets

- Do not embed `POPNOW_API_KEY` in distributed iOS, macOS, tvOS, or watchOS app binaries; route client requests through your own backend service.
- Do not log `Authorization` headers or short-lived asset download URLs.
- Use HTTPS except for local loopback tests. Keep credentials, queries and fragments out of the base URL. The default transport refuses redirects.
