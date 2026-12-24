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

- `app`: Phoenix endpoint (`NdrRescue`, bandit) built from `Dockerfile`
- `db`: PostgreSQL 17

Common tasks:

    docker compose run --rm app mix test
    docker compose run --rm app mix fmt
    docker compose run --rm app mix precommit

## Phoenix scaffold notes

- App name `ndr_rescue`, module `NdrRescue`, PostgreSQL via Ecto.
- Database settings come from `DB_HOST`, `POSTGRES_USER`, `POSTGRES_PASSWORD`
  and `POSTGRES_DB`; the test database is `<POSTGRES_DB>_test`.
- `mix setup` (inside the container) installs deps, runs migrations and builds assets.

## Learn more

- Official website: https://www.phoenixframework.org/
- Guides: https://hexdocs.pm/phoenix/overview.html
- Docs: https://hexdocs.pm/phoenix
- Forum: https://elixirforum.com/c/phoenix-forum
- Source: https://github.com/phoenixframework/phoenix
