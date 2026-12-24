# Checks a finished Mix release, archives it and writes its description for Roost.
# It reads the files only: no module of the application is loaded and nothing of it runs.
defmodule Pack do
  # Debian 13, on which Roost runs releases, has this C library.
  @glibc {2, 41}
  @machines %{62 => "amd64", 183 => "arm64"}
  @segment "[A-Za-z0-9_-][A-Za-z0-9._-]*"
  @limit 256 * 1024 * 1024

  def run([workspace]) do
    project = env("PROJECT", ".")
    check(project =~ ~r/\A(\.|#{@segment}(\/#{@segment})*)\z/ and byte_size(project) <= 255, "Invalid project path")
    root = root(workspace, project)
    name = env("RELEASE", Path.basename(root))
    check(name =~ ~r/\A[a-z][a-z0-9_]{0,63}\z/, "Invalid release name")

    check(File.regular?(Path.join(root, "bin/" <> name)) and
            File.regular?(Path.join(root, "releases/start_erl.data")),
          "No finished release #{name} in #{root}. Run MIX_ENV=prod mix release first")

    arch = arch(root)
    glibc(root)
    migrate = migration(root)
    commit = env("GITHUB_SHA", "")
    repository = env("GITHUB_REPOSITORY_ID", "")
    check(commit =~ ~r/\A[0-9a-f]{40}\z/ and repository =~ ~r/\A[1-9][0-9]*\z/, "Run this in GitHub Actions")

    out = Path.join(env("RUNNER_TEMP", System.tmp_dir!()), "roost-#{name}-#{arch}")
    File.rm_rf!(out)
    File.mkdir_p!(out)
    file = "#{name}-linux-#{arch}.tar.gz"
    archive = Path.join(out, file)

    {_, 0} =
      System.cmd("tar", ~w(--sort=name --owner=0 --group=0 --numeric-owner -czf) ++ [archive, "-C", root, "."])

    check(File.stat!(archive).size <= @limit, "The archive must be at most 256 MiB. Remove large files from priv")
    # Every value has been checked, so none of them needs an escape in JSON.
    json =
      ~s({"version":3,"repository_id":#{repository},"commit":"#{commit}","project_path":"#{project}",) <>
        ~s("release":"#{name}","migrate":"#{migrate}","targets":[) <>
        ~s({"os":"linux","arch":"#{arch}","file":"#{file}","sha256":"#{digest(archive)}"}]}\n)

    File.write!(Path.join(out, if(project == ".", do: "roost.json", else: "roost-#{name}.json")), json)
    if output = System.get_env("GITHUB_OUTPUT"), do: File.write!(output, "dir=#{out}\n", [:append])
    IO.puts(json)
  end

  defp root(workspace, project) do
    base = Path.join([workspace, project, "_build/prod/rel"])

    case {env("RELEASE_DIR", ""), env("RELEASE", "")} do
      {"", ""} ->
        case Path.wildcard(Path.join(base, "*/releases/start_erl.data")) do
          [one] -> one |> Path.dirname() |> Path.dirname()
          [] -> stop("No finished release in #{base}. Run MIX_ENV=prod mix release first")
          _ -> stop("More than one release in #{base}. Set release")
        end

      {"", name} -> Path.join(base, name)
      {dir, ""} when dir != "" -> stop("release-dir needs release")
      {dir, _name} -> Path.expand(dir, workspace)
    end
  end

  # The runtime of the release says which processor it is for.
  defp arch(root) do
    with [beam] <- Path.wildcard(Path.join(root, "erts-*/bin/beam.smp")),
         <<127, "ELF", 2, 1, _::binary-size(12), machine::little-16, _::binary>> <- File.read!(beam),
         arch when arch != nil <- @machines[machine] do
      arch
    else
      _ -> stop("The release must include a Linux Erlang runtime. Build it on Linux, without include_erts: false")
    end
  end

  # A program needs at least the newest C library version that it names.
  defp glibc(root) do
    files =
      Path.wildcard(Path.join(root, "erts-*/bin/*")) ++ Path.wildcard(Path.join(root, "lib/**/*.so*")) ++
        Path.wildcard(Path.join(root, "lib/*/priv/**/*"))

    for file <- Enum.uniq(files), File.regular?(file), elf = elf(file), elf != nil do
      name = Path.relative_to(file, root)
      check(not String.contains?(elf, "libc.musl-") and not String.contains?(elf, "ld-musl-"),
        "#{name} is for Alpine. Build the release on Debian 13 or Ubuntu 24.04")

      newest =
        ~r/GLIBC_(\d+)\.(\d+)/
        |> Regex.scan(elf, capture: :all_but_first)
        |> Enum.map(fn [major, minor] -> {String.to_integer(major), String.to_integer(minor)} end)
        |> Enum.max(fn -> {0, 0} end)

      check(newest <= @glibc, "#{name} needs a newer C library than Debian 13 has. Build the release on Debian 13 or Ubuntu 24.04")
    end
  end

  defp elf(file) do
    head = File.open!(file, [:read, :raw, :binary], &:file.read(&1, 4))
    if head == {:ok, <<127, "ELF">>}, do: File.read!(file)
  end

  defp migration(root) do
    wanted = env("MIGRATE", "")

    check(wanted == "" or (byte_size(wanted) <= 255 and
            wanted =~ ~r/\A[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*\.[a-z_][a-z0-9_]*\(\)\z/),
          "Invalid migration function")

    calls =
      for beam <- Path.wildcard(Path.join(root, "lib/*/ebin/Elixir.*.beam")),
          wanted != "" or String.ends_with?(beam, ".Release.beam"),
          {:ok, {module, [exports: exports]}} <- [:beam_lib.chunks(String.to_charlist(beam), [:exports])],
          {function, 0} <- exports,
          call = String.trim_leading(Atom.to_string(module), "Elixir.") <> "." <> Atom.to_string(function) <> "()",
          if(wanted == "", do: function == :migrate, else: call == wanted),
          do: call

    case calls do
      [call] -> call
      [] -> stop("Missing migration export. Run mix phx.gen.release, or set migrate")
      _ -> stop("Ambiguous migration: #{Enum.join(calls, ", ")}. Set migrate")
    end
  end

  defp digest(path) do
    path
    |> File.stream!(1_048_576)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp env(name, default) do
    case System.get_env(name) do
      empty when empty in [nil, ""] -> default
      value -> value
    end
  end

  defp check(true, _), do: :ok
  defp check(false, message), do: stop(message)

  defp stop(message) do
    IO.puts(:stderr, "::error::#{message}.")
    System.halt(1)
  end
end

Pack.run(System.argv())
