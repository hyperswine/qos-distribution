# QOS Main distribution

The apps a new QOS Main disk is given. The SDK ships no apps: each lives in
its own repository and publishes its `.qa` as a release. This repository
lists which releases, with their commits and sha256s, and makes a disk with
them.

| App | Repository |
| --- | --- |
| Clock | [qos-clock](https://github.com/hyperswine/qos-clock) |
| Files | [qos-files](https://github.com/hyperswine/qos-files) |
| Editor | [qos-editor](https://github.com/hyperswine/qos-editor) |
| Terminal | [qos-terminal](https://github.com/hyperswine/qos-terminal) |
| Logs | [qos-logs](https://github.com/hyperswine/qos-logs) |
| Disk | [qos-disk](https://github.com/hyperswine/qos-disk) |

## Making a disk

Needs `fpr` (0.23.0 or later, for `fpr sol`), `curl`, and the SDK named in
`distribution.toml` installed with `qosmeta` (macOS ARM64 for now).

    fpr sol disk.sol main.disk
    qos run main.disk

`disk.sol` downloads each app's `ID.qa` from its repository's release
`vVERSION` into `~/.cache/qos-distribution/qa` (kept for next time), refuses
any file whose sha256 is not the manifest's, and adds each to a new disk as
`/apps/ID.qa`. It checks that `qos disk add` reports the id and version the
manifest pins, gets every app before it makes the disk, and leaves no disk
behind when anything fails. `--size MIB` sets the disk's size (default 32),
`--manifest FILE` reads another manifest.

    fpr sol disk.sol main.disk --from-source

builds the apps instead (needs `git`): each is cloned into
`~/.cache/qos-distribution/src/ID`, checked out at its pinned `rev` and built
with `qos build` of the SDK it was released with (its `sdk`, else the
distribution's). Each must have the same sha256 as its release; this is
how to check that a release is what its source makes. The releases are
built in those same folders: the SDK's `qos build` still depends on the
project's folder (the same folder gives the same bytes, another does not).

## Moving an app on

    fpr sol disk.sol status

lists each pin, whether it is its repository's main, and whether the
release tag `vVERSION` is at the pinned commit. To take a newer version:
release it from its repository (tag `vVERSION` at the new commit, with
`ID.qa`), then put its `version`, `rev` (the full 40-digit hash), the
file's `sha256` and, if it is not the distribution's, the `sdk` it was
built with in `distribution.toml`.
When an app needs a newer SDK, raise `sdk` too: every app must build with it.
