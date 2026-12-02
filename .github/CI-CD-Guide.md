# CI/CD Guide

This repo uses the kTemplate `v0.1.1` workflows. The full guide is
[CI-CD-Guide.md in kTemplate](https://github.com/Kiriketsuki/kTemplate/blob/v0.1.1/.github/CI-CD-Guide.md).

## Workflows

| Workflow | Trigger | Purpose |
|:---------|:--------|:--------|
| `ci.yml` | PR | Checks the PR title, the branch name and the workflows with `actionlint` |
| `ci-go.yml` | Push to `main`, `epic/**`, `feature/**`. PR to `main`, `epic/**` | Builds and tests the Go code against a Redis service |
| `ste-lint.yml` | PR | Lints the PR text and the changed Markdown with kilint |
| `issue-branch-handler.yml` | An issue gets the `start` label | Makes the issue branch and a draft PR |
| `release.yml` | A person pushes a calver tag | Makes the GitHub Release |

## Versions

The version is a calver tag, `v<YY>.<Major>.<Minor>.<Patch>`. No file holds it, and no merge
bumps it. To release, run this command and push the tag that it prints:

```bash
npx --yes github:Kiriketsuki/kTemplate#v0.1.1 release --dry-run
```

## Branches

1. Create an issue with a type label: `epic`, `feature`, `task`, `bug` or `hotfix`.
2. Add the `start` label. The handler makes the branch and a draft PR.
3. Squash-merge the PR into its parent branch.
