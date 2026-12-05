defmodule Minions.Agents.SkillCache do
  @moduledoc """
  Briefly remembers GitHub reads behind skill forms, so the debounced preview and
  the start that follows reuse one answer instead of calling GitHub each time.
  Only successes are kept; a failure is retried on the next read.
  """
  use GenServer

  @table __MODULE__

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end

  @doc "The cached value for `key`, or `read.()` when it is missing or stale."
  def fetch(key, read) do
    ttl = Application.get_env(:minions, :skill_cache_ttl_ms, 60_000)
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@table, key) do
      [{^key, value, at}] when now - at < ttl ->
        {:ok, value}

      _ ->
        with {:ok, value} <- read.() do
          if ttl > 0, do: :ets.insert(@table, {key, value, now})
          {:ok, value}
        end
    end
  end
end
