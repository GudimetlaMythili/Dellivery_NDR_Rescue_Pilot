# Dev image for the NDR Rescue Phoenix app. Everything runs in Docker;
# nothing is installed on the host.
FROM elixir:1.18-otp-27

ENV MIX_ENV=dev \
    HEX_HOME=/root/.hex

RUN apt-get update \
    && apt-get install -y --no-install-recommends git inotify-tools ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install and cache dependencies first
COPY mix.exs mix.lock* ./
RUN mix local.hex --force \
    && mix local.rebar --force \
    && mix deps.get

COPY . .

RUN mix deps.compile \
    && mix compile \
    && mix assets.setup \
    && mix assets.build

EXPOSE 4000

CMD ["mix", "phx.server"]
