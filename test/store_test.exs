defmodule FileCrudApi.StoreTest do
  use ExUnit.Case, async: true

  alias FileCrudApi.Store

  # Each test gets an isolated Store instance: unique process name (= ETS table name)
  # and a temp file, so tests never interfere with each other.
  setup do
    name = :"store_#{System.unique_integer([:positive])}"
    file_path = Path.join(System.tmp_dir!(), "#{name}.json")
    on_exit(fn -> File.rm(file_path) end)

    store = start_supervised!({Store, name: name, file_path: file_path})
    {:ok, store: store, name: name, file_path: file_path}
  end

  # --- CRUD lifecycle ---

  test "create returns the record", %{name: name} do
    rec = %{"id" => 1, "value" => "x"}
    assert {:ok, ^rec} = Store.create(rec, name)
  end

  test "read returns a created record", %{name: name} do
    rec = %{"id" => 42, "name" => "Alice", "likes" => ["apples", "bananas"]}
    {:ok, _} = Store.create(rec, name)
    assert {:ok, ^rec} = Store.read(42, name)
  end

  test "update replaces the record and stamps the id from the argument", %{name: name} do
    {:ok, _} = Store.create(%{"id" => 7, "name" => "Bob"}, name)
    {:ok, updated} = Store.update(7, %{"name" => "Bob Updated", "age" => 30}, name)

    assert updated["id"] == 7
    assert updated["name"] == "Bob Updated"
    assert updated["age"] == 30
    refute Map.has_key?(updated, "old_field")

    assert {:ok, ^updated} = Store.read(7, name)
  end

  test "delete removes the record", %{name: name} do
    {:ok, _} = Store.create(%{"id" => 5, "val" => "y"}, name)
    assert :ok = Store.delete(5, name)
    assert {:error, :not_found} = Store.read(5, name)
  end

  # --- Validation errors ---

  test "create with missing id returns :missing_id", %{name: name} do
    assert {:error, :missing_id} = Store.create(%{"name" => "no id"}, name)
  end

  test "create with float id returns :missing_id", %{name: name} do
    assert {:error, :missing_id} = Store.create(%{"id" => 1.5, "name" => "bad"}, name)
  end

  test "create with negative id returns :missing_id", %{name: name} do
    assert {:error, :missing_id} = Store.create(%{"id" => -1}, name)
  end

  test "create with duplicate id returns :already_exists", %{name: name} do
    {:ok, _} = Store.create(%{"id" => 99}, name)
    assert {:error, :already_exists} = Store.create(%{"id" => 99}, name)
  end

  # --- Not-found errors ---

  test "read non-existent id returns :not_found", %{name: name} do
    assert {:error, :not_found} = Store.read(0, name)
  end

  test "update non-existent id returns :not_found", %{name: name} do
    assert {:error, :not_found} = Store.update(999, %{"name" => "ghost"}, name)
  end

  test "delete non-existent id returns :not_found", %{name: name} do
    assert {:error, :not_found} = Store.delete(404, name)
  end

  # --- Persistence ---

  test "data survives a store restart", %{name: name, file_path: file_path} do
    {:ok, _} = Store.create(%{"id" => 1, "greeting" => "hello"}, name)
    {:ok, _} = Store.create(%{"id" => 2, "greeting" => "world"}, name)

    stop_supervised!(name)

    new_name = :"#{name}_restarted"
    start_supervised!({Store, name: new_name, file_path: file_path})

    assert {:ok, %{"id" => 1, "greeting" => "hello"}} = Store.read(1, new_name)
    assert {:ok, %{"id" => 2, "greeting" => "world"}} = Store.read(2, new_name)
  end

  test "file is written atomically on every mutating operation", %{
    name: name,
    file_path: file_path
  } do
    {:ok, _} = Store.create(%{"id" => 1}, name)
    assert File.exists?(file_path)

    {:ok, _} = Store.update(1, %{"id" => 1, "extra" => true}, name)
    {:ok, contents} = Jason.decode(File.read!(file_path))
    assert get_in(contents, ["1", "extra"]) == true

    :ok = Store.delete(1, name)
    {:ok, contents} = Jason.decode(File.read!(file_path))
    assert contents == %{}
  end

  # --- Concurrency ---

  test "1000 concurrent creates all succeed with distinct ids", %{
    name: name,
    file_path: file_path
  } do
    n = 1_000

    # Fire n concurrent create calls from separate tasks (like Go's goroutines).
    tasks =
      for i <- 0..(n - 1) do
        Task.async(fn -> Store.create(%{"id" => i, "value" => "x"}, name) end)
      end

    results = Task.await_many(tasks, 60_000)

    assert Enum.all?(results, fn
             {:ok, _} -> true
             _ -> false
           end),
           "expected all creates to succeed"

    # Verify every record is present.
    for i <- 0..(n - 1) do
      assert {:ok, _} = Store.read(i, name), "expected record #{i} to exist"
    end

    # Sanity: the persisted file must be valid JSON with all n records.
    {:ok, contents} = Jason.decode(File.read!(file_path))
    assert map_size(contents) == n
  end

  test "concurrent reads return consistent data during writes", %{name: name} do
    # Seed some records.
    for i <- 1..10 do
      {:ok, _} = Store.create(%{"id" => i, "v" => i}, name)
    end

    # Read and write concurrently.
    readers = for i <- 1..10, do: Task.async(fn -> Store.read(i, name) end)

    writers =
      for i <- 11..20, do: Task.async(fn -> Store.create(%{"id" => i, "v" => i}, name) end)

    read_results = Task.await_many(readers, 5_000)
    write_results = Task.await_many(writers, 5_000)

    assert Enum.all?(read_results, &match?({:ok, _}, &1))
    assert Enum.all?(write_results, &match?({:ok, _}, &1))
  end
end
