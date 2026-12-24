# Dellivery NDR Rescue Pilot

Contacts customers after a failed delivery attempt (NDR), agrees a fix over chat,
and writes the confirmed outcome to the TMS. The ops desk can watch and take over.

Status: application scaffold in place (Phoenix 1.8, no business logic yet).

- [CONVENTIONS.md](CONVENTIONS.md): rules for every contributor and AI tool
- [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md): requirements and decisions

## Development (Docker only)

Nothing is installed on the host. The stack runs entirely in Docker Compose:

    cp .env.example .env   # local overrides; .env is git-ignored
    docker compose build
    docker compose up      # app on http://localhost:4000

Services:

- `app`: Phoenix endpoint (`NdrRescue`, bandit)
- `db`: PostgreSQL 17 with a persistent `pgdata` volume

The app service bind-mounts the repository over `/app`. Compiled artifacts live
outside the mount, in the `deps` and `mix_build` named volumes, which are seeded
from the image build. Editing files under `lib/`, `config/` or `assets/` is picked
up by the Phoenix code reloader and the esbuild/tailwind watchers; no image
rebuild is required. Rebuild only when `mix.exs`, `mix.lock` or the `Dockerfile`
change.

### Tests

    docker compose run --rm -e MIX_ENV=test app mix test

The first test run also compiles the test environment into `mix_build`; later
runs reuse it. Tests use the same `db` service with a separate
`<POSTGRES_DB>_test` database, which the `mix test` alias creates and migrates.

### Other common tasks

    docker compose run --rm app mix deps.get
    docker compose run --rm app mix fmt
    docker compose run --rm -e MIX_ENV=test app mix precommit

## Phoenix scaffold notes

- App name `ndr_rescue`, module `NdrRescue`, PostgreSQL via Ecto.
- Database settings come from `DB_HOST`, `POSTGRES_USER`, `POSTGRES_PASSWORD`
  and `POSTGRES_DB`; the test database is `<POSTGRES_DB>_test`.
- `mix.lock` is committed; regenerate it in the container with the
  `mix deps.get` command above so it matches the lock used to build the image.

## Learn more

- Official website: https://www.phoenixframework.org/
- Guides: https://hexdocs.pm/phoenix/overview.html
- Docs: https://hexdocs.pm/phoenix
- Forum: https://elixirforum.com/c/phoenix-forum
- Source: https://github.com/phoenixframework/phoenix
