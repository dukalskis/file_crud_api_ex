defmodule FileCrudApi.Store do
  use GenServer

  # --- Child spec (override so each named instance gets a unique supervisor id) ---

  def child_spec(opts) do
    name = Keyword.get(opts, :name, __MODULE__)

    %{
      id: name,
      start: {__MODULE__, :start_link, [opts]},
      type: :worker,
      restart: :permanent,
      shutdown: 500
    }
  end

  # --- Client API ---

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    file_path = Keyword.get(opts, :file_path, "data.json")
    GenServer.start_link(__MODULE__, {file_path, name}, name: name)
  end

  # Reads bypass the GenServer and go directly to ETS — concurrent, no bottleneck.
  # The ETS table is registered under the same atom as the server name.
  def read(id, server \\ __MODULE__) when is_integer(id) and id >= 0 do
    case :ets.lookup(server, id) do
      [{^id, record}] -> {:ok, record}
      [] -> {:error, :not_found}
    end
  end

  # Generous timeout: write operations flush to disk, which under heavy
  # concurrent load (e.g., tests firing 1000 calls) can take several seconds.
  @call_timeout 30_000

  def create(record, server \\ __MODULE__),
    do: GenServer.call(server, {:create, record}, @call_timeout)

  def update(id, record, server \\ __MODULE__) when is_integer(id),
    do: GenServer.call(server, {:update, id, record}, @call_timeout)

  def delete(id, server \\ __MODULE__) when is_integer(id),
    do: GenServer.call(server, {:delete, id}, @call_timeout)

  # --- Server callbacks ---

  @impl GenServer
  def init({file_path, table}) do
    :ets.new(table, [:named_table, :protected, :set, {:read_concurrency, true}])

    case load(file_path) do
      {:ok, records} ->
        Enum.each(records, fn {id, rec} -> :ets.insert(table, {id, rec}) end)
        {:ok, %{file_path: file_path, table: table}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call({:create, record}, _from, %{table: table} = state) do
    reply =
      with {:ok, id} <- extract_id(record),
           [] <- :ets.lookup(table, id) do
        :ets.insert(table, {id, record})

        case persist(state) do
          :ok -> {:ok, record}
          error -> error
        end
      else
        {:error, _} = err -> err
        [_] -> {:error, :already_exists}
      end

    {:reply, reply, state}
  end

  @impl GenServer
  def handle_call({:update, id, record}, _from, %{table: table} = state) do
    record = Map.put(record, "id", id)

    reply =
      case :ets.lookup(table, id) do
        [] ->
          {:error, :not_found}

        [_] ->
          :ets.insert(table, {id, record})

          case persist(state) do
            :ok -> {:ok, record}
            error -> error
          end
      end

    {:reply, reply, state}
  end

  @impl GenServer
  def handle_call({:delete, id}, _from, %{table: table} = state) do
    reply =
      case :ets.lookup(table, id) do
        [] ->
          {:error, :not_found}

        [_] ->
          :ets.delete(table, id)
          persist(state)
      end

    {:reply, reply, state}
  end

  # --- Private helpers ---

  defp extract_id(%{"id" => id}) when is_integer(id) and id >= 0, do: {:ok, id}
  defp extract_id(_), do: {:error, :missing_id}

  defp load(file_path) do
    case File.read(file_path) do
      {:error, :enoent} ->
        {:ok, []}

      {:ok, contents} when byte_size(contents) == 0 ->
        {:ok, []}

      {:ok, contents} ->
        case Jason.decode(contents) do
          {:ok, map} ->
            records = Enum.map(map, fn {k, v} -> {String.to_integer(k), v} end)
            {:ok, records}

          {:error, _} = err ->
            err
        end
    end
  end

  # Atomic write: serialise ETS to a temp file, then rename over the real file.
  defp persist(%{file_path: file_path, table: table}) do
    records =
      table
      |> :ets.tab2list()
      |> Map.new(fn {id, rec} -> {Integer.to_string(id), rec} end)

    case Jason.encode(records, pretty: true) do
      {:ok, json} ->
        tmp = file_path <> ".tmp"

        with :ok <- File.write(tmp, json),
             :ok <- File.rename(tmp, file_path) do
          :ok
        end

      {:error, _} = err ->
        err
    end
  end
end
