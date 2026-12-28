<img src=".github/assets/header.webp" width="840" alt="Checkable Law Actions">

# GitHub Actions

GitHub Actions for projects that work with the open standards of [Checkable Law](https://checkablelaw.org). Each action has its own folder, with its README, code and tests.

| Action | What it does |
|---|---|
| [`vlrs-check`](vlrs-check/README.md) | Checks that a project's `formalisation.json` and fault rows match the format that VLRS, the Verified Legal Reference Standard, shares with other projects |
| [`source-check`](source-check/README.md) | Builds every package of one commit of a Source, with the source-core that its `Source.lock` names. It's a reusable workflow |

Checkable Law is an alpha platform, and these actions are alpha software: their options and reports can change. They have no tagged release yet, so pin the full commit you want to use.

The folder [`submit-finding`](submit-finding/README.md) holds an action that is still being tested, with made-up cases only. No public intake is open, so it isn't ready for use.

## Use VLRS check

Add this file to your repository as `.github/workflows/vlrs-check.yml`, with the full commits filled in:

```yaml
name: VLRS check
on: [push, pull_request]
permissions:
  contents: read
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full commit>
      - uses: checkablelaw/actions/vlrs-check@<full commit>
        with:
          fail-on: issues
```

The job summary lists each check and the issues it found. With `fail-on: issues` the step fails when there is one. Without it, the step reports and passes. The check needs no token and opens no connection unless you set `feed: true`.

[Its README](vlrs-check/README.md) lists every option, the limits and how to run it on your own machine. [The guide](https://checkablelaw.org/docs/github-actions) explains the report.

## Contributing

[The contributing guide](https://github.com/checkablelaw/.github/blob/main/CONTRIBUTING.md) says how to propose a change.

## Security

If an action passes where it should fail, or does more than its README says, report it privately, as [the security policy](https://github.com/checkablelaw/.github/blob/main/SECURITY.md) says.

## Licence

The actions are under the Apache License 2.0. See [the licence](LICENSE) and each action's NOTICE. [A separate notice](.github/assets/NOTICE.md) covers the names in `.github/assets`.

## Part of Checkable Law

VLRS check reads the format of VLRS. Checkable CLI compares citations with the publisher's text:

<a href="https://github.com/checkablelaw/vlrs"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/wordmark-vlrs-dark.png"><img src=".github/assets/wordmark-vlrs-light.png" height="50" alt="VLRS"></picture></a>
<a href="https://github.com/checkablelaw/cli"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/wordmark-cli-dark.png"><img src=".github/assets/wordmark-cli-light.png" height="50" alt="Checkable CLI"></picture></a>

[Read the guides](https://checkablelaw.org/docs) or see [all standards and tools](https://github.com/checkablelaw).
