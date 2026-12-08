defmodule Minions.LocalGit.Command do
  alias Minions.Workflow.Store

  def run(executable, args, opts \\ []) do
    opts = Keyword.put_new(opts, :label, Path.basename(executable))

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

    # stderr: :on_failure keeps stderr out of a successful command's output, where
    # a warning would corrupt JSON, and appends it when the command fails.
    stderr_file =
      if Keyword.get(opts, :stderr) == :on_failure,
        do: Path.join(System.tmp_dir!(), "minions-stderr-#{System.unique_integer([:positive])}")

    {executable, args} =
      if stderr_file,
        do:
          {System.find_executable("sh"),
           ["-c", ~s(exec "$0" "$@" 2>"$MINIONS_STDERR_FILE"), executable | args]},
        else: {executable, args}

    opts =
      if stderr_file,
        do: Keyword.update!(opts, :env, &[{"MINIONS_STDERR_FILE", stderr_file} | &1]),
        else: opts

    try do
      run_port(executable, args, opts) |> with_stderr(stderr_file)
    after
      if stderr_file, do: File.rm(stderr_file)
    end
  end

  defp with_stderr(result, nil), do: result
  defp with_stderr({_output, 0} = result, _file), do: result

  defp with_stderr({output, status}, file) do
    case File.read(file) do
      {:ok, stderr} when stderr != "" -> {String.trim(output <> "\n" <> stderr), status}
      _ -> {output, status}
    end
  end

  defp run_port(executable, args, opts) do
    task =
      Task.async(fn ->
        stderr_opts =
          if Keyword.get(opts, :stderr, :stdout) == :stdout and
               Keyword.get(opts, :stderr_to_stdout, true),
             do: [:stderr_to_stdout],
             else: []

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
          "#{Keyword.fetch!(opts, :label)} timed out. Check authentication and network access."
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
