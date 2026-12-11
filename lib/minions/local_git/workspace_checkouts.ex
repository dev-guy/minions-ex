defmodule Minions.LocalGit.WorkspaceCheckouts do
  @moduledoc "Browses and prepares ticket checkouts beneath enabled scan roots."
  import Minions.Workflow.Store
  alias Minions.LocalGit.{Command, Discovery, Paths}
  alias Minions.Workflow.{Repository, Reservation, Checkout}

  def browse_scan_roots(path) do
    path = Paths.canonical!(path || System.user_home!())
    if not File.dir?(path), do: fail("not_a_directory", "Choose an accessible directory.")

    children =
      path
      |> entries!()
      |> Enum.filter(&File.dir?(Path.join(path, &1)))
      |> Enum.sort_by(&String.downcase/1)
      |> Enum.map(&%{path: Path.join(path, &1), name: &1})

    %{path: path, parent: Path.dirname(path), children: children}
  end

  def browse(path) do
    path = directory!(path)
    entries = entries!(path)
    info = Discovery.inspect_checkout(path)

    children =
      entries
      |> Enum.filter(fn name ->
        match?({:ok, %{type: :directory}}, File.lstat(Path.join(path, name)))
      end)
      |> Enum.sort_by(&String.downcase/1)
      |> Enum.map(&%{id: Path.join(path, &1), name: &1})

    %{
      path: path,
      children: children,
      kind:
        cond do
          info -> "checkout"
          entries == [] -> "empty"
          true -> "nonempty"
        end,
      repository: info && info.name
    }
  end

  def create_directory(parent, name) do
    parent = directory!(parent)

    if name in ["", ".", ".."] || String.contains?(name, ["/", "\\", <<0>>]),
      do: fail("invalid_directory_name", "Enter a single folder name without slashes.")

    path = Path.join(parent, name)

    case File.mkdir(path) do
      :ok ->
        %{path: path}

      {:error, :eexist} ->
        fail("directory_exists", "A file or folder with this name already exists.")

      {:error, _} ->
        fail("directory_creation_failed", "Could not create this folder. Check permissions.")
    end
  end

  def prepare(path, repository_id) do
    path = directory!(path)

    :global.trans({{__MODULE__, path}, self()}, fn ->
      case Discovery.inspect_checkout(path) do
        nil -> clone!(path, repository_id)
        info -> register!(info)
      end
    end)
  end

  # Clones the repository into a new folder named `name` beneath `parent`.
  def clone_into(parent, name, repository_id) do
    parent = directory!(parent)

    if Command.git(parent, ["rev-parse", "--is-inside-work-tree"]) == {"true", 0},
      do: fail("inside_checkout", "Choose a folder that isn't inside a Git checkout.")

    if is_nil(repository_id), do: fail("repository_required", "Choose a repository to clone.")

    %{path: path} = create_directory(parent, name)

    try do
      :global.trans({{__MODULE__, path}, self()}, fn -> clone!(path, repository_id) end)
    rescue
      error ->
        # Only removes the folder if the failed clone left it empty.
        File.rmdir(path)
        reraise error, __STACKTRACE__
    end
  end

  def add(path) do
    path = directory!(path)
    entries!(path)

    :global.trans({{__MODULE__, path}, self()}, fn ->
      case Discovery.inspect_checkout(path) do
        nil -> register_checkout!(path)
        info -> register!(info)
      end
    end)
  end

  defp register_checkout!(path) do
    {:ok, checkout} =
      transaction(fn ->
        existing = find(Checkout, path: path)

        if existing && existing.removed_at,
          do: fail("checkout_removed", "Restore this checkout before adding it again.")

        if existing && existing.repository_id,
          do:
            fail(
              "invalid_checkout",
              "This registered checkout is no longer a supported GitHub checkout."
            )

        upsert(Checkout, [path: path], %{
          path: path,
          kind: "directory",
          title: (existing && existing.title) || Path.basename(path),
          available: true,
          error: nil,
          observed_at: now()
        })
      end)

    checkout
  end

  defp clone!(path, repository_id) do
    # File.ls includes dotfiles, directories and every symlink, including broken links.
    if entries!(path) != [],
      do:
        fail(
          "directory_not_empty",
          "This folder is not empty and is not a supported GitHub checkout. Choose another folder."
        )

    if is_nil(repository_id),
      do: fail("repository_required", "Choose a repository to clone into this empty folder.")

    repository = get(Repository, repository_id)

    if Discovery.normalize(repository.remote) != {:ok, repository.name},
      do: fail("unsupported_remote", "Choose a supported GitHub repository.")

    # Recheck immediately before cloning. Git also refuses a nonempty destination.
    directory!(path)

    if entries!(path) != [],
      do: fail("directory_not_empty", "The folder changed. Choose an empty folder.")

    case Command.run("git", ["clone", "--", repository.remote, path],
           timeout: 180_000,
           env: Minions.Integrations.GitHubIdentity.env(repository)
         ) do
      {_, 0} ->
        info =
          Discovery.inspect_checkout(path) ||
            fail("invalid_checkout", "The cloned repository could not be verified.")

        register!(info)

      _ ->
        fail(
          "clone_failed",
          "Cloning failed. Check GitHub authentication and the folder contents before retrying."
        )
    end
  end

  defp register!(info) do
    {:ok, checkout} =
      transaction(fn ->
        repository =
          upsert(Repository, [name: info.name], %{
            name: info.name,
            remote: info.remote,
            default_branch: "main"
          })

        existing = find(Checkout, path: info.path)

        if existing && existing.removed_at,
          do: fail("checkout_removed", "Restore this checkout in Settings before reserving it.")

        if existing && find(Reservation, checkout_id: existing.id, released_at: nil),
          do: fail("checkout_reserved", "This checkout is already reserved.")

        attrs =
          info
          |> Map.drop([:name, :remote])
          |> Map.merge(%{
            repository_id: repository.id,
            available: true,
            error: nil,
            observed_at: now(),
            title: (existing && existing.title) || Path.basename(info.path)
          })

        upsert(Checkout, [path: info.path], attrs)
      end)

    checkout
  end

  defp directory!(path) do
    path = Paths.allowed!(path)
    if !File.dir?(path), do: fail("not_a_directory", "Choose an accessible directory.")
    path
  end

  defp entries!(path) do
    case File.ls(path) do
      {:ok, entries} ->
        entries

      {:error, _} ->
        fail("directory_unreadable", "Cannot read this folder. Check its permissions.")
    end
  end
end
