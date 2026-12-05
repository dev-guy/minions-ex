defmodule Minions.Workflow.WorkingDirectory.BranchPullRequest do
  @moduledoc """
  Keeps a directory's PR in step with its branch.

  A PR belongs to the branch it was found for, so a branch change clears it
  (along with any PR the user chose) and queues a lookup for the new branch,
  which may have no PR at all. Discovering a new directory looks up its PR
  separately.
  """
  use Ash.Resource.Change

  @pull_request_fields %{
    pr_url: nil,
    pr_number: nil,
    pr_title: nil,
    pr_body: nil,
    pr_state: nil,
    pr_draft: nil,
    pr_error: nil,
    pr_choice: nil,
    pr_review_decision: nil,
    pr_approvals: [],
    pr_approval_synced_at: nil
  }

  @doc "The PR attributes of a directory with no PR."
  def cleared, do: @pull_request_fields

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.get_attribute(changeset, :branch) != changeset.data.branch do
      set? = &Ash.Changeset.changing_attribute?(changeset, &1)

      changeset
      |> Ash.Changeset.force_change_attributes(unset(@pull_request_fields, set?))
      |> look_up_after(set?)
    else
      changeset
    end
  end

  # An atomic update carries a new branch as a plain value in its atomics.
  @impl true
  def atomic(changeset, _opts, _context) do
    case Keyword.fetch(changeset.atomics, :branch) do
      :error ->
        {:ok, changeset}

      {:ok, branch} when is_binary(branch) or is_nil(branch) ->
        if branch == changeset.data.branch do
          {:ok, changeset}
        else
          set? = &Keyword.has_key?(changeset.atomics, &1)
          fields = unset(@pull_request_fields, set?)

          {:ok,
           changeset |> Ash.Changeset.atomic_update(Map.to_list(fields)) |> look_up_after(set?)}
        end

      {:ok, _expression} ->
        {:not_atomic, "a directory's PR is cleared only when its branch is set to a value"}
    end
  end

  # The same update may set the new branch's PR itself.
  defp unset(fields, set?), do: Map.reject(fields, fn {field, _} -> set?.(field) end)

  # An update that sets the new branch's PR itself needs no lookup.
  defp look_up_after(changeset, set?) do
    if set?.(:pr_url), do: changeset, else: queue_lookup(changeset)
  end

  defp queue_lookup(changeset) do
    Ash.Changeset.after_action(changeset, fn _changeset, directory ->
      {:ok, _job} =
        %{directory_id: directory.id}
        |> Minions.Integrations.DirectoryPullRequestWorker.new()
        |> Oban.insert()

      {:ok, directory}
    end)
  end
end
