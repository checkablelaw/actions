# Source check

This check builds every package of one commit of a Source, with the same `check source` and the same source-core you use on your own machine. An error fails the check. Advice shows up as a warning and never fails it. A missing `rights.evidence` is only advice, unless `rights.attribution` is `required`.

## Add it to a Source

Save this as `.github/workflows/source-check.yml`, with the full commit filled in. Change nothing else: the Registry compares the file byte for byte.

```yaml
name: Source check
on:
  push:
  pull_request:
  workflow_dispatch:
permissions:
  contents: read
jobs:
  checkable-law:
    uses: checkablelaw/actions/.github/workflows/source-check.yml@<full commit>
```

[`caller.yml`](caller.yml) has the same text. Keep your own tests in another file. The check ignores them.

Your repository needs:

- `Source.lock` in its root, exactly as the release of source-core has it. Copy it from the release when you start. `check source update --from <release>` moves your Source to another one later. [`cores`](cores) has every approved `Source.lock`.
- `Source.toml` in its root. List the datasets in order, for example `datasets = ["examplia"]`, and give each one a `datasets/<name>/Dataset.toml`. Older Sources can still declare one package in the root or list workspace `members`. The check warns about declarations outside the list.
- Regular files only. A link fails the check, and so does a file that a line in `.gitattributes` changes on checkout.

The check needs no secret and only reads your repository.

## The same check on your own machine

```sh
check source install --from <release of source-core>
check source build <empty folder>
```

Run both commands in the repository root. To build one dataset locally, add `--package datasets/examplia` to the second command. The core checks all listed declarations first, then reads only the selected dataset's originals and cases. The workflow builds every dataset. If one fails, the run fails.

The workflow and its tests use the same [CLI pin](cli.json). `cli.sh` checks the SHA-256 of the download before running it.

The workflow builds source-core from the commit in `Source.lock`. Installation stops if the binary doesn't match the lock.

With `0.20.0-datasets.4`, the workflow runs `check source restore --fetch` before building each package in a temporary copy. It checks file sizes and digests against the committed retrieval records. If a file is missing and the publisher no longer serves those bytes, the run fails. A local build from a trusted copy can still pass.

`check source build` starts with everything that `check source test` checks, so the workflow doesn't run that one as well.

Your machine needs a binary that `Source.lock` names. For now those are for Linux only, so `check source install` stops on a Mac.

## Restore originals from a release

If the publisher no longer serves the files you used, attach the complete package to a public GitHub release in the same repository. Keep `retrieval.toml` in Git. With `0.20.0-relations-archive.1` you can omit `retrieved_at` when you don't know it.

Commit `Originals.toml` at the repository root. Add one entry per archived package. Replace the example URL, byte count and SHA-256 with those of the compressed file. Use `.` for a single package at the root.

```toml
format = 1

[[archives]]
package = "datasets/examplia"
url = "https://github.com/example/source/releases/download/v1/examplia.tar.gz"
bytes = 12345
sha256 = "<64 lowercase hexadecimal digits>"
```

Run `tar --format=ustar -czf examplia.tar.gz -C <package-folder> inputs editions source.json` to put the files at the archive root. Use regular files only. The check rejects extended headers, including PAX records and GNU long names. If a path doesn't fit in a ustar header, shorten it before building the package.

For a WTI relation dataset with a described reader, replace `editions` with `records.json`. Include the `.WTI` files under `inputs/`. If they came from ZIP files, record the ZIP addresses and dates in `PROVENANCE.md`. Keep each member's byte count and SHA-256 in `retrieval.toml`. Leave out the member's URL and download time if you never downloaded it separately. The check rebuilds `records.json` from the originals and compares it byte for byte.

The archive limits are 512 MiB compressed, 2 GiB uncompressed and 100,000 entries. The CLI restores at most 128 missing files totalling 512 MiB per package in one run.

The workflow checks the archive before opening it. `check source restore --from-package` checks missing originals against the committed records. The rebuilt package must match every file in the archive. A failed archive check stops that package. Only packages without an entry use the usual publisher download.

To test locally with `check.sh`, set `SOURCE_CHECK_ARCHIVES` to a directory containing each archive under its SHA-256, without an extension. Set `GITHUB_REPOSITORY` to the owner and repository in the URL, for example `example/source`.

## Readers of your own

Describe the reader in `Source.toml` or put the whole `[reader]` table in each `Dataset.toml`. The workflow refuses `[reader.programs]`, so it can't check a relation that needs a program.

## What a run shows

A run that passed has a notice, `Source package`, for each package, with the Registry name, the version and the SHA-256 of `source.json`. It keeps one artifact with one JSON file.

A package declared directly in the root gets `source-check.<commit of source-core>.<SHA-256 of source.json>`:

| Field | What it holds |
| --- | --- |
| `format` | `checkablelaw.source-check/1` |
| `source` | The `repository`, the `commit` and the `folder` of the package, always `.` |
| `package` | The `jurisdiction`, `name` and `version` |
| `manifest_sha256` | The SHA-256 of `source.json` |
| `core` | The commit of source-core |
| `warnings` | Selected advice about rights, input checks, unread editions and dates. The log shows all advice. |
| `workflow` | The commit of this check |

A workspace, including a `datasets` list with just one entry, gets `source-check-workspace.<commit of source-core>.<SHA-256 of the JSON file>`:

