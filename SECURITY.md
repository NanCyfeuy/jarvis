# Security Policy

## Supported versions

Fixes are made for the latest [release](https://github.com/NanCyfeuy/jarvis/releases/latest). Please update before reporting.

## Reporting a vulnerability

Please do not open a public issue. Use [Report a vulnerability](https://github.com/NanCyfeuy/jarvis/security/advisories/new) on the *Security* tab of this repository. Only the maintainer sees the report.

Helpful in a report:
- the version, and whether JARVIS runs on the phone or on a server
- the steps that show the problem, and what someone could do with it
- a log or a picture, without real keys, passwords or personal data

This is a project of one person, so there is no fixed response time and no bounty. A confirmed problem is fixed in a new release and described in its notes, with your name if you want it.

## What to know when you use JARVIS

- **On the phone:** the data stays in the private storage of the app. The local server answers only this app. See [On-Device Mode](docs/ON_DEVICE.md).
- **On a server:** use HTTPS for every address that can be reached from the internet, set your own `JARVIS_JWT_SECRET` and `JARVIS_ENCRYPTION_KEY`, and keep `ALLOW_SIGNUP=false`.
- **AI provider:** what you ask, and the data that is needed for the answer, goes to the provider you choose. With Ollama it stays on your own machine.
- **APK:** install it only from the releases of this repository. The notes of a release give the SHA-256 of the file and of the signing certificate.
