defmodule Minions.Activity do
  @moduledoc """
  Remembers when a signed-in user last reached the server, so background syncs can
  pause while nobody is using the app. Open dashboards poll, which keeps this fresh.
  """
  use GenServer

  @table __MODULE__
  @window_seconds 5 * 60

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def touch(now \\ System.system_time(:second)) do
    :ets.insert(@table, {:last_seen, now})
    :ok
  rescue
    ArgumentError -> :ok
  end

  def recent?(now \\ System.system_time(:second)) do
    case :ets.lookup(@table, :last_seen) do
      [{:last_seen, at}] -> now - at <= @window_seconds
      [] -> false
    end
  rescue
    ArgumentError -> false
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    {:ok, nil}
  end
end
