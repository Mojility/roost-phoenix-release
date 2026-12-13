# Check exports without loading the application or running a migration.
[root, migration] = System.argv()

{modules, [function]} =
  migration |> String.trim_trailing("()") |> String.split(".") |> Enum.split(-1)

module = "Elixir." <> Enum.join(modules, ".")

with [beam] <- Path.wildcard(Path.join(root, "lib/*/ebin/#{module}.beam")),
     {:ok, {name, [exports: exports]}} <- :beam_lib.chunks(String.to_charlist(beam), [:exports]),
     true <- Atom.to_string(name) == module,
     true <- Enum.any?(exports, fn {f, arity} -> Atom.to_string(f) == function and arity == 0 end) do
  IO.puts("Verified migration export #{migration}")
else
  _ -> raise "Missing migration export #{migration}"
end
