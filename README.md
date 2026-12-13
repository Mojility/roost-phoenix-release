# Roost Phoenix release

Build native Linux Mix releases on AMD64 and ARM64. The Dockerfile is a
build input. No image is published and no deployment credentials are needed.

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
