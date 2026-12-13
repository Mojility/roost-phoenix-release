FROM hexpm/elixir:1.20.5-erlang-29.1.3-debian-trixie-20261123-slim AS builder
WORKDIR /app
COPY . .
RUN MIX_ENV=prod mix release
