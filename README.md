# Roost Phoenix release

Give Roost a version of your application. Build and test it as you like, then use two
small actions in your own workflow. They build nothing and need no Roost credentials.

| Action | What it does |
| --- | --- |
| `pack` | Checks a finished `mix release`, archives it and writes a description of it |
| `publish` | Attaches the archives and the description to the GitHub Release of the tag |

```yaml
name: Release
on:
  push:
    tags: ["v*"]
permissions:
  contents: write
jobs:
  release:
    runs-on: ubuntu-24.04-arm
    env:
      MIX_ENV: prod
    steps:
      - uses: actions/checkout@v7
      - uses: erlef/setup-beam@v1
        with:
          version-file: .tool-versions
          version-type: strict
      - run: mix deps.get --only prod
      - run: mix compile
      - run: mix assets.deploy
      - run: mix release
      - uses: Mojility/roost-phoenix-release/pack@<commit>
        id: pack
      - uses: Mojility/roost-phoenix-release/publish@<commit>
        with:
          dir: ${{ steps.pack.outputs.dir }}
```

Replace `<commit>` with a reviewed commit of this repository. Build on Debian 13 or
Ubuntu 24.04: Roost runs releases on Debian 13. Use `ubuntu-24.04-arm` for a system on AWS
and `ubuntu-24.04` for one on a Roost-operated server. `pack` needs Elixir 1.16 or later.

`pack` finds the one release in `_build/prod/rel` and the one `Release` module with
`migrate/0`. Set `project-path`, `release`, `migrate` or `release-dir` when that does not
fit. It reads the files of the release and runs none of your code. It refuses a release
without its own Erlang runtime, one for Alpine, and one that needs a newer C library.

`publish` makes the release as a draft, adds the files and then publishes it, so it also
works with immutable releases. A tag with a hyphen, such as `v1.2.0-rc.1`, becomes a
pre-release. When you have made the release already, it only adds the files. For more than
one architecture or application, pack each in its own job, pass the directories on with
`actions/upload-artifact`, and publish them together.

You can also make both files yourself: an archive of the release directory, and
`roost.json` (or `roost-NAME.json` for each of several applications):

```json
{"version":3,"repository_id":123,"commit":"<40 hex digits>","project_path":".",
 "release":"my_app","migrate":"MyApp.Release.migrate()",
 "targets":[{"os":"linux","arch":"arm64","file":"my_app-linux-arm64.tar.gz","sha256":"<64 hex digits>"}]}
```

## Building with this repository

The earlier way still works: the action at the root and the reusable workflow build native
Linux releases on AMD64 and ARM64 from your Dockerfile and keep them as workflow
artifacts. The Dockerfile is a build input. No image is published.

For one architecture, run the composite action after checking out the workflow
commit with persisted credentials disabled. The runner must be native Linux
with Docker, Git, Bash, GNU tar and file. Pin the action to a reviewed SHA.

The default project is the repository root. Set `project-path` for a monorepo.
The project directory is the Docker context unless `root-context: true` is
set for projects that need siblings. Only committed files enter the build.
The project's Dockerfile must have a `builder` stage (override with `target`)
that includes Elixir and a completed production release.

The action infers one release in WORKDIR/_build/prod/rel and one exported
zero-argument Release.migrate function. Specify `release` and/or `migrate`
when ambiguous. An absolute `release-dir` requires a release name.
It inspects BEAM exports without invoking migrations and checks the bundled
runtime architecture. Customer code executes during Docker build. Use
isolated runners without production secrets.

Each native job uploads `roost-release-SHA-KEY-linux-ARCH` (release.tgz)
and the same name with `-sha256` (SHA256SUMS and roost-release.json).
KEY is the first 16 lowercase hex digits of SHA-256 of the exact project
path, including the dot for root. Retention is 30 days. The manifest names
the full commit, project path, release and migration. The digest covers the
tarball itself. Version 1 consumers should keep their existing pin until
they understand target-specific names.

## Parallel release workflow

Call once per project after the caller's quality gate. Replace the placeholder
with the reviewed workflow commit. For a conventional root project omit
`with` entirely.

```yaml
jobs:
  release:
    needs: test
    permissions:
      contents: read
    uses: Mojility/roost-phoenix-release/.github/workflows/release.yml@<commit>
    with:
      project-path: apps/web
```

Two native hosted runners build concurrently. A final job compares identity,
then uploads `roost-release-SHA-KEY-index` containing index.json with version
2, repository_id, commit, project_path, release, migrate and two targets.
Each has os, arch, artifact and sha256. Require the successful run and both
targets before promotion. The deploying provider verifies the chosen archive
and runtime compatibility. The build does not grant deployment authority.
