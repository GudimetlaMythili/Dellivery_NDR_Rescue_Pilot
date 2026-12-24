# Dev image for the NDR Rescue Phoenix app. Everything runs in Docker;
# nothing is installed on the host.
FROM elixir:1.18-otp-27

ENV MIX_ENV=dev

# git: deps include GitHub-sourced packages (heroicons, daisyui).
# inotify-tools: Phoenix code reloader and asset watchers on Linux.
RUN apt-get update \
    && apt-get install -y --no-install-recommends git inotify-tools ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Dependency layer: cached until mix.exs/mix.lock change. Fetch deps for all
# environments so MIX_ENV=test runs need no extra downloads.
COPY mix.exs mix.lock* ./
RUN mix local.hex --force \
    && mix local.rebar --force \
    && mix deps.get --only dev \
    && mix deps.get --only test

# Preseed deps/ and _build/ inside the image. At runtime these directories are
# named volumes, and Docker seeds each empty volume from this image layer, so
# containers start with compiled deps instead of downloading from scratch.
COPY . .
RUN mix deps.compile \
    && mix compile \
    && MIX_ENV=test mix deps.compile \
    && MIX_ENV=test mix compile \
    && mix assets.setup \
    && mix assets.build

EXPOSE 4000

CMD ["mix", "phx.server"]
