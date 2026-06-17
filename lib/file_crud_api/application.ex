defmodule FileCrudApi.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      if Application.get_env(:file_crud_api_ex, :start_server, true) do
        [FileCrudApi.Store, {Bandit, plug: FileCrudApi.Router, port: 8080}]
      else
        [FileCrudApi.Store]
      end

    opts = [strategy: :one_for_one, name: FileCrudApi.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
