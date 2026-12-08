defmodule Minions.Agents.AntigravityHooks do
  @moduledoc """
  Antigravity reads hooks only from files, and a plugin folder needs
  `agy plugin install`, so the inbox's hooks are a `minions-inbox` entry merged
  into `~/.gemini/config/hooks.json`. Installed only when the user connects
  Antigravity in Settings, and removed on disconnect; every other entry in the
  file stays as it was. The hooks run for every Antigravity session, and the
  helper ignores any without a Minions launch ID.
  """
  import Minions.Workflow.Store, only: [fail: 2]
  alias Minions.Agents.Notifications

  @entry "minions-inbox"

  def config_dir,
    do:
      Application.get_env(:minions, :antigravity_config_dir) ||
        Path.join([System.user_home!(), ".gemini", "config"])

  def path, do: Path.join(config_dir(), "hooks.json")

  def installed? do
    match?({:ok, %{@entry => _}}, read())
  end

  @doc "Adds or refreshes Minions' entry. Idempotent."
  def install do
    unless Notifications.enabled?(),
      do: fail("inbox_off", "Turn on the agent inbox before connecting Antigravity.")

    hooks =
      case Notifications.prepare() do
        {:ok, hooks} -> hooks
        {:error, code} -> fail("inbox_unavailable", "The inbox hook can't run (#{code}).")
      end

    safe_dir!()

    current =
      case read() do
        {:ok, map} -> map
        :missing -> %{}
      end

    write!(Map.put(current, @entry, entry(hooks)))
  end

  @doc "Removes only Minions' entry, and the file if nothing else was in it."
  def uninstall do
    safe_dir!()

    case read() do
      :missing ->
        :ok

      {:ok, map} when is_map_key(map, @entry) ->
        rest = Map.delete(map, @entry)
        if map_size(rest) == 0, do: File.rm!(path()), else: write!(rest)
        :ok

      {:ok, _} ->
        :ok
    end
  end

  # Questions come from ask_question; a prompt starts at invocation 0; Stop ends
  # a turn. The helper reads which from its event argument.
  def entry(hooks) do
    command = fn event ->
      %{
        "type" => "command",
        "command" => Notifications.hook_command(hooks, "antigravity", event),
        "timeout" => Notifications.hook_timeout_seconds()
      }
    end

    %{
      "PreToolUse" => [%{"matcher" => "^ask_question$", "hooks" => [command.("question")]}],
      "Stop" => [command.("stop")],
      "PreInvocation" => [command.("prompt_submit")]
    }
  end

  defp read do
    case File.lstat(path()) do
      {:error, :enoent} ->
        :missing

      {:ok, %File.Stat{type: :regular}} ->
        case path() |> File.read!() |> Jason.decode() do
          {:ok, map} when is_map(map) ->
            {:ok, map}

          _ ->
            fail("invalid_hooks_file", "#{path()} isn't a JSON object. Fix or remove it first.")
        end

      _ ->
        fail("unsafe_hooks_file", "#{path()} isn't a regular file, so minions won't change it.")
    end
  end

  defp safe_dir! do
    dir = config_dir()

    case File.lstat(dir) do
      {:ok, %File.Stat{type: :directory}} ->
        :ok

      {:error, :enoent} ->
        File.mkdir_p!(dir)

      _ ->
        fail("unsafe_hooks_file", "#{dir} isn't a directory, so minions won't write there.")
    end
  end

  # A temporary file in the same directory, renamed over the old one, so a reader
  # never sees half a file and a symlink is replaced rather than followed.
  defp write!(map) do
    temp = Path.join(config_dir(), ".hooks.json.minions-#{System.unique_integer([:positive])}")
    # Keep the user's file mode; a new file is private.
    mode =
      case File.stat(path()) do
        {:ok, %File.Stat{mode: mode}} -> Bitwise.band(mode, 0o777)
        _ -> 0o600
      end

    File.write!(temp, Jason.encode_to_iodata!(map, pretty: true), [:exclusive])
    File.chmod!(temp, mode)
    File.rename!(temp, path())
    :ok
  end
end
