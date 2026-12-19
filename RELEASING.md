# Combined edition releases

Push to `combined` to ship. Open pull requests against `main` or `combined`
for CI without publishing. Fast-forward `combined` to a reviewed merge on
`main` to ship that commit. Only merge trusted changes to that
branch, including changes to workflows, scripts and package dependencies.
[Actions](https://github.com/krubenok/airstats/actions) shows each stage.

1. Linux checks ShellCheck, actionlint and zizmor. macOS runs Swift and Python
   tests, builds with the SwiftPM lockfile, verifies both architectures and the
   bundle signature, and renders ten fixture images. CI saves screenshots and
   debug symbols for 30 days. The intermediate app archive expires in seven days.
2. After both checks pass, a push to the current tip of `combined` in
   `krubenok/airstats` unlocks a separate macOS job in the `release` environment.
   It downloads the tested app, stamps the version, signs nested Sparkle code and
   the app with Developer ID, then notarizes and staples the app. It repeats
   signing, notarization and stapling for the DMG. It checks the installed layout,
   signature, tickets and Gatekeeper policy before computing the SHA-256 digest.
3. A Linux job with repository write permission verifies the checksum and branch
   tip, then creates a GitHub Release at the tested commit with generated notes,
   `AirStats.dmg` and `AirStats.dmg.sha256`. This job does not check out code or
   receive Apple credentials.

Tags use `vYYYY.MMDD.N` in UTC. The daily sequence starts at zero. The compiled
bundle uses `YYYY.MMDD.N` for display and `YYYYMMDD.N` as the build number.
Release runs are serialized. Superseded commits and previously tagged commits
are skipped. For transient failures, rerun failed jobs on the latest push.
Check for a partial draft before retrying a failed upload. To roll back, revert
the offending change on `combined` and let CI cut a fresh version.

## Credentials

The `release` environment must allow only the branch `combined`. Its single
Actions secret, `OP_SERVICE_ACCOUNT_TOKEN`, is a 1Password service account with
`read_items` on the dedicated `AirStats Releases` vault. Keep it scoped to that
environment. The vault contains two items with concealed fields.

| Item | Fields |
| --- | --- |
| Signing | `p12-base64`, `password`, `developer-id-application` |
| Notary | `private-key` (PEM), `key-id`, `issuer-id` |

Renew the certificate or API key in this vault independently. To rotate access,
create another read-only service account, pipe its raw token directly to
`gh secret set OP_SERVICE_ACCOUNT_TOKEN --env release`, verify a release, then
revoke the previous account. Keep the pinned action revisions and packaging
hashes under review when upgrading tooling.

## Local verification

From a clean checkout on macOS with Xcode and uv, run the following. The preview
uses ad-hoc signing and exercises packaging without Apple credentials. Move any
previous `dist/` output aside first.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
Scripts/build-collectors.sh
swift test --disable-automatic-resolution
python3 -B Scripts/test_attribution.py
Scripts/release.sh prepare
uv venv --python 3.13 dist/tools
uv pip install --python dist/tools/bin/python --only-binary :all: --require-hashes -r Scripts/dmg-requirements.txt
PATH="$PWD/dist/tools/bin:$PATH" Scripts/release.sh preview
```

On a managed Mac, endpoint software can hold the temporary volume open. If
packaging reports a busy volume, use the hosted build for DMG verification.
The local `prepare` step works independently of volume mounting.

To verify a published download, put both release files in the same directory.

```sh
shasum -a 256 -c AirStats.dmg.sha256
xcrun stapler validate AirStats.dmg
spctl --assess --type open --context context:primary-signature --verbose AirStats.dmg
```
