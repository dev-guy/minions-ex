defmodule Minions.LocalGit.Prepare do
  import Minions.Workflow.Store
  alias Minions.Workflow.{Actions, WorkItem, WorkingDirectory, Ticket}
  alias Minions.LocalGit.{Command, Discovery}

  def run(id), do: locked(id, fn -> prepare(id) end)

  def reconcile(id),
    do:
      locked(id, fn ->
        {:ok, result} =
          transaction(fn ->
            item = get(WorkItem, id)

            if item.preparation != "running",
              do: fail("not_interrupted", "Only interrupted preparations need reconciliation.")

            reservation =
              Actions.active_reservation(id) ||
                fail("not_reserved", "The reservation no longer exists.")

            directory = get(WorkingDirectory, reservation.directory_id)
            info = Discovery.validate!(directory)
            ticket = get(Ticket, item.ticket_id)
            succeeded = info.branch == ticket.identifier

            update(item, %{
              preparation: if(succeeded, do: "succeeded", else: "failed"),
              branch: if(succeeded, do: ticket.identifier, else: item.branch),
              preparation_error:
                if(succeeded,
                  do: nil,
                  else: "Interrupted attempt reconciled. Inspect Git state before retrying."
                )
            })

            Actions.event(item, "branch_preparation_reconciled", %{
              evidence: %{observed_branch: info.branch, succeeded: succeeded}
            })

            %{succeeded: succeeded}
          end)

        result
      end)

  defp locked(id, fun) do
    lock = {{__MODULE__, id}, self()}

    if not :global.set_lock(lock, [node()], 0),
      do: fail("preparation_running", "Preparation is still running. Wait for it to finish.")

    try do
      fun.()
    after
      :global.del_lock(lock, [node()])
    end
  end

  defp prepare(id) do
    # A durable running marker survives process failure. An interrupted attempt is
    # never retried automatically: its branch must first be inspected by the user.
    {:ok, {item, directory, branch}} =
      transaction(fn ->
        item = get(WorkItem, id)

        if item.preparation in ["running", "succeeded"],
          do:
            fail(
              "already_prepared",
              "Preparation already ran or was interrupted. Inspect the recorded branch and directory before further Git changes."
            )

        reservation =
          Actions.active_reservation(id) || fail("not_reserved", "Reserve a directory first.")

        if Minions.Agents.DirectorySessions.open_agent?(reservation.directory_id),
          do: fail("agent_active", "Stop the agent sessions before preparing another branch.")

        directory = get(WorkingDirectory, reservation.directory_id)
        ticket = get(Ticket, item.ticket_id)

        if not Regex.match?(~r/^[A-Z][A-Z0-9]*-\d+$/, ticket.identifier),
          do: fail("invalid_branch", "Ticket identifier must be an uppercase TEAM-number.")

        safe!(directory, ticket.identifier)
        update(item, %{preparation: "running", preparation_error: nil})

        Actions.event(item, "branch_preparation_started", %{
          evidence: %{path: directory.path, branch: ticket.identifier}
        })

        {item, directory, ticket.identifier}
      end)

    result =
      try do
        Command.git!(
          directory.path,
          ["fetch", "--no-tags", "origin", "+refs/heads/main:refs/remotes/origin/main"],
          env: Minions.Integrations.GitHubIdentity.env(item)
        )

        safe!(directory, branch)
        update_main!(directory.path)

        Command.git!(directory.path, [
          "switch",
          "--no-guess",
          "--create",
          branch,
          "refs/remotes/origin/main"
        ])

        {:ok, nil}
      rescue
        e in Minions.Workflow.Error -> {:error, Exception.message(e)}
      end

    {:ok, _} =
      transaction(fn ->
        current = get(WorkItem, id)

        case result do
          {:ok, _} ->
            update(current, %{branch: branch, preparation: "succeeded", preparation_error: nil})
            update(directory, %{branch: branch, dirty: false, observed_at: now()})

            Actions.event(item, "branch_prepared", %{
              evidence: %{branch: branch, path: directory.path}
            })

          {:error, message} ->
            update(current, %{preparation: "failed", preparation_error: message})
            Actions.event(item, "branch_preparation_failed", %{rationale: message})
        end
      end)

    case result do
      {:ok, _} -> %{branch: branch}
      {:error, message} -> fail("preparation_failed", message <> " Reservation retained.")
    end
  end

  defp update_main!(path) do
    case Command.git(path, ["show-ref", "--verify", "--quiet", "refs/heads/main"]) do
      {_, 0} -> fast_forward_main!(path)
      {_, 1} -> Command.git!(path, ["switch", "--create", "main", "--track", "origin/main"])
      _ -> fail("branch_check_failed", "Unable to check local main.")
    end
  end

  defp fast_forward_main!(path) do
    case Command.git(path, ["merge-base", "--is-ancestor", "main", "origin/main"]) do
      {_, 0} ->
        :ok

      {_, 1} ->
        fail(
          "local_main_diverged",
          "Local main has commits absent from origin/main. Reconcile it before preparing a branch."
        )

      _ ->
        fail("branch_check_failed", "Unable to compare local main with origin/main.")
    end

    if Command.git!(path, ["rev-parse", "refs/heads/main"]) !=
         Command.git!(path, ["rev-parse", "refs/remotes/origin/main"]) do
      checkout_main!(path)
      Command.git!(path, ["merge", "--ff-only", "refs/remotes/origin/main"])
    end
  end

  defp checkout_main!(path) do
    case Command.git(path, ["switch", "--no-guess", "main"]) do
      {_, 0} ->
        :ok

      _ ->
        fail(
          "main_unavailable",
          "Cannot check out local main to update it. If main is open in another worktree, update it there before preparing this branch."
        )
    end
  end

  defp safe!(directory, branch) do
    info = Discovery.validate!(directory)

    if info.dirty,
      do:
        fail(
          "dirty_checkout",
          "Commit or stash tracked and untracked changes before preparing a branch."
        )

    Enum.each(
      ~w(MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply BISECT_LOG sequencer),
      fn marker ->
        marker_path =
          Command.git!(directory.path, ["rev-parse", "--git-path", marker])
          |> Path.expand(directory.path)

        if File.exists?(marker_path),
          do: fail("git_operation_active", "Finish or abort the current Git operation first.")
      end
    )

    case Command.git(directory.path, ["show-ref", "--verify", "--quiet", "refs/heads/#{branch}"]) do
      {_, 0} ->
        fail(
          "branch_exists",
          "Branch #{branch} already exists. The application will not overwrite or switch to it automatically."
        )

      {_, 1} ->
        :ok

      _ ->
        fail("branch_check_failed", "Unable to check for existing branches.")
    end
  end
end
