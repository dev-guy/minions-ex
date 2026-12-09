defmodule Minions.Agents.HarnessUsage do
  @moduledoc """
  Reads how much of each harness's plan is left: its credits or limits in the current
  cycle and when they reset. Every CLI reports this differently, so nothing is
  parsed: the harness starts in a short-lived tmux session, its usage command (such
  as `/usage`) is typed once the screen settles, and what that adds to the screen is
  kept as text on the harness.
  """
  require Logger
  alias Minions.Agents.{Harness, HarnessAdapter, Harnesses, Runtime}

  @poll_ms 500
  # Polls without a change before a screen counts as settled.
  @settled_polls 4

  @doc "Checks every enabled, installed harness, one at a time."
  def refresh_all do
    for harness <- Harnesses.enabled(), Harnesses.installed?(harness) do
      case check(harness) do
        {:ok, _} ->
          :ok

        {:error, error} ->
          Logger.warning("Usage check for #{harness.key} failed: #{inspect(error)}")
      end
    end

    {:ok, :checked}
  end

  @doc "Reads a harness's usage and saves the result, or why it couldn't be read."
  def check(harness) do
    harness
    |> Ash.Changeset.for_update(:check_usage, %{})
    |> Ash.update(authorize?: false)
  end

  @doc "The usage screen's text, or `{:error, reason}`."
  def read(%Harness{} = harness) do
    if Harnesses.installed?(harness) do
      name = "minions-usage-#{harness.key}-#{System.unique_integer([:positive])}"
      argv = [Runtime.executable!(Harnesses.executable(harness))]

      try do
        Runtime.start_probe(name, File.cwd!(), argv)
        probe(name, harness)
      rescue
        error -> {:error, Exception.message(error)}
      after
        Runtime.kill_session(["-L", Runtime.socket()], name)
      end
    else
      {:error, "#{harness.executable} isn't installed."}
    end
  end

  defp probe(name, harness) do
    ready? =
      case HarnessAdapter.module!(harness.adapter).prompt_delivery() do
        {:typed, ready?} -> ready?
        :argv -> fn _ -> true end
      end

    with {:ok, before} <- settle(name, ready?, nil, timeout(:start)) do
      Runtime.type_text(name, harness.usage_command)
      # Lets the CLI's command menu catch up before Enter picks the command.
      Process.sleep(@poll_ms)
      Runtime.press_key(name, "Enter")

      with {:ok, after_command} <- settle(name, fn _ -> true end, before, timeout(:usage)) do
        Runtime.press_key(name, "Escape")

        case extract(before, after_command) do
          "" -> {:error, "#{harness.usage_command} showed nothing new."}
          text -> {:ok, text}
        end
      end
    end
  end

  # Waits until the screen is ready, differs from `previous` and stops changing.
  defp settle(name, ready?, previous, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    settle(name, ready?, previous, deadline, nil, 0)
  end

  defp settle(name, ready?, previous, deadline, last, same) do
    Process.sleep(@poll_ms)

    screen =
      case Runtime.screen(name) do
        {:ok, screen} -> screen
        {:error, _} -> ""
      end

    same = if screen == last, do: same + 1, else: 0

    cond do
      String.trim(screen) != "" and screen != previous and same >= @settled_polls and
          ready?.(screen) ->
        {:ok, screen}

      System.monotonic_time(:millisecond) > deadline ->
        {:error, timed_out(screen, previous)}

      true ->
        settle(name, ready?, previous, deadline, screen, same)
    end
  end

  defp timed_out(screen, nil),
    do: "The harness didn't finish starting." <> last_screen(screen)

  defp timed_out(screen, _previous),
    do: "The usage command didn't finish." <> last_screen(screen)

  defp last_screen(screen) do
    case extract("", screen) do
      "" -> ""
      text -> " Its screen showed:\n" <> text
    end
  end

  @doc """
  The lines of `after_command`'s screen that weren't on `before`, such as the
  harness's banner and prompt, with blank runs collapsed and trailing spaces dropped.
  """
  def extract(before, after_command) do
    seen = before |> lines() |> Enum.reject(&(&1 == "")) |> MapSet.new()

    after_command
    |> lines()
    |> Enum.reject(&MapSet.member?(seen, &1))
    |> Enum.chunk_by(&(&1 == ""))
    |> Enum.flat_map(fn
      ["" | _] -> [""]
      text -> text
    end)
    |> Enum.join("\n")
    |> String.trim()
  end

  defp lines(screen),
    do: screen |> String.split("\n") |> Enum.map(&String.trim_trailing/1)

  defp timeout(step),
    do:
      Application.get_env(:minions, :harness_usage_timeouts, %{start: 30_000, usage: 30_000})[
        step
      ]
end
