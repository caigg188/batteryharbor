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

The release pipeline must publish a ZIP whose size and SHA-256 match the `download`
object in the manifest, then replace the channel JSON and signature. A placeholder
manifest for the current build is committed so a fresh build can verify the feed
without reporting a false update.
