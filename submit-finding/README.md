# Submit a finding

This action checks the form of a private finding submission. It sends the submission to Checkable Law's private intake only in a run started with `workflow_dispatch` that gives the submission's fingerprint. It assigns no CLF ID and publishes nothing.

**No public intake is open.** The 0.1 draft contract takes made-up law and made-up references only.

## Confirm before you send

1. Keep the submission file in a private repository. The action refuses to send from a public one.
2. Run `check finding submit finding.json` on your own machine, with [check](https://github.com/checkablelaw/cli) built from the commit `action.yml` names. It shows the full submission and its fingerprint, and sends nothing.
3. Save your token as the repository secret `CHECK_TOKEN`, and the intake's address as the variable `CHECK_API_URL`.
4. Start this workflow by hand with that fingerprint. If the file changed after you read it, the action refuses it.

```yaml
name: Finding

on:
  pull_request:
  workflow_dispatch:
    inputs:
      confirm:
        description: The fingerprint you read; leave it empty to check the form only
        default: ''

permissions:
  contents: read

jobs:
  validate:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full commit>
        with:
          persist-credentials: false
      - uses: checkablelaw/actions/submit-finding@<full commit>
        with:
          submission: finding.json

  submit:
    if: github.event_name == 'workflow_dispatch' && !github.event.repository.fork && github.event.repository.private
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full commit>
        with:
          persist-credentials: false
      - uses: checkablelaw/actions/submit-finding@<full commit>
        with:
          submission: finding.json
          confirm: ${{ inputs.confirm }}
          api-url: ${{ vars.CHECK_API_URL }}
          token: ${{ secrets.CHECK_TOKEN }}
```

Fill in the full commits of `actions/checkout` and of this repository. Keep the secret in the `submit` job alone: the job for pull requests doesn't need it. The action refuses to send unless the run was started with `workflow_dispatch`, in a private repository that is not a fork. A script with write access can start such a run too, so give that access only to people and tools you trust.

## What the log says

The action writes one word: `valid`, `received`, or the code of a refusal, such as `invalid_submission` or `intake_closed`. GitHub adds the step's inputs: the file's path, the fingerprint and the address, with the token masked. The report, its links and the receipt stay out of the log.

- `not_allowed_here`: the action doesn't send from this event or repository.
- `not_run`: `check` gave no code, for example because it couldn't read the file.

To see what is wrong with a file, run `check finding validate finding.json` on your own machine.

To read the receipt, set `CHECK_TOKEN` and `CHECK_API_URL` there and send the same file again. The intake returns the receipt it already gave:

```sh
check finding submit finding.json --confirm=<fingerprint>
```
