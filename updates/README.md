# Update channel manifests

The app fetches a signed manifest from:

- `https://raw.githubusercontent.com/caigg188/batteryharbor/main/updates/preview.json`
- `https://raw.githubusercontent.com/caigg188/batteryharbor/main/updates/stable.json`

The `.sig` beside each JSON is a detached Ed25519 signature over the exact JSON bytes.
The public key is embedded in `Sources/BatteryHarbor/UpdateStore.swift`; the private key
lives outside the repository (see `docs/analysis/auto-update-design.md`).

Sign a manifest after editing it:

```sh
swift scripts/sign_update_manifest.swift updates/preview.json /secure/path/preview.ed25519
```

For a release, `scripts/update_update_manifest.py` updates the size/hash/URL fields and signs in one step; see `docs/RELEASE.md`.

Make the GitHub Release ZIP directly downloadable before exposing its signed manifest on
`main`. Verify the ZIP size and SHA-256 against the `download` object. Commit each channel's
JSON and detached signature together. Stable and preview releases update their own feeds.

Prepare a stable manifest from the signed release ZIP.

```sh
python3 scripts/update_update_manifest.py --channel stable --version "$VERSION" --build "$BUILD" \
  --zip "$ARTIFACT_DIR/BatteryHarbor-$VERSION.zip" --private-key "$UPDATE_SIGNING_KEY"
swift test --filter UpdateManifestTests
```
