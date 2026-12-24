# CI/CD and Releases

MouseSupport12 uses GitHub Actions to scan for leaked device data, validate package metadata, build the `arm64` Debian package with Theos on Linux, attest build provenance, and publish tagged releases.

## What runs on every push and pull request

[.github/workflows/ci.yml](../.github/workflows/ci.yml) runs on pushes and pull requests to `main`, plus manual `workflow_dispatch` runs:

1. **Privacy & Secret Scan (`privacy-and-hygiene`)**: Checks out full git history and runs `python3 scripts/check-privacy.py --all` followed by Gitleaks (configured in [.gitleaks.toml](../.gitleaks.toml)).
2. **Metadata & Shell Lint (`lint-and-metadata`)**: Runs `python3 scripts/verify-repo.py --metadata` (XML plist parsing, `control` fields, `MS12_PREF_KEY_*` alignment with `prefs/Resources/Root.plist`, `MS12VerifyInsn` presence in `src/BluetoothDaemonFix.x`, and `sh -n`/`bash -n`) plus `shellcheck` on `layout/DEBIAN/postinst`, `layout/DEBIAN/prerm`, `.githooks/pre-commit`, and `scripts/install-theos-ci.sh`.
3. **Build & Verify `.deb` (`build-deb`)**: Runs only after both checks pass. Installs pinned Theos, the Linux `x86_64` iOS LLVM toolchain, and `iPhoneOS12.4.sdk` via [scripts/install-theos-ci.sh](../scripts/install-theos-ci.sh) (cached by `hashFiles('scripts/install-theos-ci.sh')`), builds `rm -rf packages && make clean package FINALPACKAGE=1`, verifies every payload path and `arm64` Mach-O header with `scripts/verify-repo.py --deb`, generates `packages/SHA256SUMS.txt`, and uploads both files as the `mousesupport12-deb` artifact (14-day retention).

## Run the same checks locally

Enable the pre-commit privacy hook once after cloning:

```bash
git config core.hooksPath .githooks
```

Run the full verification suite before pushing:

```bash
python3 scripts/check-privacy.py --all
python3 scripts/verify-repo.py --metadata
shellcheck layout/DEBIAN/postinst layout/DEBIAN/prerm .githooks/pre-commit scripts/install-theos-ci.sh
```

Build and verify the Debian package with Theos:

```bash
export THEOS="${THEOS:-$HOME/theos}"
export PATH="$THEOS/bin:$HOME/.local/bin:$PATH"
make clean && make package FINALPACKAGE=1
python3 scripts/verify-repo.py --deb packages/com.mcpengu.mousesupport12_*_iphoneos-arm.deb
```

## Cut a release

[.github/workflows/release.yml](../.github/workflows/release.yml) triggers on tags matching `vX.Y.Z` (including prerelease suffixes such as `v1.0.0-rc.1`).

1. Update `Version:` in [control](../control) (for example `1.0.0`).
2. Verify the version matches your intended tag:
   ```bash
   python3 scripts/verify-repo.py --tag v1.0.0
   ```
3. Commit the version bump, push `main`, and push the tag:
   ```bash
   git add control
   git commit -m "chore: release v1.0.0"
   git tag v1.0.0
   git push origin main v1.0.0
   ```

The release workflow runs all checks, downloads Theos, the LLVM toolchain, and `iPhoneOS12.4.sdk` fresh without caching, builds and verifies the `.deb`, validates checksums inside the `publish-release` job (`environment: release`), generates a SLSA build provenance attestation, and publishes the `.deb` plus `SHA256SUMS.txt` with auto-generated release notes. Tags containing `-` are marked as prereleases. Manual `workflow_dispatch` runs act as a full verification and build dry-run without attesting or publishing.

### Automatic APT repository sync (`https://mcpengu1.bond/repo`)

After `publish-release` succeeds on a release tag, the `sync-apt-repo` job sends a `repository_dispatch` (`sync-mousesupport12`) event to `MCPEngu/mcpengu.github.io`, which downloads and checksum-verifies the release `.deb`, updates `repo/` and its depictions, commits the updated APT indices, and redeploys GitHub Pages.

To enable automatic triggering, add an optional repository secret named `APT_REPO_DISPATCH_TOKEN` containing a fine-grained PAT with **Contents: Read and write** permission on `MCPEngu/mcpengu.github.io`. If this secret is not set, `sync-apt-repo` logs a notice and exits cleanly without failing the release; you can also run `sync-mousesupport12.yml` manually from the Actions tab in `MCPEngu/mcpengu.github.io`.

## Verify a downloaded `.deb`

Download the `.deb` and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/MCPEngu/mousesupport12/releases/latest), then verify both the checksum and the GitHub attestation:

```bash
sha256sum -c SHA256SUMS.txt
gh attestation verify com.mcpengu.mousesupport12_*_iphoneos-arm.deb -R MCPEngu/mousesupport12
```

## Security hardening

- Top-level `permissions: {}` in every workflow, with minimal per-job permissions (`contents: read` for CI/build; `contents: write`, `id-token: write`, `attestations: write` only on `publish-release`).
- All third-party actions pinned to full 40-character commit SHAs with version comments.
- `persist-credentials: false` on every `actions/checkout` step.
- Untrusted values such as `github.ref_name` passed via `env:` instead of inline `${{ ... }}` shell interpolation.
- No `actions/cache` in `release.yml`, preventing cache poisoning from influencing release artifacts.
- Strict file-count, filename-pattern, and `sha256sum -c` checks on downloaded artifacts before attestation and publishing.
- Weekly GitHub Actions pin updates via [.github/dependabot.yml](../.github/dependabot.yml).

### Recommended GitHub repository settings

Configure these once in the repository settings on GitHub:

- **Branch protection / ruleset on `main`**: Require pull requests and the `Privacy & Secret Scan`, `Metadata & Shell Lint`, and `Build & Verify .deb (arm64)` status checks before merging.
- **Tag protection / ruleset on `v*`**: Restrict creation, updates, and deletion of release tags to maintainers.
- **Environment `release`**: Create the `release` environment under Settings -> Environments (optionally require reviewer approval and restrict deployment branches/tags to `v*`).
- **Actions default token permissions**: Set default `GITHUB_TOKEN` permissions to read-only.
- **Immutable releases**: Enable immutable releases if available on the repository plan.

## Troubleshooting

- **`[TAG_MISMATCH]` in `verify-and-build`**: The pushed tag does not match `Version:` in `control`. Update `control` or delete the mistagged local/remote tag and re-tag the right commit.
- **`[PREF_KEY_MISSING]` in `verify-repo.py`**: A `MS12_PREF_KEY_*` macro in `include/MS12Prefs.h` is missing from `prefs/Resources/Root.plist`. Add the matching specifier or remove the unused macro.
- **`[GUARDRAIL]` in `verify-repo.py`**: `MS12VerifyInsn` is missing from `src/BluetoothDaemonFix.x`. Restore the prologue checks before merging.
- **Privacy scanner or Gitleaks failure**: Remove the flagged file, MAC address, UUID, pairing key, or local home path from the commit history and re-run `python3 scripts/check-privacy.py --all`.
- **Updating pinned Theos, LLVM toolchain, or SDK**: Edit `THEOS_SHA`, `TOOLCHAIN_URL`, or `SDK_URL` in [scripts/install-theos-ci.sh](../scripts/install-theos-ci.sh). The CI `actions/cache` key hashes that file automatically so the cache refreshes on the next run.
