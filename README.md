# File CRUD API — Elixir

An asynchronous CRUD REST API that reads from and writes to a JSON file, implemented in Elixir as a companion to the [Go implementation](https://github.com/dukalskis/file-crud-api).

The Go version serialises all operations through a single owner goroutine using channels. This Elixir version follows the same pattern with a `GenServer` and adds a bonus: **reads bypass the GenServer entirely and go directly to an ETS table**, allowing fully concurrent reads with no bottleneck.

## Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `POST` | `/records` | Create a new record |
| `GET` | `/records/:id` | Read a record by id |
| `PUT` | `/records/:id` | Replace a record by id |
| `DELETE` | `/records/:id` | Delete a record by id |

A record is a JSON object with any fields, but `id` (unsigned integer) is mandatory:

```json
{
  "id": 123,
  "name": "Alice",
  "likes": ["apples", "bananas"]
}
```

## Architecture

- **`FileCrudApi.Store`** — `GenServer` that owns the ETS table and the JSON file on disk.
  - **Writes** (`create`, `update`, `delete`) go through `GenServer.call` — serialised to prevent races, flushed to disk atomically on every mutation (write to `.tmp`, then `File.rename/2`).
  - **Reads** go directly to the ETS table from the caller's process — fully concurrent, no GenServer involved.
- **`FileCrudApi.Router`** — `Plug.Router` handling the four HTTP endpoints.
- **`FileCrudApi.Application`** — OTP supervisor that starts the Store and the Bandit HTTP server.

## Setup

### Prerequisites

Install [asdf](https://asdf-vm.com) and the Erlang + Elixir plugins:

```bash
asdf plugin add erlang
asdf plugin add elixir
```

The required versions are pinned in `.tool-versions`:

```
erlang 29.0.1
elixir 1.20.1-otp-29
```

Install them:

```bash
asdf install
```

### Install dependencies

```bash
mix deps.get
```

## Running the server

```bash
mix run --no-halt
```

The server starts on port **8080**. For an interactive shell with the application running:

```bash
iex -S mix
```

## Running the tests

```bash
mix test
```

Each test spins up its own isolated `Store` process with a unique ETS table and a temporary file, so the full suite runs concurrently (`async: true`). The test suite covers the full CRUD lifecycle, all validation and not-found error cases, file persistence across restarts, atomic writes and a 1000-task concurrent-create stress test.
