defmodule Minions.LocalGit.Discovery do
  import Minions.Workflow.Store
  alias Minions.LocalGit.{Command, Paths}
  alias Minions.Workflow.{Repository, ScanRoot, WorkingDirectory}
  @skip ~w(node_modules deps _build .next .cache .turbo .venv venv vendor dist build coverage)

  def normalize(remote) do
    case Regex.run(
           ~r/^(?:git@github\.com:|https:\/\/github\.com\/|ssh:\/\/git@github\.com\/)([\w.-]+\/[\w.-]+?)(?:\.git)?\/?$/,
           remote
         ) do
      [_, name] -> {:ok, String.downcase(name)}
      _ -> {:error, :unsupported_remote}
    end
  end

  def inspect_directory(path) do
    with {"true", 0} <- Command.git(path, ["rev-parse", "--is-inside-work-tree"]),
         {root, 0} <- Command.git(path, ["rev-parse", "--show-toplevel"]),
         true <- Paths.canonical!(root) == path,
         {remote, 0} <- Command.git(path, ["config", "--get", "remote.origin.url"]),
         {:ok, name} <- normalize(remote) do
      {branch, code} = Command.git(path, ["symbolic-ref", "--quiet", "--short", "HEAD"])

      %{
        name: name,
        remote: "https://github.com/#{name}.git",
        path: path,
        kind: if(File.dir?(Path.join(path, ".git")), do: "clone", else: "worktree"),
        branch: if(code == 0, do: branch, else: nil),
        dirty: Command.git!(path, ["status", "--porcelain", "--untracked-files=all"]) != "",
        local_commits: local_commits(path),
        upstream_gone: code == 0 and upstream_gone?(path, branch)
      }
    else
      _ -> nil
    end
  end

  # Git marks a branch's upstream "[gone]" once a fetch prunes its deleted remote branch.
  defp upstream_gone?(path, branch) do
    case Command.git(path, [
           "for-each-ref",
           "--format=%(upstream:track)",
           "refs/heads/#{branch}"
         ]) do
      {"[gone]", 0} -> true
      _ -> false
    end
  end

  # An unborn HEAD has no commits to count.
  defp local_commits(path) do
    case Command.git(path, ["rev-list", "--count", "HEAD", "--not", "--remotes"]) do
      {count, 0} -> String.to_integer(count)
      _ -> 0
    end
  end

  def suggested_title(path, repository_name, scan_root) do
    basename = Path.basename(path)
    parent = Path.dirname(path)

    if String.downcase(basename) == String.downcase(Path.basename(repository_name)) &&
         path != scan_root && parent != scan_root && parent != "/" do
      Path.basename(parent)
    else
      basename
    end
  end

  def scan do
    roots = all(ScanRoot) |> Enum.filter(& &1.enabled)
    results = Enum.map(roots, &scan_root/1)

    directories =
      all(WorkingDirectory)
      |> Enum.filter(fn dir ->
        is_nil(dir.removed_at) && dir.available &&
          Enum.any?(roots, &Paths.within?(dir.path, &1.path))
      end)

    Minions.Integrations.GitHub.sync_directories(directories)
    %{roots: length(roots), discovered: Enum.sum(Enum.map(results, & &1))}
  end

  def refresh_git_state(force? \\ false) do
    lock = {{__MODULE__, :refresh_git_state}, self()}

    if :global.set_lock(lock, [node()], 0) do
      try do
        roots = all(ScanRoot) |> Enum.filter(& &1.enabled)

        refreshed =
          all(WorkingDirectory)
          |> Enum.filter(fn directory ->
            is_nil(directory.removed_at) &&
              Enum.any?(roots, &Paths.within?(directory.path, &1.path)) &&
              (force? || is_nil(directory.observed_at) ||
                 DateTime.diff(now(), directory.observed_at) >= 10)
          end)
          |> Enum.count(&refresh_directory/1)

        %{refreshed: refreshed}
      after
        :global.del_lock(lock, [node()])
      end
    else
      %{refreshed: 0}
    end
  end

  def refresh_known_directory(id) do
    directory = get(WorkingDirectory, id)

    if refresh_directory(directory),
      do: get(WorkingDirectory, id),
      else: fail("directory_changed", "This directory changed during refresh. Try again.")
  end

  defp refresh_directory(directory) do
    attrs =
      try do
        info = validate!(directory)

        %{
          branch: info.branch,
          dirty: info.dirty,
          local_commits: info.local_commits,
          upstream_gone: info.upstream_gone,
          available: true,
          error: nil,
          observed_at: now()
        }
      rescue
        error in Minions.Workflow.Error ->
          %{available: false, error: Exception.message(error), observed_at: now()}
      end

    # A branch change clears the PR in WorkingDirectory.BranchPullRequest.
    attrs =
      if attrs.available,
        do: attrs,
        else: Map.merge(attrs, Minions.Workflow.WorkingDirectory.BranchPullRequest.cleared())

    {:ok, refreshed?} =
      transaction(fn ->
        current = get(WorkingDirectory, directory.id)

        # A scan or branch preparation may have completed during the Git reads.
        if current.updated_at == directory.updated_at do
          update(current, attrs)
          true
        else
          false
        end
      end)

    refreshed?
  end

  defp scan_root(root) do
    try do
      Paths.canonical!(root.path)
      paths = walk(root.path, 0)
      records = Enum.map(paths, &inspect_directory/1) |> Enum.reject(&is_nil/1)

      {:ok, _} =
        transaction(fn ->
          directories = all(WorkingDirectory)
          existing_by_path = Map.new(directories, &{&1.path, &1})

          repos =
            records
            |> Enum.uniq_by(& &1.name)
            |> Map.new(fn info -> {info.name, sync_repository(info)} end)

          Enum.each(records, fn info ->
            repo = repos[info.name]
            existing = existing_by_path[info.path]

            attrs =
              info
              |> Map.drop([:name, :remote])
              |> Map.merge(%{
                repository_id: repo.id,
                observed_at: now(),
                available: true,
                error: nil,
                title:
                  (existing && existing.title) ||
                    suggested_title(info.path, repo.name, root.path)
              })

            cond do
              is_nil(existing) ->
                create(WorkingDirectory, attrs)

              existing.repository_id != repo.id &&
                  find(Minions.Workflow.Reservation, directory_id: existing.id, released_at: nil) ->
                update(existing, %{
                  available: false,
                  error: "Remote identity changed while reserved. Unreserve and rescan."
                })

              true ->
                update(existing, attrs)
            end
          end)

          seen = MapSet.new(records, & &1.path)

          directories
          |> Enum.filter(&Paths.within?(&1.path, root.path))
          |> Enum.each(fn directory ->
            if not MapSet.member?(seen, directory.path) do
              if directory.kind == "directory" do
                refresh_directory(directory)
              else
                update(directory, %{
                  available: false,
                  error: "Checkout missing, inaccessible, or remote unsupported.",
                  observed_at: now()
                })
              end
            end
          end)

          update(root, %{error: nil, scanned_at: now()})
        end)

      length(records)
    rescue
      e in Minions.Workflow.Error ->
        update(root, %{error: Exception.message(e), scanned_at: now()})
        0
    end
  end

  defp sync_repository(info) do
    case find(Repository, name: info.name) do
      nil ->
        create(Repository, %{name: info.name, remote: info.remote, default_branch: "main"})

      %{remote: remote, default_branch: "main"} = repo when remote == info.remote ->
        repo

      repo ->
        update(repo, %{remote: info.remote, default_branch: "main"})
    end
  end

  defp walk(_path, depth) when depth > 15, do: []

  defp walk(path, depth) do
    if File.exists?(Path.join(path, ".git")) do
      [path]
    else
      walk_children(path, depth)
    end
  end

  defp walk_children(path, depth) do
    case File.ls(path) do
      {:ok, entries} ->
        Enum.flat_map(entries -- @skip, fn entry ->
          child = Path.join(path, entry)

          case File.lstat(child) do
            {:ok, %{type: :directory}} -> walk(child, depth + 1)
            _ -> []
          end
        end)

      {:error, _} ->
        fail("scan_failed", "Cannot read directory #{path}. Check its permissions.")
    end
  end

  def validate!(%{kind: "directory", repository_id: nil} = directory) do
    path = Paths.allowed!(directory.path)
    if !File.dir?(path), do: fail("not_a_directory", "Choose an accessible directory.")

    case File.ls(path) do
      {:ok, _} ->
        %{path: path, branch: nil, dirty: false, local_commits: 0, upstream_gone: false}

      {:error, _} ->
        fail("directory_unreadable", "Cannot read this folder. Check its permissions.")
    end
  end

  def validate!(directory) do
    path = Paths.allowed!(directory.path)

    info =
      inspect_directory(path) ||
        fail("invalid_checkout", "This is no longer a supported GitHub checkout.")

    repo = get(Repository, directory.repository_id)

    if info.name != repo.name,
      do:
        fail(
          "remote_changed",
          "The remote now points to another repository. Rescan before continuing."
        )

    info
  end
end
