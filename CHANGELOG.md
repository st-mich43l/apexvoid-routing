# Changelog

All notable changes to this repository are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Security

- The router is pinned to nginx 1.31.11. A deploy did not pull a newer `nginx:alpine`,
  so the host could keep running a release with known vulnerabilities.

### Added

- `refaultlab.apexvoid.net`, routed to the Refault website (`apexvoid-refault-web:8080`).
- `REFAULT_HOST` setting, and the hostname in the certificate domain list.

### Fixed

- The deploy pins an `ansible-library` revision that adds `refaultlab.apexvoid.net` to
  the certificate domains.
