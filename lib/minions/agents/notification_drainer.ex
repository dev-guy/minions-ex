defmodule Minions.Agents.NotificationDrainer do
  @moduledoc """
  Drains the agent notification spool at startup and every half second, and
  reports the inbox's ingestion health. Runs only while notifications are on.
  """
  use GenServer
  require Logger
  alias Minions.Agents.Notifications

  @interval_ms 500
  # A staged event older than this means ingestion is behind.
  @stale_seconds 10
  # Without a completed check for this long, the drainer has stopped.
  @stalled_ms 5_000

  def start_link(_opts) do
    if Notifications.enabled?(),
      do: GenServer.start_link(__MODULE__, nil, name: __MODULE__),
      else: :ignore
  end

  @doc "Ingestion health for the inbox indicator."
  def health do
    if Notifications.enabled?() do
      try do
        GenServer.call(__MODULE__, :health, 1_000)
      catch
        :exit, _ -> degraded("Ingestion is not running.")
      end
    else
      %{enabled: false, degraded: false, backlog: 0, quarantined: 0, message: nil}
    end
  end

  @impl true
  def init(nil) do
    {:ok, %{prepared: nil, result: nil, checked_at: nil}, {:continue, :drain}}
  end

  @impl true
  def handle_continue(:drain, state), do: {:noreply, tick(state)}

  @impl true
  def handle_info(:drain, state), do: {:noreply, tick(state)}

  @impl true
  def handle_call(:health, _from, state) do
    # A stalled drainer restarts its own checks, so it recovers while the inbox is open.
    if stalled?(state), do: send(self(), :drain)
    {:reply, report(state), state}
  end

  # The next check is scheduled whatever this one does, so one failure can't
  # stop ingestion.
  defp tick(state) do
    # Recreates the spool if someone removed it, and notices if it became unsafe.
    prepared = Notifications.prepare()
    result = if match?({:ok, _}, prepared), do: Notifications.drain(), else: prepared
    %{state | prepared: prepared, result: result, checked_at: now()}
  rescue
    error ->
      Logger.warning("Agent notification check failed: #{Exception.message(error)}")
      %{state | prepared: {:error, "check_failed"}, result: nil, checked_at: now()}
  after
    Process.send_after(self(), :drain, @interval_ms)
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp stalled?(%{checked_at: at}) when is_integer(at), do: now() - at > @stalled_ms
  defp stalled?(_), do: false

  defp report(%{checked_at: at} = state) when is_integer(at) do
    if stalled?(state),
      do: degraded("Ingestion had stopped; restarting it."),
      else: report_check(state)
  end

  defp report(_), do: degraded("Starting.")

  defp report_check(%{prepared: {:error, code}}), do: degraded(problem(code))

  defp report_check(%{result: {:error, _}}),
    do: degraded("The notification spool can't be read.")

  defp report_check(%{result: %{} = result}) do
    stale =
      result.oldest_backlog && System.os_time(:second) - result.oldest_backlog > @stale_seconds

    diagnostic = Notifications.recent_diagnostic()

    message =
      cond do
        result.retry > 0 -> "Some notifications are waiting to be saved; retrying."
        stale -> "Notifications are arriving faster than they are saved."
        diagnostic -> problem(diagnostic.code)
        true -> nil
      end

    %{
      enabled: true,
      degraded: not is_nil(message),
      backlog: result.backlog,
      quarantined: Notifications.quarantined_count(),
      message: message
    }
  end

  defp report_check(_), do: degraded("Starting.")

  defp degraded(message),
    do: %{enabled: true, degraded: true, backlog: 0, quarantined: 0, message: message}

  defp problem("node_missing"), do: "Install Node.js so agent hooks can run."

  defp problem("prepare_failed"),
    do: "Minions couldn't set up its notification directory. See the server log."

  defp problem("check_failed"),
    do: "The last notification check failed. See the server log."

  defp problem("unsafe_directory"), do: "The notification directory is not private to you."
  defp problem("spool_full"), do: "The notification spool is full; new events were not saved."
  defp problem("spool_unsafe"), do: "The notification spool is not private; hooks skipped it."
  defp problem("spool_unavailable"), do: "A hook could not reach the notification spool."
  defp problem("write_failed"), do: "A hook could not save a notification."
  defp problem("missing_launch"), do: "A hook ran without a Minions launch ID."
  defp problem("oversize_input"), do: "A hook payload was too large to read."
  defp problem("invalid_payload"), do: "A hook received a payload it couldn't read."
  defp problem("bad_hook_arguments"), do: "A hook ran with unexpected arguments."
  defp problem(_), do: "Agent notifications are degraded."
end
