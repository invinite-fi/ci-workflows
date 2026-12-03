# ci-workflows

Reusable GitHub Actions workflows for invinite-fi repositories. A repository
calls one from a job:

```yaml
jobs:
  review:
    uses: invinite-fi/ci-workflows/.github/workflows/<workflow>.yml@main
```

## Workflows

| Workflow | What it does |
| --- | --- |
| `claude-code-review.yml` | Claude reviews a pull request and comments on it. Inputs, all optional: `instructions` adds to the review prompt (what this repository's reviews should look for), `prompt` replaces it, `model` is `claude-sonnet-5-5` unless set. Claude also follows the calling repository's `CLAUDE.md`. Call it on `pull_request`; the calling job grants `contents: read`, `pull-requests: write` and `id-token: write`. Skips drafts, Dependabot and pull requests from forks, which get no `id-token`. |
| `claude-ticket-check.yml` | For private repositories only. When a pull request closes, Claude (read-only) checks whether it met the goal of its work-board ticket. The job finds the ticket by a `Refs #<number>` in the pull request description first, then by an open issue whose `Branch:` line names the pull request's branch. It writes the decision on the ticket as a comment, and closes the ticket when the goal is met by a pull request merged into the default branch. Input, optional: `model` is `claude-sonnet-5-5` unless set. Call it on `pull_request` with `types: [closed]`; the calling job grants `contents: read`, `pull-requests: read`, `issues: write` and `id-token: write`. Skips Dependabot and pull requests from forks, which get no `id-token`. |

## Claude, without a key

Workflows that call Claude hold no Anthropic API key, and are named
`claude-*.yml`. The job's GitHub OIDC token is exchanged for a short-lived
Anthropic token through a federation rule that trusts only jobs running one of
this repository's `claude-*.yml` workflows from `main`, for an invinite-fi
repository, on the events the rule lists: other workflows here get no token.
The rule, the workspace `ci` and its limits are in
invinite-fi/invinite-upcloud-dev, `platform/anthropic/apps/ci.yaml`.

Because whatever reaches `main` here runs with that trust, `main` is protected:
changes arrive through reviewed pull requests.
