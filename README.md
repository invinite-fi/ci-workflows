# ci-workflows

Reusable GitHub Actions workflows for invinite-fi repositories. A repository
calls one from a job:

```yaml
jobs:
  review:
    uses: invinite-fi/ci-workflows/.github/workflows/<workflow>.yml@main
```

## Claude, without a key

Workflows that call Claude hold no Anthropic API key. The job's GitHub OIDC
token is exchanged for a short-lived Anthropic token through a federation rule
that trusts only jobs running a workflow of this repository from `main`, for
an invinite-fi repository, on the events the rule lists. The rule, the
workspace `ci` and its limits are in invinite-fi/invinite-upcloud-dev,
`platform/anthropic/apps/ci.yaml`.

Because whatever reaches `main` here runs with that trust, `main` is protected:
changes arrive through reviewed pull requests.
