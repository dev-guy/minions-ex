defmodule Minions.Agents.Harnesses do
  @moduledoc """
  The harness rows, cached in `:persistent_term`. Rows are few and change only from
  Settings, so the rare global GC on write is cheap. `installed?/1` is never cached.
  Tests that change rows call `invalidate/0`.
  """
  import Minions.Workflow.Store, only: [fail: 2]
  alias Minions.Agents.{Harness, HarnessAdapter}

  @key {__MODULE__, :rows}

  @doc "Every harness, by position then label."
  def all do
    case :persistent_term.get(@key, nil) do
      nil ->
        rows = Ash.read!(Harness, action: :list, authorize?: false)
        :persistent_term.put(@key, rows)
        rows

      rows ->
        rows
    end
  end

  def invalidate, do: :persistent_term.erase(@key)

  def enabled, do: Enum.filter(all(), & &1.enabled)

  def get(key), do: Enum.find(all(), &(&1.key == key))

  def get!(key) when is_binary(key),
    do: get(key) || fail("unknown_harness", "There is no #{key} harness.")

  def get!(_), do: fail("unknown_harness", "Choose a harness.")

  @doc "An enabled harness by key; a disabled or unknown one fails `unknown_harness`."
  def enabled!(key) do
    harness = get!(key)

    unless harness.enabled,
      do: fail("unknown_harness", "#{harness.label} is turned off in Settings.")

    harness
  end

  @doc "What people see for a harness key: its label, or the key when no row matches."
  def label(key) do
    case get(key) do
      nil -> key
      harness -> harness.label
    end
  end

  def adapter!(key), do: HarnessAdapter.module!(get!(key).adapter)

  def capabilities(key), do: adapter!(key).capabilities()

  @doc "Whether any harness's CLI leaves this variable for a new agent to reuse."
  def scrubbed_env?(name), do: Enum.any?(HarnessAdapter.modules(), & &1.scrubbed_env?(name))

  @doc "The command for a harness. Tests override it through `:agent_executables`."
  def executable(%{key: key, executable: executable}),
    do: Map.get(Application.get_env(:minions, :agent_executables, %{}), key) || executable

  def installed?(harness) do
    case executable(harness) do
      "/" <> _ = path ->
        case File.stat(path) do
          {:ok, %File.Stat{type: :regular, mode: mode}} -> Bitwise.band(mode, 0o111) != 0
          _ -> false
        end

      name ->
        not is_nil(System.find_executable(name))
    end
  end

  @doc "Enabled harnesses other than `id`, so the last one can't be turned off."
  def enabled_count(id) do
    require Ash.Query

    Harness
    |> Ash.Query.filter(enabled == true and id != ^id)
    |> Ash.count!(authorize?: false)
  end
end
