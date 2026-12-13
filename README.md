# Roost Phoenix release

Publish a native Linux x86-64 release for Roost Fleet from your existing Dockerfile.
This composite GitHub Action builds the checked-out commit, verifies the migration
export without running it, and uploads two artifacts. It needs no hosting
credentials and does not deploy.

## Example

Save this workflow in the application repository. Pin the action to a reviewed
commit SHA for production builds.

```yaml
name: Roost release
on:
  push:
    branches: [main]
  workflow_dispatch:
permissions:
  contents: read
jobs:
  release:
    runs-on: ubuntu-24.04
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: Mojility/roost-phoenix-release@v1
        with:
          project-path: apps/web
          release: example
          migrate: Example.Release.migrate()
```

## Build contract

Use an x86-64 Ubuntu runner with Docker and a Dockerfile compatible with
Debian 13 guests. The selected stage must contain Elixir and a production
Mix release with its own ERTS. The action pipes a Git archive of the project
to Docker. Include all build inputs in that directory in Git. Sibling
directories, local modifications, submodule contents and checkout credentials
are unavailable. Keep secrets out of the repository and the release.

| Input | Meaning | Default |
| --- | --- | --- |
| `project-path` | Mix project directory and build context, relative to the repository | `.` |
| `release` | Mix release name | Required |
| `migrate` | Exported Elixir function of arity zero, including parentheses | Required |
| `target` | Dockerfile build stage | `builder` |
| `release-dir` | Absolute release directory in that stage | Below its working directory at `_build/prod/rel/<release>` |

Publish one project per repository commit. Fleet identifies a build by the
repository ID and full commit SHA. The job uploads these artifacts for 30 days.

- `roost-release-<sha>` contains only `release.tgz`, smaller than 1 GiB.
- `roost-release-<sha>-sha256` contains `SHA256SUMS` and `roost-release.json`
  with the commit, project path, release name and migration entry point.

The action output `sha256` is the digest of the compressed release. A successful
build does not establish runtime readiness. Fleet separately qualifies the
artifact, binds the database, and checks for HTTP 200 with body `ready` at
`/health/ready` during an approved deployment.
