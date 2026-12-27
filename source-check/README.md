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
- `Source.toml` in its root: of one package, or of a workspace that names its packages in `members`. A `Source.toml` that belongs to neither gives a warning, because nothing checks it.
- Regular files only. A link fails the check, and so does a file that a line in `.gitattributes` changes on checkout.

The check needs no secret and only reads your repository.

## The same check on your own machine

```sh
check source install --from <release of source-core>
check source build <empty folder>
```

Run them in the root of your repository. While you work on one package of a workspace, add `--package <its path>` to the second one. It then says nothing about the files and cases of the other packages. A mistake in the `Source.toml` of any member still stops it, because source-core reads all of those first. The workflow has no such choice: it always builds all of them, and one that fails fails the run.

The workflow runs these commands on your commit. It takes the version of `check` that [`cli.json`](cli.json) names, by its SHA-256. It builds source-core from the commit in `Source.lock`, and `check source install` stops unless the result has the SHA-256 in that lock. So both run the same program, and each package gets the same `source.json`.

`check source build` starts with everything that `check source test` checks, so the workflow doesn't run that one as well.

Your machine needs a binary that `Source.lock` names. For now those are for Linux only, so `check source install` stops on a Mac.

## Readers of your own

The check only accepts a Source whose `Source.toml` describes the format of a law. It refuses every package with a program in `[reader.programs]`. It also refuses the profiles `document` and `relation`, because those need a reader in code.

## What a run shows

A run that passed has a notice, `Source package`, for each package, with the Registry name, the version and the SHA-256 of `source.json`. It keeps one artifact with one JSON file.

A repository with one package gets `source-check.<commit of source-core>.<SHA-256 of source.json>`:

| Field | What it holds |
| --- | --- |
| `format` | `checkablelaw.source-check/1` |
| `source` | The `repository`, the `commit` and the `folder` of the package, always `.` |
| `package` | The `jurisdiction`, `name` and `version` |
| `manifest_sha256` | The SHA-256 of `source.json` |
| `core` | The commit of source-core |
| `warnings` | The advice that source-core gave, such as `no check of its own` |
| `workflow` | The commit of this check |

A workspace gets `source-check-workspace.<commit of source-core>.<SHA-256 of the JSON file>`:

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
| `folder` | Its path in `members` |
| `package` | The `jurisdiction`, `name` and `version` |
| `result` | `passed` or `failed` |
| `manifest_sha256` | The SHA-256 of its `source.json`, or `null` when it failed |
| `reader_sha256` | What could have read this package. It covers every file in the commit, except the package's own `inputs/` and `tests/` and the folders of the other packages. For a package with a program in `[reader.programs]` it leaves nothing out. A change in a shared reader gives every package another value, also when its `source.json` stays the same |
| `warnings` | As above |

When a package fails, the run fails. The artifact is then called `source-check-failed.…`, with the same fields, so that you can see which packages passed. It's no evidence for any of them. When `Source.toml` itself is wrong or a member is missing, the run fails without an artifact.

`reader_sha256` is the SHA-256 of one line for each of those files, in the order of `git ls-tree -r`: its SHA-256, two spaces, its path and a line break.

A run shows that the files are the ones you recorded, that the form is right and that the reader gives the answers in `tests/cases.toml`. It doesn't show that the files came from the publisher, that those answers are correct law, or that you may keep or redistribute the files.

The warning `no check of its own` means that only you say which language the files are in, when the list was made, when each edition was shown and what an edition without an end means. Compare those with the publisher.

## How the Registry recognises a run

For commit `C` of a repository, all of this has to hold:

1. `.github/workflows/source-check.yml` at `C` is the text above, with a commit `S` that the Registry accepts.
2. The newest run of that file for `C` was started by `push` or `workflow_dispatch`, has `head_sha` `C`, belongs to that repository by its number, and ended in `success`. A run for a pull request doesn't count, because it checks a merged commit.
3. `referenced_workflows` of that run has one entry: this workflow at `S`.
4. The run has only one attempt and one job, `checkable-law / Source check`, that ended in `success` on a standard GitHub-hosted runner. Choose **Run workflow** for a fresh run. **Re-run jobs** adds an attempt to the old run. A larger runner doesn't count: an organisation can give one its own image and choose its name.
5. The run has exactly one artifact with a name as above.

For one package, the SHA-256 in that name is the one of the released `source.json`.

For a package of a workspace, all of this has to hold too:

1. The SHA-256 in the name is the one of the JSON file in the artifact.
2. `result` is `passed`. `source`, `core` and `workflow` are those of `C`, `Source.lock` at `C` and `S`, and `run` is this very run and attempt.
3. The folders in `packages` are the `members` of `Source.toml` at `C`, all of them and in that order, and each has `passed`.
4. The item with the chosen folder has the released `jurisdiction`, `name`, `version` and SHA-256 of `source.json`.

A package's result never counts by itself or with that of another run. A new commit needs a new run, also when only a shared reader changed.

The name of a job or a check alone proves nothing, because anyone can use it. `S` also fixes which source-cores are approved.

## Test it

```sh
source-check/cli.sh check-tool
source-check/test.sh check-tool <release of source-core> <folder of source-template>
```

A release is a folder with `Source.lock` and `source-core-<version>-x86_64-unknown-linux-musl`. [`build.sh`](build.sh) makes that binary, with Rust 1.88.0 and its target `x86_64-unknown-linux-musl`. The test needs Linux, `sudo` without a password, `jq`, Python 3 and the rustup toolchain `1.88`. The test makes every Source from the template's invented law.

It also tries what the workflow doesn't accept yet: readers that are programs. A program that checks your files only shows that you think they're right, so accepting one takes more than this test.
