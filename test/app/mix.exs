defmodule Sample.MixProject do
  use Mix.Project
  def project, do: [app: :sample, version: "0.1.0"]
  # Its library links to OpenSSL, which must also load on the machine that runs the release.
  def application, do: [extra_applications: [:crypto]]
end
