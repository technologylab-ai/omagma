# Qualify and publish a release

Omagma builds and tests a release candidate first. **Publication requires separate, explicit approval** and uses the exact files that passed.

## Prepare the candidate

Update the version in [build.zig.zon](../build.zig.zon) and review the matching release notes. Use Zig 0.17.0 and Safe mode. Run formatting, fixture checks and the applicable short acceptance suites before expensive tests.

Merge the reviewed pull request into `main`. The [Release workflow](../.github/workflows/release.yml) checks whether the version already exists. An unpublished version starts qualification.

## Continuous release checks

Linux x86_64, Linux arm64 and Apple Silicon each build a bundle and run short tests. All three must pass before longer checks begin. Each platform then runs eleven checks covering correctness, adapters, growing mail, retained history and resource use.

For a transient failure, diagnose it first and preserve the failed results. Retry only failed jobs in the same run.

```sh
gh run rerun RUN_ID --failed
```

All 33 checks must pass. A source change requires a new run. Rebuilding a platform invalidates its dependent results. Artifacts expire after 30 days.

## Publish the verified files

After approval, run **Publish qualified release** on `main` with the successful run ID. Confirm the revision still matches. Never replace an existing release, draft or tag.

Download the published files. Verify checksums, `--version`, `build-info`, platform linkage and archive contents. Run the [artifact checks](https://github.com/technologylab-ai/omagma/blob/main/docs/RELEASING.md#continuous-release-checks) on those downloaded bytes before reporting publication as verified.
