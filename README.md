# deploy branch

Release pointers for the pull agent (docs/deployment.md on `main`). Written only by CI:
a ruleset lets only the deploy key held by the GitHub environment `deploy` update this branch.

- `releases/<node>.json`: the system each node runs, written after each merge to `main`.
- `candidates/<node>.json`: a system under trial in the merge queue, on an online canary. Removed after the trial.
