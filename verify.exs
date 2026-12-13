# Inspect exports only. Never load customer modules or invoke a migration.
[dir, release, migration] = System.argv()

roots =
  if release == "",
    do:
      Path.wildcard(Path.join(dir, "*/releases/start_erl.data"))
      |> Enum.map(&Path.dirname(Path.dirname(&1))),
    else: [dir]

[root] = roots
name = if release == "", do: Path.basename(root), else: release
if not Regex.match?(~r/\A[a-z][a-z0-9_]{0,63}\z/, name), do: raise("Invalid release")
files = Path.wildcard(Path.join(root, "lib/*/ebin/Elixir.*.beam"))

candidates =
  if migration == "" do
    Enum.filter(files, &String.ends_with?(&1, ".Release.beam"))
  else
    module = migration |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
    Enum.filter(files, &(Path.basename(&1) == "Elixir." <> module <> ".beam"))
  end

calls =
  for beam <- candidates,
      {:ok, {module, [exports: exports]}} = :beam_lib.chunks(String.to_charlist(beam), [:exports]),
      {function, 0} <- exports,
      call =
        String.trim_leading(Atom.to_string(module), "Elixir.") <>
          "." <> Atom.to_string(function) <> "()",
      (migration == "" and function == :migrate) or migration == call,
      do: call

case calls do
  [call] -> IO.puts("#{name} #{call}")
  _ -> raise "Missing migration export or ambiguous migration. Specify migrate."
end
