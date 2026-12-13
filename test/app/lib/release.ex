defmodule Sample.Release do
  def migrate, do: raise("Packaging must never run migrations")
end
