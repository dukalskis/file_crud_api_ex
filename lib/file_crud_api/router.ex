defmodule FileCrudApi.Router do
  use Plug.Router
  use Plug.ErrorHandler

  plug(Plug.Parsers,
    parsers: [:json],
    json_decoder: Jason,
    pass: ["*/*"]
  )

  plug(:match)
  plug(:dispatch)

  post "/records" do
    case FileCrudApi.Store.create(conn.body_params) do
      {:ok, created} ->
        send_json(conn, 201, created)

      {:error, :missing_id} ->
        send_error(conn, 400, "record must contain an unsigned integer 'id' field")

      {:error, :already_exists} ->
        send_error(conn, 409, "record already exists")

      {:error, reason} ->
        send_error(conn, 500, inspect(reason))
    end
  end

  get "/records/:id" do
    case parse_id(id) do
      {:error, :bad_id} ->
        send_error(conn, 400, "id must be an unsigned integer")

      {:ok, int_id} ->
        case FileCrudApi.Store.read(int_id) do
          {:ok, record} -> send_json(conn, 200, record)
          {:error, :not_found} -> send_error(conn, 404, "record not found")
        end
    end
  end

  put "/records/:id" do
    with {:ok, int_id} <- parse_id(id),
         {:ok, updated} <- FileCrudApi.Store.update(int_id, conn.body_params) do
      send_json(conn, 200, updated)
    else
      {:error, :bad_id} -> send_error(conn, 400, "id must be an unsigned integer")
      {:error, :not_found} -> send_error(conn, 404, "record not found")
      {:error, reason} -> send_error(conn, 500, inspect(reason))
    end
  end

  delete "/records/:id" do
    with {:ok, int_id} <- parse_id(id),
         :ok <- FileCrudApi.Store.delete(int_id) do
      send_resp(conn, 204, "")
    else
      {:error, :bad_id} -> send_error(conn, 400, "id must be an unsigned integer")
      {:error, :not_found} -> send_error(conn, 404, "record not found")
      {:error, reason} -> send_error(conn, 500, inspect(reason))
    end
  end

  match _ do
    send_error(conn, 404, "not found")
  end

  @impl Plug.ErrorHandler
  def handle_errors(conn, %{kind: _kind, reason: _reason, stack: _stack}) do
    send_json(conn, 400, %{error: "invalid request body"})
  end

  defp parse_id(str) do
    case Integer.parse(str) do
      {n, ""} when n >= 0 -> {:ok, n}
      _ -> {:error, :bad_id}
    end
  end

  defp send_json(conn, status, data) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(data))
  end

  defp send_error(conn, status, message) do
    send_json(conn, status, %{error: message})
  end
end