| Field | What it holds |
| --- | --- |
| `format` | `checkablelaw.source-check-workspace/1` |
| `result` | `passed` when every package passed, otherwise `failed` |
| `source` | The `repository`, the `commit` and its `tree` |
| `core`, `workflow` | As above |
| `run` | The `id` and the `attempt` of the run on GitHub |
| `packages` | One item for each package in `members`, in that order |

Each item in `packages` has:

| Field | What it holds |
| --- | --- |
| `folder` | `datasets/<name>` or its path in `members` |
| `package` | The `jurisdiction`, `name` and `version` |
| `result` | `passed` or `failed` |
| `manifest_sha256` | The SHA-256 of its `source.json`, or `null` when it failed |
| `reader_sha256` | For a described dataset, the core's digest of its resolved declaration, including its name, version, rights, selection, reader and `generate_provenance`. Compare the same dataset across commits. Changing only a sibling leaves this digest unchanged. |
| `warnings` | As above |

When a package fails, the run fails. The artifact is then called `source-check-failed.…`, with the same fields, so that you can see which packages passed. It's no evidence for any of them. When `Source.toml` itself is wrong or a member is missing, the run fails without an artifact.

For a program, the local check fingerprints every committed file. For older workspaces with a described reader it excludes the package's `inputs/` and `tests/` and the other members' folders. In both cases it hashes one line per file in `git ls-tree -r` order: its SHA-256, two spaces, its path and a line break.

A run shows that the files are the ones you recorded, that the form is right and that the reader gives the answers in `tests/cases.toml`. It doesn't show that the files came from the publisher, that those answers are correct law, or that you may keep or redistribute the files.

The warning `no check of its own` means that only you say which language the files are in, when the list was made, when each edition was shown and what an edition without an end means. Compare those with the publisher.

For `first_day_not_compared_with_the_file`, check the start of each listed edition against the publisher. For `dates_differ`, compare both dates with the original document and its metadata. The annotation and the JSON file keep the details together.

## How the Registry recognises a run

The workflow builds every member of a workspace. Which runs count depends on the Registry you ask. The staging configuration at app commit `3653e95` lists these pairs. This trial is not enabled in production.

| Workflow | source-core | Workspace accepted by this Registry? |
|---|---|---|
| [`8316955`](https://github.com/checkablelaw/actions/commit/831695535aadfc1844d81acb3bb0e0922fe892fc) | 0.19.0 (`8f621af`) | no |
| [`af2d12c`](https://github.com/checkablelaw/actions/commit/af2d12c45fadf68479e7c982e65465cf68dc7f1d) | 0.20.0-datasets.4 (`4787f08`) | no |
| [`bb88f96`](https://github.com/checkablelaw/actions/commit/bb88f96a3a85c5c8cc0f559b3ac22f5442948e7b) | 0.20.0-article-span.2 (`0fc2159`) | yes |

A run with another pair doesn't count there, such as `bb88f96` with 0.20.0-datasets.4, even though this workflow builds it. Keep the listed workflow pin when only this README changes. A green run alone doesn't register a Source.

For commit `C` of a repository, the evidence must meet these conditions:

1. `.github/workflows/source-check.yml` at `C` is the text above, with a commit `S` that the Registry accepts.
2. The newest run of that file for `C` was started by `push` or `workflow_dispatch`, has `head_sha` `C`, belongs to that repository by its number, and ended in `success`. A run for a pull request doesn't count, because it checks a merged commit.
3. `referenced_workflows` of that run has one entry: this workflow at `S`.
4. The run has only one attempt and one job, `checkable-law / Source check`, that ended in `success` on a standard GitHub-hosted runner. Choose **Run workflow** for a fresh run. **Re-run jobs** adds an attempt to the old run. A larger runner doesn't count: an organisation can give one its own image and choose its name.
5. The run has exactly one artifact with a name as above.

For a package declared directly in the root, the SHA-256 in that name is the one of the released `source.json`.

For a workspace, the workflow records the following evidence:

1. The SHA-256 in the name is the one of the JSON file in the artifact.
2. `result` is `passed`. `source`, `core` and `workflow` are those of `C`, `Source.lock` at `C` and `S`, and `run` is this very run and attempt.
3. The folders in `packages` are the `members` of `Source.toml` at `C`, all of them and in that order, and each has `passed`.
4. The item with the chosen folder has the released `jurisdiction`, `name`, `version` and SHA-256 of `source.json`.

A package's result never counts by itself or with that of another run. A new commit needs a new run, also when only a shared reader changed.

The name of a job or a check alone proves nothing, because anyone can use it. `S` also fixes which source-cores are approved.

## Test it

Check out `checkablelaw/source-template` at the commit in [the test lock](cores/0.20.0-datasets.4.lock). The tests use its invented Examplia files. The [Rust test reader](program_reader.rs) calls the same core with Examplia's original `Source.toml` to test the external program interface.

```sh
source-check/cli.sh check-tool
source-check/test.sh check-tool <release of source-core> <folder of source-template>
```

A release is a folder with `Source.lock` and `source-core-<version>-x86_64-unknown-linux-musl`. [`build.sh`](build.sh) makes that binary with Rust 1.88.0 and its target `x86_64-unknown-linux-musl`. The tests need Linux, `sudo` without a password, `jq` and the rustup toolchain `1.88`. The download step checks the CLI against [cli.json](cli.json).

It also tries what the workflow doesn't accept yet: readers that are programs. A program that checks your files only shows that you think they're right, so accepting one takes more than this test.
