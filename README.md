# ci-workflows

Reusable GitHub Actions workflows, actions and Renovate presets for invinite-fi
repositories. A repository calls a workflow from a job, and an action from a
step; an action runs in the calling job, with the token it grants:

```yaml
jobs:
  review:
    uses: invinite-fi/ci-workflows/.github/workflows/<workflow>.yml@main
  release:
    steps:
      - uses: invinite-fi/ci-workflows/<action>@main
```

## Workflows

| Workflow | What it does |
| --- | --- |
| `claude-code-review.yml` | Claude reviews a pull request, and the workflow comments on it: inline on each issue, or once when there is none. Inputs, all optional: `instructions` adds to the review prompt (what this repository's reviews should look for), `prompt` replaces it, `model` is `claude-sonnet-5-5` unless set, `approve: true` approves the pull request when the review raises nothing (see below). Claude also follows the calling repository's `CLAUDE.md`, as on the base branch. Call it on `pull_request`; the calling job grants `contents: read`, `pull-requests: write` and `id-token: write`. Skips drafts, Dependabot and pull requests from forks, which get no `id-token`. |
| `claude-ticket-check.yml` | For private repositories only. When a pull request closes, Claude (read-only) checks whether it met the goal of its work-board ticket. The job finds the ticket by a `Refs #<number>` in the pull request description first, then by an open issue whose `Branch:` line names the pull request's branch. It writes the decision on the ticket as a comment, and closes the ticket when the goal is met by a pull request merged into the default branch. Input, optional: `model` is `claude-sonnet-5-5` unless set. Call it on `pull_request` with `types: [closed]`; the calling job grants `contents: read`, `pull-requests: read`, `issues: write` and `id-token: write`. Skips Dependabot and pull requests from forks, which get no `id-token`. |

## Actions

| Action | What it does |
| --- | --- |
| `release-notes` | A tag's GitHub release notes from the repository's `CHANGELOG.md` (Keep a Changelog): the version's section and its compare link. A prerelease without a section of its own gets its base version's. Fails when the changelog has no section for the tag, so a release check can run it before the tag exists. Inputs, all optional: `tag` is the pushed tag unless set, `changelog` is `CHANGELOG.md` unless set, `create: true` also makes the release, titled with the tag, unless the tag has one (the job grants `contents: write`). Output: `notes-file`. |
| `dependabot` | Fails when `.github/dependabot.yml` falls short of the defaults (`dependabot/check.sh`): every update waits a cooldown of 7 days or more, and a code ecosystem also groups its pull requests and waits 14 days for a major, 7 for a minor and 5 for a patch. docker, docker-compose and github-actions take `default-days` alone, as the semver keys break their parsing. On a Dependabot pull request it turns on GitHub's auto-merge, which squash-merges once the required checks pass; a GitHub Actions bump is left to a person, since `GITHUB_TOKEN` can't merge a workflow change. Call it on `pull_request` after `actions/checkout`; the job grants `contents: write` and `pull-requests: write`. `automerge: false` keeps the check alone. Auto-merge needs a public repository (GitHub Free has none for private ones), auto-merge allowed in its settings, and a required check, without which GitHub merges at once. |

## Renovate presets

`renovate/default.json` is `config:recommended`, a release age of 7 days (14
for a major, 5 for a patch) before an update is proposed, and the update merged
once its checks pass: by GitHub's auto-merge where the repository allows it,
otherwise by Renovate on its next run. A repository without checks gets no
merges, and a public one must require its checks, or GitHub merges at once.
Images from GHCR, Quay and ECR, which publish no release times, come without an
age.

Updates come grouped, and new pull requests open on Mondays, so each ecosystem
opens one or two a week: an ecosystem's patches and its minors from 1.0 on in
one pull request, families that must move together (svelte, vite, test, axum, tokio,
utoipa, opentelemetry) and an ecosystem's formatters each in their own with
their majors, and every GitHub Actions update in one, majors included. Any other
major comes alone, and so does a minor below 1.0, which semver lets break
things. A repository's own `groupName` rules come later and win, so a
repository that groups its GitHub Actions minor and patch updates itself splits
the Actions pull request in two. There is no hourly limit on new pull requests:
Renovate's default of 2 an hour would let a repository that runs Renovate once
on a Monday open only 2 a week.

```json
{ "extends": ["github>invinite-fi/ci-workflows//renovate/default"] }
```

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

## Paid by the plan's API credits

Claude runs as headless Claude Code (`claude -p`, through `claude/run.sh`),
which is billed as Claude Agent SDK usage: the Team plan's monthly API credits
pay for it. Runs started by `anthropics/claude-code-action` count as Claude Code
usage, which those credits don't cover
([Anthropic](https://support.claude.com/en/articles/17154008)), so these
workflows don't use the action. When Claude's run fails, the job's log shows the
error Claude reports, such as a credit balance that is too low.

## Approving without a person

With `approve: true`, `claude-code-review.yml` approves the reviewed head
commit as the Claude GitHub App when Claude raises nothing, which meets a
required review. The app must be installed on the calling repository. Its
token is issued only to a workflow identical to the default branch's, so a
pull request that adds or changes a workflow can't approve itself; GitHub
Actions' own token must stay unable to approve, since any branch's workflow
can use it. Branch protection should dismiss an approval when commits are
pushed after it; each push is reviewed again. The token comes from the
exchange claude-code-action uses, which is not documented: if it changes,
approvals stop and a person approves.

Claude reviews the pull request's code with the base commit's Claude config:
`.claude/`, `.mcp.json`, `CLAUDE.md`, `AGENTS.md` and the like
(`review/trusted-config.sh`). A pull request's own hooks would otherwise run
with the job's tokens, and its `CLAUDE.md` would steer the review that decides
approval.

This repository reviews itself this way through `review.yml`. A pull request
that changes `review.yml` gets no approval token, so a person approves it.
