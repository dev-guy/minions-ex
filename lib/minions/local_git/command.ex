defmodule Minions.LocalGit.Command do
  alias Minions.Workflow.Store

  def run(executable, args, opts \\ []) do
    executable =
      System.find_executable(executable) ||
        Store.fail("missing_tool", "Install #{executable} and restart the application.")

    # A port drops variables whose value is empty, so set those through env(1).
    {empty, env} = Enum.split_with(Keyword.get(opts, :env, []), fn {_, value} -> value == "" end)

    {executable, args} =
      if empty == [],
        do: {executable, args},
        else:
          {System.find_executable("env"),
           Enum.map(empty, fn {name, _} -> name <> "=" end) ++ [executable | args]}

    opts = Keyword.put(opts, :env, env)

    task =
      Task.async(fn ->
        stderr_opts =
          if Keyword.get(opts, :stderr_to_stdout, true), do: [:stderr_to_stdout], else: []

        port =
          Port.open(
            {:spawn_executable, executable},
            stderr_opts ++
              [
                :binary,
                # These commands receive arguments only. Closing stdin prevents tools
                # such as Codex from waiting for piped prompt input indefinitely.
                :in,
                :exit_status,
                args: args,
                cd: Keyword.get(opts, :cd, File.cwd!()),
                env:
                  [{~c"GIT_TERMINAL_PROMPT", ~c"0"}, {~c"GH_PROMPT_DISABLED", ~c"1"}] ++
                    for(
                      {name, value} <- Keyword.get(opts, :env, []),
                      do: {String.to_charlist(name), String.to_charlist(value)}
                    )
              ]
          )

        collect(port, "", Keyword.get(opts, :output_path))
      end)

    case Task.yield(task, Keyword.get(opts, :timeout, 30_000)) ||
           Task.shutdown(task, :brutal_kill) do
      {:ok, result} ->
        result

      _ ->
        Store.fail(
          "command_timeout",
          "#{Path.basename(executable)} timed out. Check authentication and network access."
        )
    end
  end

  defp collect(port, output, output_path) do
    receive do
      {^port, {:data, data}} when byte_size(output) + byte_size(data) <= 8_000_000 ->
        if output_path, do: File.write!(output_path, data, [:append])
        collect(port, output <> data, output_path)

      {^port, {:data, _}} ->
        Port.close(port)
        Store.fail("output_limit", "Command output exceeded the safety limit.")

      {^port, {:exit_status, status}} ->
        {String.trim(output), status}
    end
  end

  def git(path, args, opts \\ []),
    do: run("git", ["-c", "core.fsmonitor=false", "-C", path | args], opts)

  def git!(path, args, opts \\ []) do
    case git(path, args, opts) do
      {output, 0} ->
        output

      {_output, _} ->
        Store.fail(
          "git_failed",
          "Git #{hd(args)} failed. Check repository state and remote authentication in your terminal."
        )
    end
  end
end
